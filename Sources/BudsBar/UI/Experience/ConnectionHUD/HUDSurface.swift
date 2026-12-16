import AppKit
import SwiftUI

struct HUDPose: Equatable {
    var size: CGSize
    var alpha: Double
    var reveal: Double
}

struct HUDMotion {
    static let horizontal = 0.20
    static let overlapStart = 0.12
    static let entry = overlapStart + 0.40
    static let exit = 0.30

    let from: HUDPose
    let to: HUDPose
    let start: TimeInterval
    let duration: TimeInterval

    func sample(at time: TimeInterval) -> HUDPose {
        let elapsed = max(0, time - start)
        guard elapsed < duration else { return to }
        func ease(_ fraction: Double) -> Double {
            let t = min(1, max(0, fraction))
            return t * t * (3 - 2 * t)
        }
        let t = ease(elapsed / duration)
        let entry = duration == Self.entry
        let x = entry ? ease(elapsed / Self.horizontal) : t
        let y = entry ? ease((elapsed - Self.overlapStart) / 0.40) : t
        let reveal = entry ? ease((elapsed - 0.20) / 0.25) :
            (to.reveal == 0 ? ease(elapsed / MotionTokens.fast) : t)
        return HUDPose(size: CGSize(width: from.size.width + (to.size.width - from.size.width) * x,
                                    height: from.size.height + (to.size.height - from.size.height) * y),
                       alpha: from.alpha + (to.alpha - from.alpha) * (entry ? x : t),
                       reveal: from.reveal + (to.reveal - from.reveal) * reveal)
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class HUDRenderState: ObservableObject {
    @Published var layout: HUDLayout?
    @Published var pose = HUDPose(size: .zero, alpha: 0, reveal: 0)
    @Published var contentSize = CGSize.zero
}

/// AppKit owns a stationary canvas. The outline, content mask and hover path share one pose.
@MainActor
final class HUDSurface: NSObject {
    let panel: NSPanel = HUDPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: true)
    let render = HUDRenderState()
    var style: () -> HUDStyle = { HUDStyle.current }
    private var layout: HUDLayout? {
        get { render.layout }
        set { render.layout = newValue }
    }
    private var pose: HUDPose {
        get { render.pose }
        set { render.pose = newValue }
    }
    private var contentSize: CGSize {
        get { render.contentSize }
        set { render.contentSize = newValue }
    }
    private var standardSize = CGSize.zero
    private var connectionEvent: ConnectionHUDEvent?
    private var canvas = CGSize.zero
    private var locked: CGDirectDisplayID?
    private var motion: HUDMotion?
    private var timer: DispatchSourceTimer?
    private var exiting = false
    private var reduced = false
    private var completion: (() -> Void)?
    var now: () -> TimeInterval = { CACurrentMediaTime() }
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    var onHover: ((Bool) -> Void)?

    override init() {
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        for name in [NSApplication.didChangeScreenParametersNotification, .hudStyleDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(relayout), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(relayout),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    isolated deinit {
        timer?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    func install<Content: View>(_ view: Content) {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        panel.contentViewController = host
        _ = host.view
    }

    func lockScreen() {
        guard locked == nil else { return }
        locked = HUDDisplay.select(HUDDisplay.screens, locked: nil, pointer: pointer())?.id
    }

    func unlockScreen() {
        if layout == nil { locked = nil }
    }

    func show(size: CGSize, canvas: CGSize, connectionEvent: ConnectionHUDEvent? = nil, reduced: Bool) {
        let first = layout == nil
        let reverse = exiting
        let changed = standardSize != size || self.connectionEvent != connectionEvent
            || self.canvas != canvas || self.reduced != reduced
        guard first || reverse || changed else { return }
        exiting = false
        completion = nil
        self.reduced = reduced
        self.canvas = canvas
        standardSize = size
        self.connectionEvent = connectionEvent
        let oldLayout = layout
        place()
        guard let layout else { return }
        let target = expanded(layout)
        if first {
            pose = collapsed(layout)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.orderFrontRegardless()
        }
        let duration = reduced ? HUDMotionTokens.reducedTransition :
            (first ? HUDMotion.entry : MotionTokens.standard)
        if !first && (reduced || layout.clearance != oldLayout?.clearance) {
            pose.size = target.size
        }
        move(to: target, duration: duration)
    }

    func dismiss(reduced: Bool, completion: @escaping () -> Void) {
        guard let layout else { completion(); return }
        self.reduced = reduced
        self.completion = completion
        exiting = true
        if reduced { pose.size = expanded(layout).size }
        move(to: collapsed(layout), duration: reduced ? HUDMotionTokens.reducedTransition : HUDMotion.exit)
    }

    func stop() {
        timer?.cancel()
        timer = nil
        completion = nil
        motion = nil
        exiting = false
        panel.orderOut(nil)
        layout = nil
        locked = nil
    }

    private func expanded(_ layout: HUDLayout) -> HUDPose {
        HUDPose(size: layout.expandedSize(for: contentSize), alpha: 1, reveal: 1)
    }

    private func collapsed(_ layout: HUDLayout) -> HUDPose {
        let seed = CGSize(width: layout.seedWidth + 2 * layout.shoulder,
                          height: layout.attached ? layout.clearance : 28)
        return HUDPose(size: reduced ? expanded(layout).size : seed,
                       alpha: !reduced && layout.attached ? 1 : 0, reveal: 0)
    }

    private func place() {
        guard let screen = HUDDisplay.select(HUDDisplay.screens, locked: locked, pointer: pointer()) else { return }
        locked = screen.id
        let (next, size) = screen.presentation(style: style(), size: standardSize,
                                               canvas: canvas, connectionEvent: connectionEvent)
        if contentSize != size { contentSize = size }
        guard next != layout || panel.frame != next.frame else { return }
        layout = next
        panel.level = next.attached ? .statusBar : .floating
        panel.hasShadow = !next.attached
        panel.setFrame(next.frame, display: false)
    }

    @objc private func relayout() {
        guard let old = layout else { return }
        place()
        guard let layout, layout != old else { return }
        if exiting { finishExit(); return }
        motion = nil
        setTickRate(animating: false)
        pose = expanded(layout)
        checkHover()
    }

    private func move(to target: HUDPose, duration: TimeInterval) {
        motion = HUDMotion(from: pose, to: target, start: now(), duration: duration)
        setTickRate(animating: true)
    }

    // Window-bound display links can stop before an initially transparent HUD paints.
    // Drive both the opening and closing frames from the monotonic main-queue clock.
    private func setTickRate(animating: Bool) {
        let fps = animating ? min(120, max(60, panel.screen?.maximumFramesPerSecond ?? 60)) : 30
        let interval = DispatchTimeInterval.nanoseconds(1_000_000_000 / fps)
        if let timer {
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(1))
            return
        }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.setEventHandler { [weak self] in
            self?.tick()
            self?.checkHover()
        }
        source.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(1))
        timer = source
        source.resume()
    }

    func tick() {
        guard let motion else { return }
        let now = self.now()
        pose = motion.sample(at: now)
        guard now >= motion.start + motion.duration else { return }
        self.motion = nil
        if exiting { finishExit() } else { setTickRate(animating: false) }
    }

    private func finishExit() {
        let done = completion
        stop()
        done?()
    }

    func containsPointer() -> Bool {
        guard let layout, pose.alpha > 0.1 else { return false }
        let point = pointer()
        let local = CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y)
        return HUDOutline(shoulder: layout.shoulder).path(in: layout.bounds(size: pose.size)).contains(local)
    }

    private func checkHover() {
        guard layout != nil, !exiting else { return }
        onHover?(containsPointer())
    }
}

struct HUDCanvas<Content: View>: View {
    @ObservedObject var surface: HUDRenderState
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let layout = surface.layout {
            let pose = surface.pose
            let shape = HUDOutline(shoulder: layout.shoulder)
            let bounds = layout.bounds(size: pose.size)
            Group {
                if layout.attached {
                    shape.fill(.black)
                } else {
                    shape.fill(opaque ? Color(nsColor: .windowBackgroundColor) : .clear)
                        .glassEffect(opaque ? .identity : .regular, in: shape)
                        .overlay(shape.stroke(Color.primary.opacity(contrast == .increased ? 0.4 : 0.12)))
                }
            }
            .frame(width: bounds.width, height: bounds.height)
            .overlay(alignment: .top) {
                content()
                    .frame(width: surface.contentSize.width, height: surface.contentSize.height)
                    .padding(.top, layout.clearance)
                    .opacity(pose.reveal)
            }
            .clipShape(shape)
            .opacity(pose.alpha)
            .position(x: bounds.midX, y: bounds.midY)
            .frame(width: layout.frame.width, height: layout.frame.height)
            .environment(\.colorScheme, layout.attached ? .dark : colorScheme)
        }
    }

    @Environment(\.colorScheme) private var colorScheme
}
