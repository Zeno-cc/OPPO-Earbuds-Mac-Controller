import SwiftUI
import XCTest
@testable import BudsBar

final class HUDStyleTests: XCTestCase {
    func testStyleRoundTripPreservesNotificationSwitches() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HUDStyle.read(from: defaults), .automatic)
        defaults.set("unknown", forKey: HUDStyle.defaultsKey)
        XCTAssertEqual(HUDStyle.read(from: defaults), .automatic)

        let settings = AppSettings(defaults: defaults)
        settings.setConnectHUDEnabled(false)
        settings.setReconnectHUDEnabled(true)
        settings.setUnexpectedDisconnectHUDEnabled(false)
        XCTAssertEqual(HUDStyle.allCases.map(\.title), ["自动", "始终悬浮", "经典右上角"])
        for style in [HUDStyle.floating, .classic, .automatic] {
            style.save(to: defaults, center: NotificationCenter())
            let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertEqual(HUDStyle.read(from: reopened), style)
            let restored = AppSettings(defaults: reopened)
            XCTAssertFalse(restored.connectHUDEnabled)
            XCTAssertTrue(restored.reconnectHUDEnabled)
            XCTAssertFalse(restored.unexpectedDisconnectHUDEnabled)
        }
    }

    func testNotifiesOnceAfterPersistingAChange() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = NotificationCenter()
        let changed = expectation(description: "One style change")
        changed.assertForOverFulfill = true
        let token = center.addObserver(forName: .hudStyleDidChange, object: nil, queue: nil) { _ in
            XCTAssertEqual(UserDefaults(suiteName: suite)?.string(forKey: HUDStyle.defaultsKey),
                           HUDStyle.floating.rawValue)
            changed.fulfill()
        }
        defer { center.removeObserver(token) }
        HUDStyle.floating.save(to: defaults, center: center)
        HUDStyle.floating.save(to: defaults, center: center)
        wait(for: [changed], timeout: 1)
    }

    @MainActor
    func testArtworkKeepsBothFootprintsInLightAndDark() async throws {
        for size in [EarbudsArtworkView.Size.compact, .hero] {
            for scheme in [ColorScheme.light, .dark] {
                let view = EarbudsArtworkView(size: size).environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.cgImage)
                XCTAssertEqual(image.width, Int(size.dimension * 2))
                XCTAssertEqual(image.height, image.width)
            }
        }
    }
}
