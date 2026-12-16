import BudsCore
import Foundation

@MainActor
struct EarbudsIntentError: LocalizedError {
    nonisolated let code: String
    nonisolated let message: String
    var receipt: CommandReceipt? = nil
    var sceneState: SceneExecutionState? = nil
    nonisolated var errorDescription: String? { "\(code)：\(message)" }
}

/// Borrow the app's existing owners. This object never discovers/connects a
/// device and never creates Buds, a transport, or another scene coordinator.
@MainActor
final class EarbudsIntentExecutor {
    let service: BudsCommandService
    let scenes: SceneCoordinator
    private let library: LocalEqualizerStore
    private let permission: @MainActor () -> IntentBluetoothPermission
    private let userDisconnected: @MainActor () -> Bool
    private let status: @MainActor () -> EarbudsStatusSnapshot
    private let refreshStatus: @MainActor () async -> EarbudsStatusRefreshOutcome

    init(service: BudsCommandService, scenes: SceneCoordinator,
         permission: @escaping @MainActor () -> IntentBluetoothPermission,
         userDisconnected: @escaping @MainActor () -> Bool = { false },
         status: @escaping @MainActor () -> EarbudsStatusSnapshot,
         refreshStatus: @escaping @MainActor () async -> EarbudsStatusRefreshOutcome,
         library: LocalEqualizerStore = LocalEqualizerStore()) {
        self.service = service; self.scenes = scenes
        self.library = library
        self.permission = permission; self.userDisconnected = userDisconnected
        self.status = status; self.refreshStatus = refreshStatus
    }

    func sceneDefinitions() async throws -> [SceneDefinition] {
        try checkCancellation()
        let snapshot: LibrarySnapshot
        do { snapshot = try await library.snapshot() }
        catch {
            try checkCancellation()
            throw EarbudsIntentError(code: "STORAGE_INVALID", message: "场景库无法读取，请在应用中检查本地库恢复提示。")
        }
        try checkCancellation()
        guard !snapshot.isReadOnly else {
            throw EarbudsIntentError(code: "STORAGE_INVALID", message: "场景库处于只读恢复；请先在应用中恢复本地库，备份中的场景不会执行。")
        }
        return ScenePresentation.ordered(snapshot.library.scenes)
    }

    func scene(id: UUID) async throws -> SceneDefinition {
        guard let definition = try await sceneDefinitions().first(where: { $0.id == id }) else {
            throw EarbudsIntentError(code: "SCENE_NOT_FOUND", message: "此场景已删除，请在快捷指令中重新选择场景。")
        }
        return definition
    }

    @discardableResult
    func applyScene(id: UUID) async throws -> SceneExecutionState {
        let definition = try await scene(id: id) // Stored revision/targets, never stale entity name/content.
        try requireWriteReadiness()
        // Unique source means two independent system invocations do not share
        // cancellation ownership via the panel's same-source repeat-click rule.
        let run = scenes.apply(definition, source: "intent:\(UUID().uuidString)")
        let result = await run.result() // Existing handle forwards system Task cancellation.
        guard result.phase == .completed, !Task.isCancelled else {
            let code = Task.isCancelled ? (result.wasSent ? "CANCELLED_AFTER_SEND" : "CANCELLED")
                : result.failure?.rawValue ?? "SCENE_PARTIAL"
            throw EarbudsIntentError(code: code,
                message: ScenePresentation.status(result) + "；" + ScenePresentation.detail(result), sceneState: result)
        }
        return result
    }

    @discardableResult
    func setNoise(mode: NoiseMode, level: ANCLevel? = nil) async throws -> CommandReceipt {
        guard mode == .noiseCancellation || level == nil else {
            throw EarbudsIntentError(code: "INVALID_PARAMETER", message: "降噪强度只能与降噪模式一起设置；未发送设置。")
        }
        return try await execute(level.map { .ancLevel($0) } ?? .noise(mode))
    }

    @discardableResult
    func setGameMode(enabled: Bool) async throws -> CommandReceipt {
        try await execute(.gameMode(enabled))
    }

    func getStatus(refresh: Bool = false) async throws -> EarbudsStatusSnapshot {
        try checkCancellation()
        var outcome: EarbudsStatusRefreshOutcome = .notRequested
        if refresh {
            try requireWriteReadiness() // Permission/connection gate only; no write lease, reads remain allowed.
            outcome = await refreshStatus()
            try checkCancellation()
        }
        var snapshot = status()
        snapshot.permission = permission()
        snapshot.refresh = outcome
        return snapshot
    }

    private func requireWriteReadiness() throws {
        try checkCancellation()
        let permission = permission()
        guard permission == .allowed else {
            throw EarbudsIntentError(code: permission == .notDetermined ? "BLUETOOTH_PERMISSION_REQUIRED" : "BLUETOOTH_PERMISSION_DENIED",
                                    message: permission.actionHint!)
        }
        guard let observation = service.observation, observation.connectionState == .ready else {
            let code = userDisconnected() || service.observation?.intent == .disconnectedByUser
                ? CommandErrorCode.userDisconnected : .deviceNotReady
            throw EarbudsIntentError(code: code.rawValue, message: code.message)
        }
    }

    private func execute(_ command: BudsCommand) async throws -> CommandReceipt {
        try requireWriteReadiness()
        let handle = service.submit(command, source: "intent")
        let receipt = await handle.result()
        guard (receipt.result == .confirmed || receipt.result == .alreadySatisfied), !Task.isCancelled else {
            let code = Task.isCancelled ? (receipt.wasSent ? "CANCELLED_AFTER_SEND" : "CANCELLED")
                : receipt.errorCode?.rawValue ?? "UNCONFIRMED"
            throw EarbudsIntentError(code: code,
                message: receipt.message ?? (Task.isCancelled ? "已停止后续设置；已发送项可能生效。" : "设置结果未确认，请在应用中核对后重试。"),
                receipt: receipt)
        }
        return receipt
    }

    private func checkCancellation() throws {
        if Task.isCancelled { throw EarbudsIntentError(code: "CANCELLED", message: "已取消，未发送设置。") }
    }
}
