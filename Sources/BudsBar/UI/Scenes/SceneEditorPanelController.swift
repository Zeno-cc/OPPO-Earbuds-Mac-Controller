import AppKit
import BudsCore
import SwiftUI

/// Native responder actions keep shortcuts available while an inline decision is visible.
@MainActor
final class SceneEditorPanel: NSPanel {
    var saveCommand: (() -> Void)?
    var escapeCommand: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "s" {
            saveCommand?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { escapeCommand?() }
}

/// The AppDelegate owns this controller. Its caller closes the status popover before show().
@MainActor
final class SceneEditorPanelController: NSObject, NSWindowDelegate {
    static let initialContentSize = NSSize(width: 720, height: 520)
    static let minimumContentSize = NSSize(width: 640, height: 440)
    static let styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
    private let panel: SceneEditorPanel
    private let model: SceneEditorModel
    private var allowingClose = false

    init(buds: Buds, coordinator: SceneCoordinator, library: LocalEqualizerStore = LocalEqualizerStore()) {
        model = SceneEditorModel(coordinator: coordinator, library: library,
                                 deviceWriteBusy: { buds.isDeviceWriteBusy })
        panel = SceneEditorPanel(contentRect: NSRect(origin: .zero, size: Self.initialContentSize),
            styleMask: Self.styleMask, backing: .buffered, defer: true)
        super.init()
        panel.title = L10n.t("场景管理")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let editorModel = model
        panel.saveCommand = { [weak editorModel] in Task { await editorModel?.saveShortcut() } }
        panel.escapeCommand = { [weak editorModel] in editorModel?.escape() }
        panel.contentViewController = Self.makeHost(rootView: SceneEditorView(buds: buds, coordinator: coordinator, model: model))
        model.closeWindow = { [weak self] in
            guard let self else { return }
            self.allowingClose = true
            self.panel.close()
            self.allowingClose = false
        }
    }

    func show() {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            Self.fit(panel, to: screen.visibleFrame, useInitialSize: !panel.isVisible)
        } else { panel.center() }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if allowingClose { return true }
        model.request(.close)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { Task { await model.load() } }
    func windowDidChangeScreen(_ notification: Notification) {
        if let screen = panel.screen { Self.fit(panel, to: screen.visibleFrame, useInitialSize: false) }
    }

    static func makeHost<Content: View>(rootView: Content) -> NSHostingController<Content> {
        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = []
        return host
    }

    /// Frame fitting uses AppKit's actual titlebar decoration, not a guessed height.
    static func fit(_ panel: NSPanel, to visibleFrame: NSRect, useInitialSize: Bool) {
        let decoration = panel.frameRect(forContentRect: NSRect(origin: .zero, size: initialContentSize)).size
        let extra = NSSize(width: decoration.width - initialContentSize.width,
                           height: decoration.height - initialContentSize.height)
        let available = NSSize(width: max(1, visibleFrame.width - extra.width),
                               height: max(1, visibleFrame.height - extra.height))
        panel.contentMinSize = NSSize(width: min(minimumContentSize.width, available.width),
                                     height: min(minimumContentSize.height, available.height))
        panel.maxSize = visibleFrame.size
        let current = panel.contentRect(forFrameRect: panel.frame).size
        let requested = useInitialSize ? initialContentSize : current
        let content = NSSize(width: min(available.width, max(panel.contentMinSize.width, requested.width)),
                             height: min(available.height, max(panel.contentMinSize.height, requested.height)))
        let size = panel.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        let origin = useInitialSize
            ? NSPoint(x: visibleFrame.midX - size.width / 2, y: visibleFrame.midY - size.height / 2)
            : NSPoint(x: min(max(panel.frame.minX, visibleFrame.minX), visibleFrame.maxX - size.width),
                      y: min(max(panel.frame.minY, visibleFrame.minY), visibleFrame.maxY - size.height))
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
    }
}
