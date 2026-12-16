import AppKit
import SwiftUI
import XCTest
@testable import BudsCore
@testable import BudsBar

final class PanelWindowPreviewTests: XCTestCase {
    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        func open() {}
        func close() {}
        func send(_ bytes: [UInt8]) -> Bool { false }
    }

    @MainActor
    func testConnectedPanelAndExpandedNoiseControls() async throws {
        _ = NSApplication.shared
        let fixture = try LibraryTestFixture()
        let session = EarbudsSession(profile: .encoAir5Pro, transport: Transport())
        let buds = Buds(session: session, now: { 0 }, scheduleTimeout: { _, _ in },
                        settings: AppSettings(defaults: fixture.defaults))
        let scenes = SceneCoordinator(service: buds.commandService,
            store: SceneStore(libraryStore: fixture.store()), profile: { .encoAir5Pro })
        defer {
            scenes.shutdown()
            buds.commandService.bind(session: nil, targetDeviceID: nil)
        }
        _ = try await scenes.save(SceneEditorTemplate.focus.make(order: 0))
        _ = try await scenes.save(SceneEditorTemplate.game.make(order: 1))
        XCTAssertNil(scenes.status)
        buds.name = "OPPO Enco Air5 Pro"
        buds.systemBluetoothConnected = true
        buds.isConnected = true
        buds.isControlChannelOpen = true
        buds.battery = BatteryState(left: .init(level: 85), right: .init(level: 80),
                                    enclosure: .init(level: 62))
        buds.equalizerFeature = .ready(.original)
        buds.gameModeFeature = .ready(false)
        buds.ancLevel = .smart

        for scheme in [ColorScheme.light, .dark] {
            buds.name = "OPPO Enco Air5 Pro"
            buds.mode = .transparency
            let normal = try await draw("normal", buds: buds, scenes: scenes, scheme: scheme)
            buds.mode = .noiseCancellation
            let expanded = try await draw("expanded", buds: buds, scenes: scenes, scheme: scheme)
            buds.name = String(repeating: "长设备名称 Air5 Pro ", count: 6)
            let longName = try await draw("long-name", buds: buds, scenes: scenes, scheme: scheme)
            XCTAssertEqual(longName.height, expanded.height, accuracy: 1)
            XCTAssertLessThanOrEqual(normal.height, 430)
            XCTAssertEqual(expanded.height - normal.height,
                           PanelDesignTokens.secondaryControlHeight + 6 + PanelDesignTokens.rowSpacing,
                           accuracy: 1)
            XCTAssertLessThan(expanded.height, PanelDesignTokens.maximumHeight + RepositoryDestination.footerHeight)
        }
    }

    @MainActor
    private func draw(_ name: String, buds: Buds, scenes: SceneCoordinator,
                      scheme: ColorScheme) async throws -> NSSize {
        // The offscreen panel never receives NSPopoverDelegate callbacks.
        let panelBattery = PanelBatteryPresentation()
        panelBattery.didShow()
        let root = PanelView(buds: buds, scenes: scenes, panelBattery: panelBattery,
                             manageScenes: {}, applyScene: { _ in },
                             refreshOnAppear: false)
            .fixedSize(horizontal: false, vertical: true)
            .environment(UpdateCoordinator())
            .environment(\.colorScheme, scheme)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 368, height: 400),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        panel.contentViewController = host
        // Let the header and scrolling stack report their natural heights before capture.
        let proposal = NSSize(width: 368, height: 1000)
        for _ in 0..<5 {
            panel.setContentSize(host.sizeThatFits(in: proposal))
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let size = host.view.bounds.size
        XCTAssertEqual(size.width, 368)
        XCTAssertEqual(size.height, host.sizeThatFits(in: proposal).height, accuracy: 1)
        XCTAssertFalse(panel.isVisible)
        host.view.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsHigh, 0)
        if let path = ProcessInfo.processInfo.environment["PANEL_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("panel-\(name)-\(scheme).png"))
        }
        return size
    }
}
