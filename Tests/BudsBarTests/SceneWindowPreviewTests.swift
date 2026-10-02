import AppKit
import SwiftUI
import XCTest
@testable import BudsCore
@testable import BudsBar

/// Native drawing with isolated data and synthetic transport, never the real app/device.
final class SceneWindowPreviewTests: XCTestCase {
    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        func open() { isOpen = true; eventHandler?(.opened) }
        func close() { isOpen = false; eventHandler?(.closed) }
        func send(_ bytes: [UInt8]) -> Bool { isOpen }
    }

    @MainActor
    func testEditorNativeFourStatesAndLongNamesFitOwnedWindow() async throws {
        _ = NSApplication.shared
        let fixture = try LibraryTestFixture()
        let library = fixture.store()
        let clock = TestClock()
        let transport = Transport()
        let session = EarbudsSession(profile: .encoAir5Pro, transport: transport,
            now: { clock.now }, scheduler: clock.schedule)
        session.open()
        clock.advance(by: 12)
        let buds = Buds(session: session, now: { clock.now }, scheduleTimeout: { delay, work in
            clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
        }, settings: AppSettings(defaults: fixture.defaults))
        let service = buds.commandService
        let coordinator = SceneCoordinator(service: service, store: SceneStore(libraryStore: library),
            profile: { .encoAir5Pro }, now: { clock.now }, schedule: { delay, work in
                clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
            })
        let model = SceneEditorModel(coordinator: coordinator, library: library,
            deviceWriteBusy: { service.isWriteBusy })
        defer { coordinator.shutdown(); service.bind(session: nil, targetDeviceID: nil) }
        await model.load()
        model.request(.new(.focus))
        model.draft?.name = String(repeating: "长", count: 24)
        let didSave = await model.save()
        XCTAssertTrue(didSave)
        let saved = try XCTUnwrap(model.draft)
        try await draw("editor-normal", buds: buds, coordinator: coordinator, model: model)
        let run = coordinator.apply(saved, source: "preview-fixture")
        clock.advance(by: 0.2)
        XCTAssertFalse(run.state.phase.isTerminal)
        try await draw("editor-pending", buds: buds, coordinator: coordinator, model: model)
        clock.advance(by: 3.2)
        XCTAssertTrue(run.state.phase.isTerminal)
        XCTAssertNotEqual(run.state.phase, .completed)
        try await draw("editor-error", buds: buds, coordinator: coordinator, model: model)
        session.close()
        XCTAssertFalse(model.connected)
        try await draw("editor-offline", buds: buds, coordinator: coordinator, model: model)
        model.draft?.name = "Long English Scene Name"
        model.draft?.eq = .customSnapshot(SceneEQSnapshot(name: String(repeating: "a", count: 212),
            gainsDb: Array(repeating: 0, count: 10)))
        XCTAssertNil(model.validationMessage)
        try await draw("editor-small-long-english", buds: buds, coordinator: coordinator, model: model,
            size: NSSize(width: 600, height: 380), scheme: .dark)
    }

    @MainActor
    private func draw(_ name: String, buds: Buds, coordinator: SceneCoordinator, model: SceneEditorModel,
                      size: NSSize = NSSize(width: 720, height: 520), scheme: ColorScheme = .light) async throws {
        let rect = NSRect(origin: .zero, size: size)
        let panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        let view = SceneEditorView(buds: buds, coordinator: coordinator, model: model)
            .environment(\.colorScheme, scheme)
        let host = SceneEditorPanelController.makeHost(rootView: view)
        panel.contentViewController = host
        host.view.frame = rect
        host.view.layoutSubtreeIfNeeded()
        // Mounting the native view starts its normal asynchronous local-library load.
        // Capture the requested device state after that independent load settles.
        for _ in 0..<100 {
            try await Task.sleep(nanoseconds: 10_000_000)
            if !model.localBusy { break }
        }
        XCTAssertFalse(model.localBusy, "Native fixture library loading must settle before the state snapshot")
        host.view.layoutSubtreeIfNeeded()
        host.view.displayIfNeeded()
        XCTAssertEqual(host.view.bounds.size, size)
        XCTAssertTrue(host.sizingOptions.isEmpty)
        XCTAssertFalse(panel.isVisible)
        let bitmap = try XCTUnwrap(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        if let output = ProcessInfo.processInfo.environment["SCENE_PREVIEW_DIR"] {
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
        }
    }
}
