import BudsCore
import Foundation

enum ScenePresentation {
    static func summary(_ scene: SceneDefinition) -> String {
        var values: [String] = []
        switch scene.noise {
        case .keep: values.append("降噪保持")
        case .mode(let mode): values.append(mode.label)
        case .ancLevel(let level): values.append("降噪 · \(level.label)")
        }
        switch scene.eq {
        case .keep: values.append("EQ 保持")
        case .preset(let preset): values.append("EQ · \(preset.label)")
        case .customSnapshot(let snapshot): values.append("EQ · \(snapshot.name)")
        }
        switch scene.gameMode {
        case .keep: values.append("游戏保持")
        case .enabled(let enabled): values.append(enabled ? "游戏开启" : "游戏关闭")
        }
        return values.joined(separator: "；")
    }

    static func action(_ action: SceneAction) -> String {
        switch action {
        case .equalizer, .customEqualizer: return "EQ"
        case .noise, .ancLevel: return "降噪"
        case .gameMode: return "游戏模式"
        }
    }

    static func failure(_ failure: SceneFailure) -> String {
        switch failure {
        case .invalidScene: return "请检查场景目标"
        case .deviceNotReady: return "请先连接 Air5 Pro"
        case .unsupported: return "当前型号不支持场景"
        case .busy: return "其他设置正在处理，请稍后重试"
        case .eqBindingStale: return "EQ 绑定已失效，请重新配置"
        case .readbackTimeout: return "等待确认超时"
        case .differentState: return "耳机回报与目标不同"
        case .sendFailed: return "设置未能发送"
        case .cancelled: return "已取消未发送的设置"
        case .cancelledAfterSend: return "已停止后续步骤，当前设置可能已生效"
        }
    }

    static func status(_ state: SceneExecutionState) -> String {
        let count = "\(state.completedCount)/\(state.steps.count) 项"
        switch state.phase {
        case .idle: return "尚未应用"
        case .preflight: return "正在检查场景…"
        case .running(let index):
            guard state.steps.indices.contains(index) else { return "正在应用场景…" }
            let step = state.steps[index]
            let name = action(step.action)
            switch step.phase {
            case .planned, .queued: return "准备\(name)确认 · \(count)"
            case .sent:
                return state.cancelRequested ? "已请求停止后续，等待\(name)确认 · \(count)"
                    : "已提交\(name)，等待确认 · \(count)"
            case .confirmed: return "\(name)已确认 · \(count)"
            case .unchanged: return "\(name)已符合，无需设置 · \(count)"
            case .unconfirmed: return "\(name)未确认 · \(count)"
            case .failed: return "\(name)未完成 · \(count)"
            case .skipped: return "\(name)未执行 · \(count)"
            }
        case .completed:
            return state.steps.allSatisfy { $0.phase == .unchanged }
                ? "已符合场景 · \(count)" : "已完成 · \(count)"
        case .partial: return "部分完成 · \(count)；\(state.failure.map(failure) ?? "请查看详情")"
        case .failed: return state.failure.map(failure) ?? "场景未完成"
        case .cancelled:
            if state.steps.isEmpty { return state.failure.map(failure) ?? "已取消" }
            return "\(state.failure.map(failure) ?? "已取消") · 已确认 \(count)"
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
            case .planned: result = "尚未发送"
            case .unchanged: result = "新鲜观测已符合，无需设置"
            case .queued: result = "等待发送"
            case .sent: result = "已发送，等待确认"
            case .confirmed: result = "已确认"
            case .unconfirmed: result = "未确认，设置可能已生效"
            case .failed: result = step.failure.map(failure) ?? "失败"
            case .skipped: result = "未执行"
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
