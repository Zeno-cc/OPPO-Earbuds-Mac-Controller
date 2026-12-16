import AppKit
import SwiftUI

final class ConnectionHUDViewModel: ObservableObject {
    @Published var event: ConnectionHUDEvent = .connected
    @Published var snapshot: HUDSnapshot?
    @Published var presentationState: HUDPresentationState = .hidden
    @Published var responseInstance: UInt64 = 0
    @Published var connectedPulseTrigger = 0
    @Published var reduceMotion = false
    @Published var isHovered = false
    var onHoverChange: ((Bool) -> Void)?
}

@MainActor
final class ConnectionHUDPanelController: NSObject {
    let surface = HUDSurface()
    private let model = ConnectionHUDViewModel()
    private var lifecycle = HUDPresentationLifecycle()
    private var transitionWorkItem: DispatchWorkItem?
    private var presentationGeneration = 0
    private var isHovering: Bool { model.isHovered }
    private let scheduleTransition: (TimeInterval, DispatchWorkItem) -> Void
    private let shouldReduceMotion: () -> Bool
    private var expandedHoldDeadline: Date?
    private(set) var visibleEvent: ConnectionHUDEvent?

    override convenience init() {
        self.init(pointerLocation: { NSEvent.mouseLocation }, scheduleTransition: {
            DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
        })
    }

    init(pointerLocation: @escaping () -> NSPoint,
         scheduleTransition: @escaping (TimeInterval, DispatchWorkItem) -> Void,
         shouldReduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.scheduleTransition = scheduleTransition
        self.shouldReduceMotion = shouldReduceMotion
        super.init()
        surface.pointer = pointerLocation
        surface.install(ConnectionHUDView(model: model, surface: surface.render))
        surface.onHover = { [weak self] in self?.hoverChanged($0) }
        model.onHoverChange = { [weak self] hovering in
            self?.hoverChanged(hovering)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityDisplayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    isolated deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func show(event: ConnectionHUDEvent, snapshot: HUDSnapshot) {
        let replacing = visibleEvent != nil
        presentationGeneration += 1
        cancelTransition()
        model.responseInstance &+= 1
        model.event = event
        model.snapshot = snapshot
        visibleEvent = event
        model.isHovered = replacing && model.isHovered && surface.containsPointer()
        model.reduceMotion = shouldReduceMotion()
        lifecycle = HUDPresentationLifecycle()
        model.presentationState = lifecycle.start(reduceMotion: model.reduceMotion)
        if replacing {
            model.presentationState = lifecycle.restartExpansion(preservingExpandedContent: true)
        } else if event != .unexpectedDisconnected {
            model.connectedPulseTrigger += 1
        }
        presentSurface()
        if replacing || model.reduceMotion {
            scheduleExpandedHold(after: HUDMotionTokens.expandedHold +
                (replacing ? 0 : HUDMotionTokens.reducedTransition))
        } else {
            expandedHoldDeadline = Date().addingTimeInterval(HUDMotion.entry + HUDMotionTokens.expandedHold)
            scheduleAdvance(after: HUDMotion.horizontal)
        }
    }

    private func presentSurface() {
        surface.show(size: expandedSize, canvas: HUDPanelLayout.maximumSize,
                     connectionEvent: model.event, reduced: model.reduceMotion)
    }

    func update(snapshot: HUDSnapshot) {
        guard visibleEvent != nil, model.snapshot != snapshot else { return }
        model.snapshot = snapshot
        switch model.presentationState {
        case .compact, .expanding, .expanded: presentSurface()
        default: break
        }
    }

    func dismiss() {
        guard visibleEvent != nil else { return }
        model.presentationState = lifecycle.beginDismissal()
        startExit()
    }

    func dismissImmediately() {
        presentationGeneration += 1
        surface.stop()
        resetHiddenState()
    }

    private func startExit() {
        presentationGeneration += 1
        cancelTransition()
        let generation = presentationGeneration
        surface.dismiss(reduced: model.reduceMotion) { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            self.resetHiddenState()
        }
    }

    private func scheduleAdvance(after delay: TimeInterval) {
        schedule(after: delay) { [weak self] in
            guard let self else { return }
            self.model.presentationState = self.lifecycle.advance()
            switch self.model.presentationState {
            case .expanding(.container):
                self.scheduleAdvance(after: HUDMotionTokens.batteryRevealDelay)
            case .expanding(.battery):
                self.scheduleAdvance(after: HUDMotionTokens.modeRevealDelay)
            case .expanding(.complete):
                self.scheduleAdvance(after: HUDMotion.entry - HUDMotion.horizontal
                    - HUDMotionTokens.batteryRevealDelay - HUDMotionTokens.modeRevealDelay)
            case .expanded:
                self.scheduleExpandedHold()
            case .collapsing, .fadingExpanded, .dismissing:
                self.startExit()
            case .compact, .hidden: break
            }
        }
    }

    private func scheduleExpandedHold(after delay: TimeInterval = HUDMotionTokens.expandedHold) {
        guard !isHovering else { return }
        expandedHoldDeadline = Date().addingTimeInterval(delay)
        scheduleAdvance(after: delay)
    }

    @objc private func accessibilityDisplayOptionsChanged() {
        guard visibleEvent != nil, !model.reduceMotion, shouldReduceMotion() else { return }
        presentationGeneration += 1
        cancelTransition()
        model.reduceMotion = true
        model.presentationState = lifecycle.enableReducedMotion()
        if model.presentationState == .fadingExpanded {
            startExit()
        } else {
            presentSurface()
            scheduleExpandedHold(after: max(0, expandedHoldDeadline?.timeIntervalSinceNow
                ?? HUDMotionTokens.expandedHold))
        }
    }

    private func hoverChanged(_ hovering: Bool) {
        guard model.isHovered != hovering else { return }
        model.isHovered = hovering
        guard model.presentationState == .expanded else { return }
        cancelTransition()
        expandedHoldDeadline = nil
        if !hovering {
            scheduleExpandedHold(after: HUDMotionTokens.hoverExitHold)
        }
    }

    private var expandedSize: NSSize {
        let snapshot = model.snapshot
        return HUDPanelLayout.expandedSize(
            event: model.event,
            hasBattery: snapshot?.battery.items.isEmpty == false,
            hasMode: snapshot.map {
                $0.noiseControlText != nil || $0.equalizerText != nil
            } ?? false)
    }

    private func schedule(after delay: TimeInterval, action: @escaping () -> Void) {
        cancelTransition()
        let generation = presentationGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            self.transitionWorkItem = nil
            action()
        }
        transitionWorkItem = work
        scheduleTransition(delay, work)
    }

    private func cancelTransition() {
        transitionWorkItem?.cancel()
        transitionWorkItem = nil
    }

    private func resetHiddenState() {
        visibleEvent = nil
        cancelTransition()
        model.isHovered = false
        expandedHoldDeadline = nil
        lifecycle = HUDPresentationLifecycle()
        model.presentationState = .hidden
    }
}
