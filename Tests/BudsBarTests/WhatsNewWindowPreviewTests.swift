import AppKit
import XCTest
@testable import BudsBar

final class WhatsNewWindowPreviewTests: XCTestCase {
    @MainActor
    func testReleaseNotesFitNativePanelInBothAppearances() async throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let controller = WhatsNewPanelController()
            let panel = controller.panel
            defer { panel.close() }
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let view = try XCTUnwrap(panel.contentViewController?.view)
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            XCTAssertFalse(panel.isVisible)
            XCTAssertNil(panel.sheetParent)
            XCTAssertEqual(view.bounds.width, WhatsNewView.contentWidth, accuracy: 1)
            XCTAssertGreaterThan(view.fittingSize.height, 0)
            XCTAssertGreaterThanOrEqual(view.bounds.height, view.fittingSize.height - 1)

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            XCTAssertGreaterThan(bitmap.pixelsWide, 0)
            XCTAssertGreaterThan(bitmap.pixelsHigh, 0)
            if let directory = ProcessInfo.processInfo.environment["WHATS_NEW_PREVIEW_DIR"] {
                let name = dark ? "whats-new-dark.png" : "whats-new-light.png"
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            }
        }
    }
}
