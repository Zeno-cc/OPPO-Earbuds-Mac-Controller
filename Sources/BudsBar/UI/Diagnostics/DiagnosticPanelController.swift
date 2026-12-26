import AppKit
import BudsCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class NativeDiagnosticDestination: DiagnosticDestinationClient {
    weak var window: NSWindow?
    func chooseDestination() async -> URL? {
        guard let window else { return nil }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "earbuds-diagnostics.json"
        panel.canCreateDirectories = true
        return await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window) { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }
}

/// AppDelegate owns one instance. Main closes the menu popover before presenting this independent window.
@MainActor
final class DiagnosticPanelController: NSObject, NSWindowDelegate {
    static let initialContentSize = NSSize(width: 720, height: 560)
    static let minimumContentSize = NSSize(width: 520, height: 360)
    private let panel: NSPanel
    let coordinator: DiagnosticCoordinator

    init(store: DiagnosticStore, retryControl: (() -> Void)? = nil,
         canRetryControl: @escaping () -> Bool = { true },
         refreshInformation: (() -> Void)? = nil, retryRequest: ((UUID) -> Void)? = nil,
         canRetryRequest: @escaping (UUID) -> Bool = { _ in false }) {
        let destination = NativeDiagnosticDestination()
        coordinator = DiagnosticCoordinator(store: store, destination: destination)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.initialContentSize),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        super.init()
        destination.window = panel
        panel.title = L10n.t("连接诊断")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentViewController = Self.makeHost(rootView: DiagnosticView(coordinator: coordinator,
            retryControl: retryControl, canRetryControl: canRetryControl, refreshInformation: refreshInformation,
            retryRequest: retryRequest, canRetryRequest: canRetryRequest, close: { [weak self] in self?.close() }))
    }

    func show() {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            Self.fit(panel, to: screen.visibleFrame, useInitialSize: !panel.isVisible)
        } else { panel.center() }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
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
        let current = useInitialSize ? initialContentSize : panel.contentRect(forFrameRect: panel.frame).size
        let content = NSSize(width: min(available.width, max(panel.contentMinSize.width, current.width)),
                             height: min(available.height, max(panel.contentMinSize.height, current.height)))
        let size = panel.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        let origin = useInitialSize
            ? NSPoint(x: visibleFrame.midX - size.width / 2, y: visibleFrame.midY - size.height / 2)
            : NSPoint(x: min(max(panel.frame.minX, visibleFrame.minX), visibleFrame.maxX - size.width),
                      y: min(max(panel.frame.minY, visibleFrame.minY), visibleFrame.maxY - size.height))
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
    }
}
