import AppKit
import BudsCore
import SwiftUI

/// What the user should be told about a quick control triggered from outside the panel.
enum QuickActionFeedback: Equatable {
    case waitingForMode
    /// The command was handed to the session; the buds have not answered yet.
    case submitted
    /// The buds confirmed the requested mode.
    case confirmed(NoiseMode, ANCLevel?)
    /// The command could not be confirmed, with the reason to show.
    case failed(String)
    case scenePending(String)
    case sceneCompleted(String)
    case sceneFailed(String)

    var isPending: Bool {
        switch self {
        case .waitingForMode, .submitted, .scenePending: return true
        case .confirmed, .failed, .sceneCompleted, .sceneFailed: return false
        }
    }

    var holdDuration: TimeInterval? {
        switch self {
        case .waitingForMode, .submitted, .scenePending: return nil
        case .confirmed, .sceneCompleted, .failed, .sceneFailed: return HUDMotionTokens.expandedHold
        }
    }
}

final class QuickActionHUDModel: ObservableObject {
    @Published var feedback: QuickActionFeedback = .submitted
}

/// How much of a quick action's lifecycle should be narrated.
///
/// A menu selection is deliberate and the menu itself is the acknowledgement, so only its
/// failures surface. Option-click and the global hotkey leave no other trace, so they report
/// both the attempt and the outcome.
enum QuickActionFeedbackStyle {
    case full
    case failuresOnly
}

/// Non-activating HUD for quick noise-control feedback.
///
/// Deliberately separate from `ConnectionHUDCoordinator`: a quick action must never touch the
/// connection state machine, it only borrows the same screen slot so the two never occupy it
/// at once. `AppDelegate` wires that arbitration.
@MainActor
final class QuickActionHUDController {

    /// Fires when the HUD takes or releases the shared HUD slot.
    var onVisibilityChange: ((Bool) -> Void)?

    let surface = HUDSurface()
    private let model = QuickActionHUDModel()
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var hideWorkItem: DispatchWorkItem?
    private var generation = 0
    private var hovering = false
    private var dismissing = false
    private var intentRequest: UUID?
    private var accessibilityObserver: NSObjectProtocol?
    private var removeObservation: (() -> Void)?
    private(set) var isShowing = false
    var visibleFeedback: QuickActionFeedback? { isShowing ? model.feedback : nil }

    @MainActor convenience init() {
        self.init(schedule: { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) })
        // AppDelegate creates this HUD after configuring its shared intent executor.
        do {
            let service = try EarbudsIntentRuntime.shared.requireExecutor().service
            let token = service.observeRequests { [weak self] source, _, receipt in
                if source == "intent" { self?.receiveIntent(receipt) }
            }
            removeObservation = { [weak service] in
                Task { @MainActor in service?.removeRequestObserver(token) }
            }
        } catch {
            NSLog("Quick HUD cannot observe shortcut receipts: %@", error.localizedDescription)
        }
    }

    init(schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void) {
        self.schedule = schedule
        surface.install(QuickActionHUDView(model: model, surface: surface.render))
        surface.onHover = { [weak self] in self?.hoverChanged($0) }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isShowing, NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
                if self.dismissing {
                    self.dismissing = false
                    self.hide()
                } else {
                    self.showSurface(reduced: true)
                }
            }
        }
    }

    isolated deinit {
        removeObservation?()
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
    }

    func receiveIntent(_ receipt: CommandReceipt) {
        guard receipt.feature == .gameMode || receipt.feature == .noise else { return }
        let name = receipt.feature == .gameMode ? L10n.t("游戏模式") : L10n.t("降噪模式")
        if receipt.stage == .accepted {
            guard visibleFeedback?.isPending != true else { return }
            intentRequest = receipt.requestID
        }
        guard intentRequest == receipt.requestID else { return }
        switch receipt.stage {
        case .accepted, .queued: present(.scenePending(L10n.t("正在设置") + name + "…"))
        case .sent: present(.scenePending(L10n.t("正在等待耳机确认") + name + "…"))
        case .terminal:
            intentRequest = nil
            switch receipt.result {
            case .confirmed: present(.sceneCompleted(name + L10n.t("已确认")))
            case .alreadySatisfied: present(.sceneCompleted(name + L10n.t("已是目标状态")))
            default: present(.failed(receipt.message ?? name + L10n.t("未确认")))
            }
        }
    }

    func show(_ feedback: QuickActionFeedback) {
        if intentRequest != nil, case .failed = feedback { return }
        intentRequest = nil
        present(feedback)
    }

    private func present(_ feedback: QuickActionFeedback) {
        if !dismissing && visibleFeedback == feedback && feedback.isPending { return }
        cancelTimer()
        dismissing = false
        let first = !isShowing
        model.feedback = feedback
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Yield the connection window before ordering this one in.
        setShowing(true)
        showSurface(reduced: reduced)
        hovering = !first && surface.containsPointer()
        guard let hold = feedback.holdDuration, !hovering else { return }
        scheduleHide(after: hold + (first ? (reduced ? HUDMotionTokens.reducedTransition : HUDMotion.entry) : 0))
    }

    private func showSurface(reduced: Bool) {
        let size = model.feedback.size
        let maximum = HUDPanelLayout.maximumSize
        surface.show(size: size, canvas: CGSize(width: maximum.width, height: max(maximum.height, size.height)),
                     reduced: reduced)
    }

    private func hoverChanged(_ value: Bool) {
        guard hovering != value, isShowing, !dismissing else { return }
        hovering = value
        guard !model.feedback.isPending else { return }
        cancelTimer()
        if !value { scheduleHide(after: HUDMotionTokens.hoverExitHold) }
    }

    private func scheduleHide(after delay: TimeInterval) {
        let generation = self.generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == generation else { return }
            self.hide()
        }
        hideWorkItem = work
        schedule(delay, work)
    }

    private func cancelTimer() {
        generation += 1
        hideWorkItem?.cancel()
        hideWorkItem = nil
    }

    func hide() {
        guard isShowing, !dismissing else { return }
        cancelTimer()
        dismissing = true
        let generation = self.generation
        surface.dismiss(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.dismissing = false
            self.setShowing(false)
        }
    }

    func dismissImmediately() {
        cancelTimer()
        intentRequest = nil
        dismissing = false
        surface.stop()
        setShowing(false)
    }

    private func setShowing(_ value: Bool) {
        guard isShowing != value else { return }
        isShowing = value
        onVisibilityChange?(value)
    }
}

extension QuickActionFeedback {
    var text: String {
        switch self {
        case .waitingForMode:
            return L10n.t("正在读取当前模式…")
        case .submitted:
            return L10n.t("正在切换降噪模式…")
        case .confirmed(let mode, let level):
            guard mode == .noiseCancellation, let level else {
                return L10n.pick(
                    zh: "已切换到 \(mode.label)",
                    en: "Switched to \(mode.label)",
                    ru: "Включён режим: \(mode.label)")
            }
            return L10n.pick(
                zh: "已切换到 \(mode.label) · \(level.label)",
                en: "Switched to \(mode.label) · \(level.label)",
                ru: "Включён режим: \(mode.label) · \(level.label)")
        case .failed(let message), .scenePending(let message), .sceneCompleted(let message), .sceneFailed(let message):
            return message
        }
    }

    var size: CGSize {
        let width: CGFloat = text.count > 16 || text.contains("\n") ? 350 : 268
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width - 76, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium)])
        return CGSize(width: width, height: max(52, ceil(bounds.height) + 28))
    }
}

struct QuickActionHUDView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: QuickActionHUDModel
    let surface: HUDRenderState
    private var feedback: QuickActionFeedback { model.feedback }

    var body: some View {
        HUDCanvas(surface: surface) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .font(.system(size: 15, weight: .semibold))
                Text(feedback.text)
                    .font(.system(size: 14, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(feedback.text)
            .animation(reduceMotion ? nil : MotionTokens.feedback, value: feedback)
        }
    }

    private var symbol: String {
        switch feedback {
        case .waitingForMode, .submitted, .scenePending: return "hourglass"
        case .confirmed(.transparency, _): return "ear"
        case .confirmed(let mode, _): return mode.symbol
        case .sceneCompleted: return "checkmark.circle"
        case .failed, .sceneFailed: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch feedback {
        case .waitingForMode, .submitted, .scenePending: return .secondary
        case .confirmed, .sceneCompleted: return .accentColor
        case .failed, .sceneFailed: return .orange
        }
    }
}
