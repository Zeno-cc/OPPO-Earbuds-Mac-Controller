import Foundation
import BudsCore

// Only these values may cross the ordinary-export boundary. No arbitrary payload or error text.
enum DiagnosticSource: String, Codable, Sendable {
    case unknown, panel, quick, quickMenu, eqEditor, sceneManager, scenePreconfiguration, intent
    case report, readback, systemBluetooth, systemBattery, profileMetadata, remoteQuery, diagnostics

    init(entry: String) {
        if entry.hasPrefix("intent:"), UUID(uuidString: String(entry.dropFirst(7))) != nil {
            self = .intent; return
        }
        switch entry {
        case "scene-manager": self = .sceneManager
        case "scene-preconfiguration": self = .scenePreconfiguration
        case "app-intent", "shortcuts", "intent": self = .intent
        default: self = Self(rawValue: entry) ?? .unknown
        }
    }
    var label: String {
        switch self {
        case .unknown: return L10n.t("未知")
        case .panel: return L10n.t("面板")
        case .quick, .quickMenu: return L10n.t("快捷入口")
        case .eqEditor: return L10n.t("EQ 编辑器")
        case .sceneManager: return L10n.t("场景管理")
        case .scenePreconfiguration: return L10n.t("场景预配置")
        case .intent: return L10n.t("快捷指令")
        case .report: return L10n.t("耳机主动报告")
        case .readback: return L10n.t("耳机读回")
        case .systemBluetooth: return L10n.t("系统蓝牙")
        case .systemBattery: return L10n.t("系统电量")
        case .profileMetadata: return L10n.t("协议型号资料")
        case .remoteQuery: return L10n.t("耳机信息查询")
        case .diagnostics: return L10n.t("诊断")
        }
    }
}

enum DiagnosticFeature: String, Codable, Sendable {
    case bluetooth, controlChannel, noise, equalizer, gameMode, scene, battery, deviceInformation, audioRoute

    init(_ feature: ControlFeature) {
        switch feature {
        case .noise: self = .noise
        case .equalizer: self = .equalizer
        case .gameMode: self = .gameMode
        }
    }
    var label: String {
        switch self {
        case .bluetooth: return L10n.t("系统蓝牙")
        case .controlChannel: return L10n.t("厂商控制通道")
        case .noise: return L10n.t("降噪")
        case .equalizer: return L10n.t("均衡器")
        case .gameMode: return L10n.t("游戏模式")
        case .scene: return L10n.t("耳机场景")
        case .battery: return L10n.t("电量")
        case .deviceInformation: return L10n.t("设备信息")
        case .audioRoute: return L10n.t("Mac 音频路由")
        }
    }
}

enum DiagnosticStage: String, Codable, Sendable {
    case unknown, accepted, preflight, queued, sent, terminal, observed
    var label: String {
        switch self {
        case .unknown: return L10n.t("未知")
        case .accepted: return L10n.t("已接受，尚未发送")
        case .preflight: return L10n.t("预检中")
        case .queued: return L10n.t("排队中")
        case .sent: return L10n.t("已发送，等待确认")
        case .terminal: return L10n.t("请求已结束")
        case .observed: return L10n.t("已观测")
        }
    }
}

enum DiagnosticResultCode: String, Codable, Sendable {
    case unknown, pending, confirmed, alreadySatisfied, partial, connected, disconnected
    case deviceNotReady = "DEVICE_NOT_READY"
    case userDisconnected = "USER_DISCONNECTED"
    case busy = "BUSY"
    case unsupported = "UNSUPPORTED"
    case sceneNotFound = "SCENE_NOT_FOUND"
    case eqBindingStale = "EQ_BINDING_STALE"
    case readbackTimeout = "READBACK_TIMEOUT"
    case differentState = "DIFFERENT_STATE"
    case cancelled = "CANCELLED"
    case cancelledAfterSend = "CANCELLED_AFTER_SEND"
    case sendFailed = "SEND_FAILED"
    case storageInvalid = "STORAGE_INVALID"
    case unconfirmed, failed, externalChange, deviceUnavailable, disabled

    var label: String {
        switch self {
        case .pending: return L10n.t("等待真实结果")
        case .confirmed: return L10n.t("已确认")
        case .alreadySatisfied: return L10n.t("无需修改")
        case .partial: return L10n.t("部分完成")
        case .connected: return L10n.t("已连接")
        case .disconnected: return L10n.t("未连接")
        case .unknown: return L10n.t("未知")
        case .unconfirmed, .readbackTimeout: return L10n.t("未确认，可手动重试")
        case .cancelledAfterSend: return L10n.t("已停止后续，已发送项可能生效")
        case .cancelled: return L10n.t("已取消")
        case .busy: return L10n.t("另一项请求正在执行")
        case .deviceNotReady: return L10n.t("控制通道未就绪")
        case .userDisconnected: return L10n.t("用户已主动断开")
        case .unsupported: return L10n.t("不支持")
        case .differentState: return L10n.t("返回状态与请求不同")
        case .eqBindingStale: return L10n.t("耳机曲线已变化")
        case .sceneNotFound: return L10n.t("场景已删除")
        case .storageInvalid: return L10n.t("本地数据无效")
        case .sendFailed: return L10n.t("发送失败")
        case .externalChange: return L10n.t("已由外部修改")
        case .deviceUnavailable: return L10n.t("设备不可用")
        case .disabled: return L10n.t("模块已关闭")
        case .failed: return L10n.t("失败")
        }
    }

    static func command(_ result: CommandResult?) -> Self {
        switch result {
        case .confirmed: return .confirmed
        case .alreadySatisfied: return .alreadySatisfied
        case .busy: return .busy
        case .unsupported: return .unsupported
        case .disconnected: return .disconnected
        case .unconfirmed: return .unconfirmed
        case .cancelled: return .cancelled
        case .failed: return .failed
        case nil: return .pending
        }
    }
}

enum DiagnosticConnectionState: String, Codable, Sendable {
    case unknown, disconnected, connecting, ready, failed
    var label: String {
        switch self {
        case .unknown: return L10n.t("未知")
        case .disconnected: return L10n.t("未连接")
        case .connecting: return L10n.t("正在连接")
        case .ready: return L10n.t("已就绪")
        case .failed: return L10n.t("连接失败")
        }
    }
}

struct DiagnosticReading<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value?
    var source: DiagnosticSource = .unknown
    /// Seconds since process diagnostics started, not the time of a new UI render.
    var asOf: TimeInterval?
    var isUnknown: Bool { value == nil }

    enum CodingKeys: String, CodingKey { case value, source, asOf, isUnknown }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let value { try container.encode(value, forKey: .value) }
        else { try container.encode("unknown", forKey: .value) }
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(asOf, forKey: .asOf)
        try container.encode(isUnknown, forKey: .isUnknown)
    }
    init(value: Value? = nil, source: DiagnosticSource = .unknown, asOf: TimeInterval? = nil) {
        self.value = value; self.source = source; self.asOf = asOf
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let unknown = try container.decode(Bool.self, forKey: .isUnknown)
        value = unknown ? nil : try container.decode(Value.self, forKey: .value)
        source = try container.decode(DiagnosticSource.self, forKey: .source)
        asOf = try container.decodeIfPresent(TimeInterval.self, forKey: .asOf)
    }
}

enum DiagnosticBatterySlot: String, Codable, CaseIterable, Sendable {
    case left, right, enclosure, combined
    var label: String {
        switch self {
        case .left: return L10n.t("左耳")
        case .right: return L10n.t("右耳")
        case .enclosure: return L10n.t("充电盒")
        case .combined: return L10n.t("耳机（合计）")
        }
    }
}
struct DiagnosticBattery: Codable, Equatable, Sendable {
    let slot: DiagnosticBatterySlot
    var percentage = DiagnosticReading<Int>()
    var charging = DiagnosticReading<Bool>()
}
enum DiagnosticRefreshState: String, Codable, Sendable {
    case idle, loading, succeeded, failed, cancelled, unsupported
    var label: String {
        switch self {
        case .idle: return L10n.t("未刷新")
        case .loading: return L10n.t("正在读取")
        case .succeeded: return L10n.t("读取成功")
        case .failed: return L10n.t("读取失败；保留已有信息")
        case .cancelled: return L10n.t("读取已取消；保留已有信息")
        case .unsupported: return L10n.t("不支持读取")
        }
    }
}
struct DiagnosticStatus: Codable, Equatable, Sendable {
    var systemBluetooth = DiagnosticConnectionState.unknown
    var controlChannel = DiagnosticConnectionState.unknown
    var latestValidData = DiagnosticReading<String>()
    var battery = DiagnosticBatterySlot.allCases.map { DiagnosticBattery(slot: $0) }
    var model = DiagnosticReading<String>()
    var firmware = DiagnosticReading<String>()
    var informationRefresh = DiagnosticRefreshState.idle
}

struct DiagnosticEvent: Codable, Equatable, Sendable {
    let relativeTime: TimeInterval
    let deviceAlias: String
    let sessionAlias: String
    let requestAlias: String
    let feature: DiagnosticFeature
    let stage: DiagnosticStage
    let resultCode: DiagnosticResultCode
    let source: DiagnosticSource
    let sentAt: TimeInterval?
    let executionResult: DiagnosticResultCode?
    let completedCount: Int?
    let totalCount: Int?
}

struct DiagnosticSnapshot: Encodable, Equatable, Sendable {
    let format = "oppo-earbuds-diagnostics"
    let schemaVersion = 1
    var appVersion: String
    var profile: String
    var macOS: String
    var capturedAt: TimeInterval
    var deviceAlias: String
    var sessionAlias: String
    var status: DiagnosticStatus
    var events: [DiagnosticEvent]
    var droppedEventCount: Int
    var byteTruncatedEventCount = 0
    var truncated: Bool { droppedEventCount > 0 || byteTruncatedEventCount > 0 }

    enum CodingKeys: String, CodingKey {
        case format, schemaVersion, appVersion, profile, macOS, capturedAt, deviceAlias, sessionAlias
        case status, events, droppedEventCount, byteTruncatedEventCount, truncated
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format); try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(appVersion, forKey: .appVersion); try c.encode(profile, forKey: .profile)
        try c.encode(macOS, forKey: .macOS); try c.encode(capturedAt, forKey: .capturedAt)
        try c.encode(deviceAlias, forKey: .deviceAlias); try c.encode(sessionAlias, forKey: .sessionAlias)
        try c.encode(status, forKey: .status); try c.encode(events, forKey: .events)
        try c.encode(droppedEventCount, forKey: .droppedEventCount)
        try c.encode(byteTruncatedEventCount, forKey: .byteTruncatedEventCount)
        try c.encode(truncated, forKey: .truncated)
    }
}
