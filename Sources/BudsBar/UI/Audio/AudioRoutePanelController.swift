import AppKit
import BudsCore
import SwiftUI

/// AppDelegate retains this alongside the coordinator; closing does not stop a route.
@MainActor
final class AudioRoutePanelController: NSObject, NSWindowDelegate {
    static let initialContentSize = NSSize(width: 640, height: 560)
    static let minimumContentSize = NSSize(width: 480, height: 400)
    private let panel: NSPanel
    private let coordinator: AudioRouteCoordinator

    init(coordinator: AudioRouteCoordinator) {
        self.coordinator = coordinator
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.initialContentSize),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        super.init()
        panel.title = L10n.t("Mac 音频")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentViewController = Self.makeHost(rootView: AudioRouteView(coordinator: coordinator,
            close: { [weak self] in self?.panel.close() }))
    }
    func show() {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            Self.fit(panel, to: screen.visibleFrame, useInitialSize: !panel.isVisible)
        } else { panel.center() }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        let coordinator = coordinator
        Task { await coordinator.startIfEnabled() }
    }
    func close() { panel.close() }
    func windowDidChangeScreen(_ notification: Notification) {
        if let screen = panel.screen { Self.fit(panel, to: screen.visibleFrame, useInitialSize: false) }
    }
    static func makeHost<Content: View>(rootView: Content) -> NSHostingController<Content> {
        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = []
        return host
    }
    static func fit(_ panel: NSPanel, to visibleFrame: NSRect, useInitialSize: Bool) {
        let decorated = panel.frameRect(forContentRect: NSRect(origin: .zero, size: initialContentSize)).size
        let available = NSSize(width: max(1, visibleFrame.width - decorated.width + initialContentSize.width),
            height: max(1, visibleFrame.height - decorated.height + initialContentSize.height))
        panel.contentMinSize = NSSize(width: min(minimumContentSize.width, available.width),
            height: min(minimumContentSize.height, available.height))
        panel.maxSize = visibleFrame.size
        let requested = useInitialSize ? initialContentSize : panel.contentRect(forFrameRect: panel.frame).size
        let content = NSSize(width: min(available.width, max(panel.contentMinSize.width, requested.width)),
            height: min(available.height, max(panel.contentMinSize.height, requested.height)))
        let size = panel.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        let origin = useInitialSize ? NSPoint(x: visibleFrame.midX - size.width / 2, y: visibleFrame.midY - size.height / 2)
            : NSPoint(x: min(max(panel.frame.minX, visibleFrame.minX), visibleFrame.maxX - size.width),
                      y: min(max(panel.frame.minY, visibleFrame.minY), visibleFrame.maxY - size.height))
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
    }
}
