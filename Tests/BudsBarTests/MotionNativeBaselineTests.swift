import AppKit
import Combine
import SwiftUI
import XCTest
import BudsCore
@testable import BudsBar

/// Native window observations; synthetic snapshots never claim radio/hardware acceptance.
final class MotionNativeBaselineTests: XCTestCase {
    @MainActor
    private func settle(_ interval: TimeInterval) async {
        let deadline = expectation(description: "Native presentation reaches observation point")
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { deadline.fulfill() }
        let result = await XCTWaiter.fulfillment(of: [deadline], timeout: interval + 2)
        XCTAssertEqual(result, .completed)
    }

    @MainActor
    func testObserveInterruptedAndLateDataHUDGeometry() async throws {
        _ = NSApplication.shared
        let controller = ConnectionHUDPanelController()
        controller.surface.style = { .floating }
        defer { controller.dismissImmediately() }
        func snapshot(details: Bool) -> HUDSnapshot {
            HUDSnapshot(deviceName: "OPPO Enco Air5 Pro", isConnected: true,
                battery: BatteryPresentation(vendor: details
                    ? BatteryState(left: .init(level: 80), right: .init(level: 90)) : BatteryState(),
                    system: BatteryState(), placement: EarbudsPlacementState()),
                noiseControlText: details ? "降噪 · 深度" : nil)
        }
        var samples: [HUDPose] = []
        let observer = controller.surface.render.$pose.sink { samples.append($0) }
        defer { observer.cancel() }
        controller.show(event: .connected, snapshot: snapshot(details: false))
        await settle(0.40)
        let window = controller.surface.panel
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(window.ignoresMouseEvents)
        let top = window.frame.maxY
        let model = try XCTUnwrap((window.contentViewController as? NSHostingController<ConnectionHUDView>)?.rootView.model)
        XCTAssertTrue(samples.contains { $0.alpha > 0 && $0.alpha < 1 },
                      "The transparent window must paint intermediate frames")
        if !model.reduceMotion {
            XCTAssertTrue(samples.contains { $0.size.width > 160 && $0.size.width < 330 })
            XCTAssertTrue(samples.contains { $0.size.height > 28 && $0.size.height < 92 })
        }
        print("Native HUD expanding: panel=\(window.frame.size), state=\(model.presentationState)")
        controller.show(event: .unexpectedDisconnected, snapshot: snapshot(details: false))
        await settle(0.50)
        print("Native HUD reversed: panel=\(window.frame.size), host=\(window.contentView?.fittingSize ?? .zero), state=\(model.presentationState)")
        controller.show(event: .reconnected, snapshot: snapshot(details: false))
        await settle(0.50)
        controller.update(snapshot: snapshot(details: true))
        await settle(0.25)
        print("Native HUD late-data: panel=\(window.frame.size), host=\(window.contentView?.fittingSize ?? .zero), state=\(model.presentationState)")
        XCTAssertEqual(controller.visibleEvent, .reconnected)
        XCTAssertEqual(window.frame.maxY, top)
        XCTAssertEqual(controller.surface.render.pose.size, CGSize(width: 350, height: 120))
        XCTAssertEqual(controller.surface.render.pose.reveal, 1)
        XCTAssertEqual(window.frame.size, HUDPanelLayout.expandedSize(event: .reconnected, hasBattery: true, hasMode: true))
        controller.dismiss()
        await settle(0.05)
        controller.show(event: .reconnected, snapshot: snapshot(details: true))
        await settle(0.60)
        XCTAssertEqual(controller.visibleEvent, .reconnected, "An old fade completion cannot hide the new event")
        XCTAssertEqual(window.frame.maxY, top)
        XCTAssertEqual(controller.surface.render.pose.size, CGSize(width: 350, height: 120))
        XCTAssertEqual(controller.surface.render.pose.reveal, 1)
        XCTAssertEqual(window.frame.size, HUDPanelLayout.expandedSize(event: .reconnected, hasBattery: true, hasMode: true))
    }
}
