import AppIntents
import BudsCore
import Foundation

enum EarbudNoiseMode: String, AppEnum {
    case noiseCancellation, transparency, off
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "降噪模式"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .noiseCancellation: "降噪", .transparency: "通透", .off: "关闭"
    ]
    var target: NoiseMode {
        switch self {
        case .noiseCancellation: return .noiseCancellation
        case .transparency: return .transparency
        case .off: return .off
        }
    }
}

enum EarbudANCStrength: String, AppEnum {
    case max, moderate, mild, smart
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "降噪强度"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .max: "深度", .moderate: "中度", .mild: "轻度", .smart: "智能"
    ]
    var target: ANCLevel {
        switch self {
        case .max: return .max
        case .moderate: return .moderate
        case .mild: return .mild
        case .smart: return .smart
        }
    }
}

struct ApplyEarbudSceneIntent: AppIntent {
    static var title: LocalizedStringResource = "应用耳机场景"
    static var description = IntentDescription("使用保存的场景 UUID，逐项等待真实结果；部分完成会返回错误。")
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "场景") var scene: SceneEntity
    static var parameterSummary: some ParameterSummary { Summary("应用 \(\.$scene)") }
    init() {}
    init(scene: SceneEntity) { self.scene = scene }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let executor = try EarbudsIntentRuntime.shared.requireExecutor()
        let result = try await executor.applyScene(id: scene.id)
        let message = ScenePresentation.status(result)
        return .result(value: message, dialog: "\(message)")
    }
}

struct SetEarbudNoiseIntent: AppIntent {
    static var title: LocalizedStringResource = "设置耳机降噪"
    static var description = IntentDescription("设置明确的降噪、通透或关闭目标；强度只适用于降噪，不使用未知旧状态切换。")
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "模式") var mode: EarbudNoiseMode
    @Parameter(title: "降噪强度") var level: EarbudANCStrength?
    static var parameterSummary: some ParameterSummary { Summary("设置降噪为 \(\.$mode)") { \.$level } }
    init() {}
    init(mode: EarbudNoiseMode, level: EarbudANCStrength? = nil) { self.mode = mode; self.level = level }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let executor = try EarbudsIntentRuntime.shared.requireExecutor()
        _ = try await executor.setNoise(mode: mode.target, level: level?.target)
        let message = level.map { "降噪 · \($0.target.label)已确认" } ?? "\(mode.target.label)已确认"
        return .result(value: message, dialog: "\(message)")
    }
}

struct SetEarbudGameModeIntent: AppIntent {
    static var title: LocalizedStringResource = "设置耳机游戏模式"
    static var description = IntentDescription("明确开启或关闭游戏模式，等待读回确认。")
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "开启") var enabled: Bool
    static var parameterSummary: some ParameterSummary { Summary("游戏模式开启：\(\.$enabled)") }
    init() {}
    init(enabled: Bool) { self.enabled = enabled }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let executor = try EarbudsIntentRuntime.shared.requireExecutor()
        _ = try await executor.setGameMode(enabled: enabled)
        let message = enabled ? "游戏模式开启已确认" : "游戏模式关闭已确认"
        return .result(value: message, dialog: "\(message)")
    }
}

struct GetEarbudStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "获取耳机状态"
    static var description = IntentDescription("返回 JSON，各项含 value/source/asOf/isUnknown。默认只读已观测状态；刷新仅使用现有读取，不会连接耳机。")
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "刷新可读取的状态", default: false) var refresh: Bool
    static var parameterSummary: some ParameterSummary { Summary("获取耳机状态") { \.$refresh } }
    init() {}
    init(refresh: Bool) { self.refresh = refresh }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let executor = try EarbudsIntentRuntime.shared.requireExecutor()
        let snapshot = try await executor.getStatus(refresh: refresh)
        return .result(value: try snapshot.json(), dialog: "\(snapshot.summary)")
    }
}
