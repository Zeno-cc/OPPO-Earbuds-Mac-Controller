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
        case .confirmed, .sceneCompleted: return 1.6
        case .failed, .sceneFailed: return 2.6
        }
    }
}

private final class QuickActionHUDModel: ObservableObject {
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
final class QuickActionHUDController {

    /// Fires when the HUD takes or releases the shared HUD slot.
    var onVisibilityChange: ((Bool) -> Void)?

    private static let size = NSSize(width: 268, height: 52)

    private let panel: NSPanel
    private let model = QuickActionHUDModel()
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var hideWorkItem: DispatchWorkItem?
    private(set) var isShowing = false
    private var presentationVisibleFrame: NSRect?
    var visibleFeedback: QuickActionFeedback? { isShowing ? model.feedback : nil }
    /// Guards the fade-out completion, so a feedback that arrives mid-fade is not
    /// immediately ordered out by the previous animation.
    private var presentationGeneration = 0

    init(schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }) {
        self.schedule = schedule
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(rootView: QuickActionHUDView(model: model))
    }

    func show(_ feedback: QuickActionFeedback) {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        presentationGeneration += 1
        let continuesOperation = isShowing && model.feedback.isPending
        if !continuesOperation { presentationVisibleFrame = pointerScreenVisibleFrame() }
        model.feedback = feedback
        positionForFeedback(feedback)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        setShowing(true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.10 : 0.16
            panel.animator().alphaValue = 1
        }

        // Waiting belongs to the session. Only a terminal result starts a reading timer.
        guard let hold = feedback.holdDuration else { return }
        let generation = presentationGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            self.hide()
        }
        hideWorkItem = work
        schedule(hold, work)
    }

    func hide() {
        guard panel.isVisible else { return }
        hideWorkItem?.cancel()
        hideWorkItem = nil
        let generation = presentationGeneration
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.10 : 0.16
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            self.panel.orderOut(nil)
            self.presentationVisibleFrame = nil
            self.setShowing(false)
        }
    }

    func dismissImmediately() {
        presentationGeneration += 1
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel.orderOut(nil)
        panel.alphaValue = 0
        presentationVisibleFrame = nil
        setShowing(false)
    }

    private func setShowing(_ value: Bool) {
        guard isShowing != value else { return }
        isShowing = value
        onVisibilityChange?(value)
    }

    /// Same slot as the connection HUD's compact card: top-right of the pointer's screen.
    private func pointerScreenVisibleFrame() -> NSRect? {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main
        return screen?.visibleFrame
    }

    private func positionForFeedback(_ feedback: QuickActionFeedback) {
        guard let visibleFrame = presentationVisibleFrame else { return }
        let height: CGFloat = if case .failed = feedback { 76 } else { Self.size.height }
        panel.setFrame(NSRect(
            x: visibleFrame.maxX - Self.size.width - 24,
            y: visibleFrame.maxY - height - 22,
            width: Self.size.width, height: height), display: true)
    }
}

private struct QuickActionHUDView: View {
    @ObservedObject var model: QuickActionHUDModel
    private var feedback: QuickActionFeedback { model.feedback }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .font(.system(size: 15, weight: .semibold))
            Text(text)
                .font(.callout.weight(.medium))
                .lineLimit(feedback.isPending ? 1 : 2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.22), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .animation(.easeOut(duration: 0.12), value: feedback)
    }

    private var text: String {
        switch feedback {
        case .waitingForMode:
            return "正在读取当前模式…"
        case .submitted:
            return "正在切换降噪模式…"
        case .confirmed(let mode, let level):
            guard mode == .noiseCancellation, let level else { return "已切换到 \(mode.label)" }
            return "已切换到 \(mode.label) · \(level.label)"
        case .failed(let message), .scenePending(let message), .sceneCompleted(let message), .sceneFailed(let message):
            return message
        }
    }

    private var symbol: String {
        switch feedback {
        case .waitingForMode, .submitted, .scenePending: return "hourglass"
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
