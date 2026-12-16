import XCTest
import SwiftUI
@testable import BudsBar
import BudsCore

final class ReducedMotionTests: XCTestCase {
    func testReducedHUDNeverVisitsCompactGeometryDuringItsPresentation() {
        var lifecycle = HUDPresentationLifecycle()
        XCTAssertEqual(lifecycle.start(reduceMotion: true), .expanded)
        XCTAssertEqual(lifecycle.restartExpansion(), .expanded)
        let exit = lifecycle.advance()
        XCTAssertTrue(exit.usesExpandedGeometry)
        XCTAssertTrue(exit.showsBattery)
        XCTAssertTrue(exit.showsMode)
        XCTAssertEqual(lifecycle.advance(), .hidden)
    }

    func testEnablingReducedMotionDuringExpansionAndDismissalKeepsFeedback() {
        var expanding = HUDPresentationLifecycle()
        _ = expanding.start()
        _ = expanding.advance()
        XCTAssertEqual(expanding.enableReducedMotion(), .expanded)
        XCTAssertTrue(expanding.beginDismissal().usesExpandedGeometry)
        var collapsing = HUDPresentationLifecycle()
        _ = collapsing.start()
        for _ in 0..<6 { _ = collapsing.advance() }
        XCTAssertTrue(collapsing.enableReducedMotion().usesExpandedGeometry)
        XCTAssertEqual(collapsing.advance(), .hidden)
    }

    @MainActor
    func testReducedHUDViewRetainsActualGeometryAndContentWhileFading() async {
        let model = ConnectionHUDViewModel()
        model.reduceMotion = true
        model.snapshot = HUDSnapshot(deviceName: "OPPO Enco Air5 Pro", isConnected: true,
            battery: BatteryPresentation(vendor: BatteryState(), system: BatteryState(),
                                         placement: EarbudsPlacementState()),
            noiseControlText: "降噪 · 深度")
        let surface = HUDRenderState()
        surface.contentSize = HUDPanelLayout.expandedSize(event: .connected, hasBattery: false, hasMode: true)
        surface.layout = HUDLayout(frame: CGRect(origin: .zero, size: surface.contentSize),
                                   clearance: 0, shoulder: 0, seedWidth: 160, classic: false)
        surface.pose = HUDPose(size: surface.contentSize, alpha: 1, reveal: 1)
        let host = NSHostingView(rootView: ConnectionHUDView(model: model, surface: surface))
        model.presentationState = .expanded
        let expanded = host.fittingSize
        model.presentationState = .fadingExpanded
        surface.pose.alpha = 0.5
        let fading = host.fittingSize
        XCTAssertEqual(expanded, fading)
        XCTAssertGreaterThan(expanded.width, HUDPanelLayout.compactSize.width)
        XCTAssertGreaterThan(expanded.height, HUDPanelLayout.compactSize.height)
    }
}
