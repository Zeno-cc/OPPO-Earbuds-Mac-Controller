import Foundation

/// No lazy construction of application dependencies. Foreground execution must
/// enter a configured main app or return an actionable, immediate error.
@MainActor
final class EarbudsIntentRuntime {
    static let shared = EarbudsIntentRuntime()
    private var executor: EarbudsIntentExecutor?
    private var updateParameters: @MainActor () -> Void

    init(updateParameters: @escaping @MainActor () -> Void = {
        EarbudsAppShortcuts.updateAppShortcutParameters()
    }) { self.updateParameters = updateParameters }

    func configure(executor: EarbudsIntentExecutor) {
        self.executor = executor
        sceneLibraryDidChange()
    }
    /// Inject the platform parameter updater for isolated native-entry tests.
    /// Production uses configure(executor:) and the default SDK updater.
    func configure(executor: EarbudsIntentExecutor,
                   updateParameters: @escaping @MainActor () -> Void) {
        self.updateParameters = updateParameters
        configure(executor: executor)
    }
    func requireExecutor() throws -> EarbudsIntentExecutor {
        guard let executor else {
            throw EarbudsIntentError(code: "APP_NOT_READY", message: "请先启动 OPPO Earbuds Mac Controller，再从快捷指令重试。")
        }
        return executor
    }
    func sceneLibraryDidChange() { if executor != nil { updateParameters() } }
    func clear() { executor = nil }
}
