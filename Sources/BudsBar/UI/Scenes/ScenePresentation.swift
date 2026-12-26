import BudsCore
import Foundation

enum ScenePresentation {
    static func summary(_ scene: SceneDefinition) -> String {
        var values: [String] = []
        switch scene.noise {
        case .keep: values.append(L10n.t("降噪保持"))
        case .mode(let mode): values.append(mode.label)
        case .ancLevel(let level): values.append("\(L10n.t("降噪")) · \(level.label)")
        }
        switch scene.eq {
        case .keep: values.append(L10n.t("EQ 保持"))
        case .preset(let preset): values.append("EQ · \(preset.label)")
        case .customSnapshot(let snapshot): values.append("EQ · \(snapshot.name)")
        }
        switch scene.gameMode {
        case .keep: values.append(L10n.t("游戏保持"))
        case .enabled(let enabled): values.append(enabled ? L10n.t("游戏开启") : L10n.t("游戏关闭"))
        }
        return values.joined(separator: "；")
    }

    static func action(_ action: SceneAction) -> String {
        switch action {
        case .equalizer, .customEqualizer: return "EQ"
        case .noise, .ancLevel: return L10n.t("降噪")
        case .gameMode: return L10n.t("游戏模式")
        }
    }

    static func failure(_ failure: SceneFailure) -> String {
        switch failure {
        case .invalidScene: return L10n.t("请检查场景目标")
        case .deviceNotReady: return L10n.t("请先连接 Air5 Pro")
        case .unsupported: return L10n.t("当前型号不支持场景")
        case .busy: return L10n.t("其他设置正在处理，请稍后重试")
        case .eqBindingStale: return L10n.t("EQ 绑定已失效，请重新配置")
        case .readbackTimeout: return L10n.t("等待确认超时")
        case .differentState: return L10n.t("耳机回报与目标不同")
        case .sendFailed: return L10n.t("设置未能发送")
        case .cancelled: return L10n.t("已取消未发送的设置")
        case .cancelledAfterSend: return L10n.t("已停止后续步骤，当前设置可能已生效")
        }
    }

    static func status(_ state: SceneExecutionState) -> String {
        let count = "\(state.completedCount)/\(state.steps.count)"
        switch state.phase {
        case .idle: return L10n.t("尚未应用")
        case .preflight: return L10n.t("正在检查场景…")
        case .running(let index):
            guard state.steps.indices.contains(index) else { return L10n.t("正在应用场景…") }
            let step = state.steps[index]
            let name = action(step.action)
            switch step.phase {
            case .planned, .queued:
                return L10n.pick(zh: "准备\(name)确认 · \(count)", en: "Preparing \(name) · \(count)", ru: "Подготовка: \(name) · \(count)")
            case .sent:
                return state.cancelRequested
                    ? L10n.pick(zh: "已请求停止后续，等待\(name)确认 · \(count)", en: "Stopping after \(name) · \(count)", ru: "Остановка после \(name) · \(count)")
                    : L10n.pick(zh: "已提交\(name)，等待确认 · \(count)", en: "Applying \(name) · \(count)", ru: "Применение: \(name) · \(count)")
            case .confirmed:
                return L10n.pick(zh: "\(name)已确认 · \(count)", en: "\(name) confirmed · \(count)", ru: "\(name): готово · \(count)")
            case .unchanged:
                return L10n.pick(zh: "\(name)已符合，无需设置 · \(count)", en: "\(name) already set · \(count)", ru: "\(name): уже установлено · \(count)")
            case .unconfirmed:
                return L10n.pick(zh: "\(name)未确认 · \(count)", en: "\(name) unconfirmed · \(count)", ru: "\(name): не подтверждено · \(count)")
            case .failed:
                return L10n.pick(zh: "\(name)未完成 · \(count)", en: "\(name) failed · \(count)", ru: "\(name): ошибка · \(count)")
            case .skipped:
                return L10n.pick(zh: "\(name)未执行 · \(count)", en: "\(name) skipped · \(count)", ru: "\(name): пропущено · \(count)")
            }
        case .completed:
            return state.steps.allSatisfy { $0.phase == .unchanged }
                ? L10n.pick(zh: "已符合场景 · \(count)", en: "Scene already active · \(count)", ru: "Сцена уже активна · \(count)")
                : L10n.pick(zh: "已完成 · \(count)", en: "Completed · \(count)", ru: "Выполнено · \(count)")
        case .partial:
            return L10n.pick(
                zh: "部分完成 · \(count)；\(state.failure.map(failure) ?? "请查看详情")",
                en: "Partial · \(count); \(state.failure.map(failure) ?? L10n.t("请查看详情"))",
                ru: "Частично · \(count); \(state.failure.map(failure) ?? L10n.t("请查看详情"))")
        case .failed: return state.failure.map(failure) ?? L10n.t("场景未完成")
        case .cancelled:
            if state.steps.isEmpty { return state.failure.map(failure) ?? L10n.t("已取消") }
            return "\(state.failure.map(failure) ?? L10n.t("已取消")) · 已确认 \(count)"
        }
    }

    /// Receipt updates can repeat without any new user-visible stage. Include run
    /// identity so a new identical completed request still receives its own feedback.
    static func shouldAnnounce(previous: SceneExecutionState?, current: SceneExecutionState?, source: String? = nil) -> Bool {
        guard let current else { return false }
        if let source, current.source != source { return false }
        return previous?.requestID != current.requestID || previous.map(status) != status(current)
    }

    /// A rejected competing shortcut does not finish the active scene's narration.
    static func shortcutFeedback(_ incoming: QuickActionFeedback, activeScene: SceneExecutionState?) -> QuickActionFeedback {
        guard let activeScene, !activeScene.phase.isTerminal else { return incoming }
        switch incoming {
        case .failed(let message), .sceneFailed(let message):
            return .scenePending("\(status(activeScene))；\(message)")
        default: return incoming
        }
    }

    static func detail(_ state: SceneExecutionState) -> String {
        guard !state.steps.isEmpty else { return status(state) }
        return state.steps.map { step in
            let result: String
            switch step.phase {
            case .planned: result = L10n.t("尚未发送")
            case .unchanged: result = L10n.t("新鲜观测已符合，无需设置")
            case .queued: result = L10n.t("等待发送")
            case .sent: result = L10n.t("已发送，等待确认")
            case .confirmed: result = L10n.t("已确认")
            case .unconfirmed: result = L10n.t("未确认，设置可能已生效")
            case .failed: result = step.failure.map(failure) ?? L10n.t("失败")
            case .skipped: result = L10n.t("未执行")
            }
            return "\(action(step.action))：\(result)"
        }.joined(separator: "\n")
    }

    static func ordered(_ scenes: [SceneDefinition]) -> [SceneDefinition] {
        scenes.sorted { $0.order == $1.order ? $0.id.uuidString < $1.id.uuidString : $0.order < $1.order }
    }
    static func favorites(_ scenes: [SceneDefinition]) -> [SceneDefinition] {
        Array(ordered(scenes).filter(\.isFavorite).prefix(3))
    }
    static func overflow(_ scenes: [SceneDefinition]) -> [SceneDefinition] {
        let visible = Set(favorites(scenes).map(\.id))
        return ordered(scenes).filter { !visible.contains($0.id) }
    }
}
