import AppKit
import SwiftUI
import XCTest
@testable import BudsCore
@testable import BudsBar

/// Hidden native fixtures consume only immutable/fake diagnostic state, never instantiate Buds.
final class DiagnosticWindowPreviewTests: XCTestCase {
    @MainActor private final class Destination: DiagnosticDestinationClient {
        func chooseDestination() async -> URL? { nil }
    }
    @MainActor
    func testFourStatesPreviewLongLabelsAndSmallWindowStayNonModal() async throws {
        _ = NSApplication.shared
        let store = DiagnosticStore(appVersion: "1.7.0", osVersion: "26.0", now: { 100 })
        store.selectDevice(UUID(), profile: .encoAir5Pro)
        store.updateConnection(systemBluetooth: .ready, controlChannel: .ready)
        store.recordBattery(slot: .left, reading: BatteryReading(level: 85), source: .report, observedAt: 100)
        store.receiveInformation(.ready(DeviceInformation(
            modelIdentifier: DeviceInformationField("OPPO Enco Air5 Pro", source: .profileMetadata),
            firmwareVersion: DeviceInformationField("158.158.105", source: .remoteQuery))), refresh: .succeeded, observedAt: 100)
        let coordinator = DiagnosticCoordinator(store: store, destination: Destination())
        try draw("diagnostics-normal-light", coordinator: coordinator)
        let request = UUID()
        store.append(feature: .noise, stage: .sent, result: .pending, source: .intent, request: request)
        store.receiveInformation(.loading, refresh: .loading)
        try draw("diagnostics-pending-dark", coordinator: coordinator, dark: true, showRequests: true)
        store.append(feature: .noise, stage: .terminal, result: .readbackTimeout, source: .intent, request: request)
        store.receiveInformation(.failed("excluded error /Users/private"), refresh: .failed("excluded error"))
        try draw("diagnostics-error-light", coordinator: coordinator, showRequests: true)
        store.updateConnection(systemBluetooth: .disconnected, controlChannel: .disconnected)
        try draw("diagnostics-offline-dark", coordinator: coordinator, dark: true)
        store.append(feature: .noise, stage: .terminal, result: .cancelledAfterSend, source: .intent, request: UUID(), execution: .confirmed)
        try draw("diagnostics-small-long-labels", coordinator: coordinator,
                 size: NSSize(width: 420, height: 300))
        await coordinator.preparePreview()
        XCTAssertEqual(coordinator.phase, .preview)
        let preview = try XCTUnwrap(coordinator.preview)
        XCTAssertEqual(preview.data, Data(preview.json.utf8))
        try draw("diagnostics-json-preview", coordinator: coordinator)
        try draw("diagnostics-json-small-dark", coordinator: coordinator,
                 size: DiagnosticPanelController.minimumContentSize, dark: true)
        await coordinator.savePreview()
        XCTAssertEqual(coordinator.phase, .cancelled)
    }

    @MainActor
    func testRepeatedOwnedWindowCreationAndCloseDoesNotRetainControllerOrChangeStore() async {
        _ = NSApplication.shared
        let store = DiagnosticStore(now: { 0 })
        for _ in 0..<100 {
            weak var released: DiagnosticPanelController?
            autoreleasepool {
                let controller = DiagnosticPanelController(store: store)
                released = controller
                controller.close()
            }
            XCTAssertNil(released)
        }
        XCTAssertEqual(store.eventCount, 0)
    }

    @MainActor
    func testFrameFitsActualTitlebarOnSmallScreenAndHostDoesNotAutoResize() async {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: DiagnosticPanelController.initialContentSize),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let visible = NSRect(x: 30, y: 50, width: 460, height: 330)
        DiagnosticPanelController.fit(panel, to: visible, useInitialSize: true)
        XCTAssertTrue(visible.contains(panel.frame))
        XCTAssertLessThanOrEqual(panel.contentMinSize.width, panel.contentRect(forFrameRect: panel.frame).width)
        XCTAssertLessThanOrEqual(panel.contentMinSize.height, panel.contentRect(forFrameRect: panel.frame).height)
        XCTAssertNil(panel.sheetParent)
    }

    @MainActor
    private func draw(_ name: String, coordinator: DiagnosticCoordinator,
                      size: NSSize = NSSize(width: 720, height: 560), dark: Bool = false,
                      showRequests: Bool = false) throws {
        let rect = NSRect(origin: .zero, size: size)
        let panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let view = DiagnosticView(coordinator: coordinator, retryControl: {}, refreshInformation: {})
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = DiagnosticPanelController.makeHost(rootView: view)
        panel.contentViewController = host
        host.view.frame = rect
        host.view.layoutSubtreeIfNeeded()
        if showRequests {
            let scroll = try XCTUnwrap(findScrollView(in: host.view))
            let document = try XCTUnwrap(scroll.documentView)
            let bottom = document.isFlipped ? max(0, document.bounds.height - scroll.contentView.bounds.height) : 0
            scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        host.view.displayIfNeeded()
        XCTAssertEqual(host.view.bounds.size, size)
        XCTAssertTrue(host.sizingOptions.isEmpty)
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(panel.sheetParent)
        let bitmap = try XCTUnwrap(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        if let output = ProcessInfo.processInfo.environment["DIAGNOSTIC_PREVIEW_DIR"] {
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
        }
    }

    @MainActor
    private func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = findScrollView(in: child) { return scroll }
        }
        return nil
    }
}
