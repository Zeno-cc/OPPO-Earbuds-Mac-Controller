import AppKit
import SwiftUI
import XCTest
@testable import BudsBar
@testable import BudsCore

final class CustomEqualizerWindowPreviewTests: XCTestCase {
    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        func open() {}
        func close() {}
        func send(_ bytes: [UInt8]) -> Bool { false }
    }

    @MainActor
    func testNativeEqualizerKeepsPanelSizeAcrossCurveLoad() async throws {
        _ = NSApplication.shared
        let fixture = try LibraryTestFixture()
        let session = EarbudsSession(profile: .encoAir5Pro, transport: Transport())
        let buds = Buds(session: session, now: { 0 }, scheduleTimeout: { _, _ in },
                        settings: AppSettings(defaults: fixture.defaults))
        defer { buds.commandService.bind(session: nil, targetDeviceID: nil) }
        let curve = CustomEqualizer(name: "日常听歌", frequencies: CustomEqualizer.bandFrequencies,
            gains: [-6, -3, 0, 2, 4, 6, 4, 2, 0, -2], prefix: [1, 250, 6, 9])
        for dark in [false, true] {
            buds.customEqualizerFeature = .loading
            let size = NSSize(width: 860, height: dark ? 440 : 560)
            let rect = NSRect(origin: .zero, size: size)
            let panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable, .utilityWindow],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let view = CustomEqualizerView(buds: buds, closeRequest: EQEditorCloseRequest(),
                                           localStore: fixture.store(), close: {})
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = CustomEqualizerPanelController.makeHost(rootView: view)
            panel.contentViewController = host
            panel.setContentSize(size)
            host.view.layoutSubtreeIfNeeded()
            XCTAssertTrue(host.sizingOptions.isEmpty)
            XCTAssertEqual(host.view.bounds.size, size)
            XCTAssertTrue(sliders(in: host.view).isEmpty)

            // Allow the independent local library load to finish before device readback.
            buds.customEqualizerFeature = .unknown
            for _ in 0..<100 {
                try await Task.sleep(nanoseconds: 10_000_000)
                host.view.layoutSubtreeIfNeeded()
                if !hasProgress(in: host.view) { break }
            }
            XCTAssertFalse(hasProgress(in: host.view))
            buds.customEqualizerFeature = .ready([curve])
            for _ in 0..<100 {
                try await Task.sleep(nanoseconds: 10_000_000)
                host.view.layoutSubtreeIfNeeded()
                if sliders(in: host.view).count == curve.gains.count { break }
            }
            let bands = sliders(in: host.view).sorted {
                $0.convert($0.bounds, to: host.view).minX < $1.convert($1.bounds, to: host.view).minX
            }
            XCTAssertEqual(bands.map { $0.integerValue }, curve.gains.map { Int($0) })
            XCTAssertEqual(host.view.bounds.size, size)
            XCTAssertFalse(panel.isVisible)
            let bitmap = try XCTUnwrap(host.view.bitmapImageRepForCachingDisplay(in: rect))
            host.view.cacheDisplay(in: rect, to: bitmap)
            XCTAssertGreaterThan(bitmap.pixelsWide, 0)
            if let output = ProcessInfo.processInfo.environment["EQ_PREVIEW_DIR"] {
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let name = dark ? "eq-compact-dark.png" : "eq-light.png"
                try png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
            }
        }
    }

    @MainActor
    private func hasProgress(in view: NSView) -> Bool {
        view is NSProgressIndicator || view.subviews.contains { hasProgress(in: $0) }
    }

    @MainActor
    private func sliders(in view: NSView) -> [NSSlider] {
        if let slider = view as? NSSlider { return [slider] }
        return view.subviews.flatMap { sliders(in: $0) }
    }
}
