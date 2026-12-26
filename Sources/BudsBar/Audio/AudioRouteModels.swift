import Foundation
import BudsCore

enum AudioRouteDirection: String, CaseIterable, Sendable {
    case input, output
    var title: String { self == .input ? L10n.t("输入") : L10n.t("输出") }
}

struct AudioRouteDevice: Identifiable, Equatable, Sendable {
    let uid: String
    let objectID: UInt32
    let name: String
    let isAlive: Bool
    let inputChannels: Int
    let outputChannels: Int
    var canBeDefaultInput = true
    var canBeDefaultOutput = true
    var id: String { uid }
    func isAvailable(for direction: AudioRouteDirection) -> Bool {
        isAlive && (direction == .input
            ? inputChannels > 0 && canBeDefaultInput
            : outputChannels > 0 && canBeDefaultOutput)
    }
}

struct AudioRouteSnapshot: Equatable, Sendable {
    var devices: [AudioRouteDevice] = []
    var defaultInputUID: String?
    var defaultOutputUID: String?
    var inputSettable = false
    var outputSettable = false
    func current(_ direction: AudioRouteDirection) -> String? {
        direction == .input ? defaultInputUID : defaultOutputUID
    }
    func isSettable(_ direction: AudioRouteDirection) -> Bool {
        direction == .input ? inputSettable : outputSettable
    }
    func device(_ uid: String?) -> AudioRouteDevice? {
        guard let uid else { return nil }
        return devices.first { $0.uid == uid }
    }
}

enum AudioHardwareEvent: Equatable, Sendable {
    case devicesChanged
    case defaultChanged(AudioRouteDirection)
}

struct AudioHardwareWrite: Sendable { let sentAt: TimeInterval }

enum AudioRouteError: Error, Equatable, Sendable {
    case disabled, busy, selectionRequired, outputConfirmationRequired
    case unavailable(AudioRouteDirection), notSettable(AudioRouteDirection)
    case externalChange(AudioRouteDirection), originalUnavailable(AudioRouteDirection)
    case timeout(AudioRouteDirection), cancelled, released
    case hardware(operation: String, status: Int32)
    var message: String {
        switch self {
        case .disabled: return L10n.t("Mac 音频功能已关闭，未继续设置。")
        case .busy: return L10n.t("正在处理另一个音频请求。")
        case .selectionRequired: return L10n.t("请明确选择当前可用的输入和输出设备。")
        case .outputConfirmationRequired: return L10n.t("请先确认所选输出对应你的耳机。")
        case .unavailable(let d): return "所选\(d.title)设备不可用，请重新选择；不会替换为同名设备。"
        case .notSettable(let d): return "系统默认\(d.title)当前不可设置。"
        case .externalChange(let d): return "\(d.title)已由外部修改，未覆盖。"
        case .originalUnavailable(let d): return "原\(d.title)设备离线或不支持该方向，未恢复。"
        case .timeout(let d): return "\(d.title)未在等待时间内获得监听及读回确认，可能已经生效。"
        case .cancelled: return L10n.t("音频请求已取消，已发送的设置可能生效。")
        case .released: return L10n.t("音频协调器已释放，未继续设置。")
        case .hardware(let operation, let status): return "系统音频\(operation)失败（\(status)）。"
        }
    }
}

enum AudioRouteFieldPhase: String, Sendable {
    case planned, unchanged, sending, waiting, confirmed, unconfirmed, failed, skipped
}

struct AudioRouteFieldReceipt: Equatable, Sendable {
    let direction: AudioRouteDirection
    var beforeUID: String?
    var afterUID: String?
    var phase: AudioRouteFieldPhase = .planned
    var sent = false
    var confirmed = false
    var sentAt: TimeInterval?
    var error: AudioRouteError?
    // Readback can establish actual modification even when no listener confirmed it.
    var actuallyChanged = false
}

enum AudioRoutePhase: String, Sendable {
    case preflight, running, completed, partial, failed, cancelled
    var isTerminal: Bool { [.completed, .partial, .failed, .cancelled].contains(self) }
}

struct RouteReceipt: Equatable, Sendable {
    let requestID: UUID
    let restoringRequestID: UUID?
    var phase: AudioRoutePhase = .preflight
    var input = AudioRouteFieldReceipt(direction: .input)
    var output = AudioRouteFieldReceipt(direction: .output)
    var error: AudioRouteError?
    subscript(_ direction: AudioRouteDirection) -> AudioRouteFieldReceipt {
        get { direction == .input ? input : output }
        set { if direction == .input { input = newValue } else { output = newValue } }
    }
    var summary: String {
        let verb = restoringRequestID == nil ? L10n.t("应用") : L10n.t("恢复")
        switch phase {
        case .preflight: return L10n.t("正在检查音频设备…")
        case .running:
            let field = input.phase == .sending || input.phase == .waiting ? input : output
            return "正在等待\(field.direction.title)设备的真实结果…"
        case .completed: return "音频搭配已\(verb)，输入和输出均已确认。"
        case .partial: return "音频搭配部分\(verb)。\(error?.message ?? L10n.t("请查看各项结果。"))"
        case .failed: return error?.message ?? L10n.t("音频搭配未完成。")
        case .cancelled: return error?.message ?? L10n.t("音频请求已停止。")
        }
    }
}

/// UID preferences are independent from earbuds, EQ libraries and runtime receipts.
@MainActor
final class AudioRoutePreferences {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var enabled: Bool {
        get { defaults.bool(forKey: "macAudio.enabled") }
        set { defaults.set(newValue, forKey: "macAudio.enabled") }
    }
    var inputUID: String? {
        get { defaults.string(forKey: "macAudio.inputUID") }
        set { defaults.set(newValue, forKey: "macAudio.inputUID") }
    }
    var outputUID: String? {
        get { defaults.string(forKey: "macAudio.outputUID") }
        set { defaults.set(newValue, forKey: "macAudio.outputUID") }
    }
    var confirmedOutputUID: String? {
        get { defaults.string(forKey: "macAudio.confirmedOutputUID") }
        set { defaults.set(newValue, forKey: "macAudio.confirmedOutputUID") }
    }
}

protocol AudioHardwareClient: Sendable {
    func snapshot() async throws -> AudioRouteSnapshot
    func startMonitoring() async throws -> AsyncStream<AudioHardwareEvent>
    func stopMonitoring() async
    /// Must resolve UID afresh, precheck availability/settable/current, then issue once.
    func writeDefault(_ direction: AudioRouteDirection, uid: String,
                      expectedCurrentUID: String?, expectedOtherUID: String?) async throws -> AudioHardwareWrite
}
