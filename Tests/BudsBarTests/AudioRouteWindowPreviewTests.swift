import AppKit
import SwiftUI
import XCTest
@testable import BudsBar

/// Offscreen native fixtures; fake audio and isolated defaults, no installed app.
final class AudioRouteWindowPreviewTests: XCTestCase {
    @MainActor
    func testNativeAudioNormalWaitingErrorOfflineAndLongNames() async throws {
        _ = NSApplication.shared
        let f = AudioRouteTestFixture()
        await f.ready()
        try draw("audio-normal-light", coordinator: f.coordinator)
        await f.client.configure(input: .deferred)
        let handle = f.coordinator.apply()
        for _ in 0..<200 where handle.receipt.input.phase != .waiting {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(handle.receipt.input.phase, .waiting)
        try draw("audio-waiting-dark", coordinator: f.coordinator, scheme: .dark)
        try draw("audio-waiting-small-light", coordinator: f.coordinator,
                 size: AudioRoutePanelController.minimumContentSize)
        f.clock.advance(by: 3)
        for _ in 0..<200 where !handle.receipt.phase.isTerminal {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(handle.receipt.input.error, .timeout(.input))
        try draw("audio-error-dark", coordinator: f.coordinator, scheme: .dark)
        var offline = await f.client.value
        offline.devices.removeAll { $0.uid == "new-out" }
        await f.client.replace(offline, event: .devicesChanged)
        for _ in 0..<200 where f.coordinator.snapshot.device("new-out") != nil {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(f.coordinator.selectedOutputUID, "new-out")
        try draw("audio-offline-light", coordinator: f.coordinator)
        var long = FakeAudioHardwareClient.baseline
        long.devices = long.devices.map { device in
            AudioRouteDevice(uid: device.uid, objectID: device.objectID,
                name: device.uid == "new-out" ? String(repeating: "较长的耳机输出设备名称", count: 5)
                    : "Long English Audio Device Name With Multiple Words " + device.name,
                isAlive: device.isAlive, inputChannels: device.inputChannels, outputChannels: device.outputChannels)
        }
        await f.client.replace(long, event: .devicesChanged)
        for _ in 0..<200 where f.coordinator.snapshot.device("new-out") == nil {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        try draw("audio-long-small-dark", coordinator: f.coordinator,
            size: NSSize(width: 480, height: 400), scheme: .dark)
        let controller = AudioRoutePanelController(coordinator: f.coordinator)
        controller.close()
        XCTAssertTrue(f.coordinator.isMonitoring)
        await f.coordinator.setEnabled(false)
        try draw("audio-disabled", coordinator: f.coordinator)
    }

    @MainActor
    func testNativeFrameFitsVisibleScreenAndClosingKeepsPendingOwner() async throws {
        _ = NSApplication.shared
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .deferred)
        let handle = f.coordinator.apply()
        for _ in 0..<200 where handle.receipt.input.phase != .waiting {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        let controller = AudioRoutePanelController(coordinator: f.coordinator)
        controller.close()
        XCTAssertFalse(handle.receipt.phase.isTerminal)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: NSSize(width: 900, height: 900)),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let visible = NSRect(x: 80, y: 80, width: 500, height: 420)
        AudioRoutePanelController.fit(panel, to: visible, useInitialSize: true)
        XCTAssertTrue(visible.contains(panel.frame))
        XCTAssertLessThanOrEqual(panel.frame.height, visible.height)
        await f.coordinator.shutdown()
    }

    @MainActor
    private func draw(_ name: String, coordinator: AudioRouteCoordinator,
                      size: NSSize = NSSize(width: 640, height: 560),
                      scheme: ColorScheme = .light) throws {
        let rect = NSRect(origin: .zero, size: size)
        let panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        let view = AudioRouteView(coordinator: coordinator, close: {})
            .environment(\.colorScheme, scheme)
        let host = AudioRoutePanelController.makeHost(rootView: view)
        panel.contentViewController = host
        host.view.frame = rect
        host.view.layoutSubtreeIfNeeded()
        host.view.displayIfNeeded()
        XCTAssertEqual(host.view.bounds.size, size)
        XCTAssertTrue(host.sizingOptions.isEmpty)
        XCTAssertFalse(panel.isVisible)
        let bitmap = try XCTUnwrap(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        if let directory = ProcessInfo.processInfo.environment["AUDIO_PREVIEW_DIR"] {
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
    }
}
