import XCTest
@testable import BudsBar
import BudsCore

final class ConnectionHUDValidityTests: XCTestCase {
    @MainActor
    private final class Harness {
        let panel = ConnectionHUDPanelController()
        var busy = false
        var enabled = true
        var reconnectEnabled = true
        var details = true
        var snapshotRequests = 0
        lazy var coordinator = ConnectionHUDCoordinator(
            panelController: panel,
            snapshot: { [unowned self] event in
                snapshotRequests += 1
                return HUDSnapshot(
                    deviceName: "Same name on either device",
                    isConnected: event != .unexpectedDisconnected,
                    battery: BatteryPresentation(
                        vendor: BatteryState(), system: BatteryState(),
                        placement: EarbudsPlacementState()),
                    noiseControlText: details ? "ANC" : nil)
            },
            isEnabled: { [unowned self] event in
                enabled && (event != .reconnected || reconnectEnabled)
            },
            isSlotBusy: { [unowned self] in busy })

        func observe(_ connected: Bool, deliberate: Bool = false, identity: String? = nil) {
            coordinator.observe(.init(
                isConnected: connected, suppressUnexpectedDisconnect: deliberate,
                deviceIdentity: identity))
        }

        func close() {
            coordinator.stabilize(with: .init(isConnected: false))
        }
    }

    @MainActor
    private func allowScheduledWork(after delay: TimeInterval) async {
        let elapsed = expectation(description: "Scheduled HUD work has reached its deadline")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { elapsed.fulfill() }
        let result = await XCTWaiter.fulfillment(of: [elapsed], timeout: delay + 2)
        XCTAssertEqual(result, .completed)
    }

    @MainActor
    func testReleasedSlotDoesNotPresentBeforeProcessingDeliberateDisconnect() async {
        let h = Harness()
        defer { h.close() }
        h.busy = true
        h.observe(false)
        h.observe(true)
        h.busy = false
        h.observe(false, deliberate: true)
        h.coordinator.retryDeferredPresentation()
        XCTAssertNil(h.panel.visibleEvent)
        XCTAssertEqual(h.snapshotRequests, 0, "An obsolete event must not even request a snapshot")
    }

    @MainActor
    func testReadinessWaitIsCancelledByDeliberateDisconnect() async {
        let h = Harness()
        defer { h.close() }
        h.details = false
        h.observe(false)
        h.observe(true)
        h.observe(false, deliberate: true)
        await allowScheduledWork(after: 1.1)
        XCTAssertNil(h.panel.visibleEvent)
    }

    @MainActor
    func testReadinessCompletionRespectsBusySlotAndValidEventSurvives() async {
        let h = Harness()
        defer { h.close() }
        h.details = false
        h.observe(false)
        h.observe(true)
        h.busy = true
        await allowScheduledWork(after: 1.1)
        XCTAssertNil(h.panel.visibleEvent)
        h.details = true
        h.busy = false
        h.coordinator.retryDeferredPresentation()
        XCTAssertEqual(h.panel.visibleEvent, .connected)
    }

    @MainActor
    func testReadinessCompletionRechecksPreferenceWithoutAnotherObservation() async {
        let h = Harness()
        defer { h.close() }
        h.details = false
        h.observe(false)
        h.observe(true)
        h.enabled = false
        await allowScheduledWork(after: 1.1)
        XCTAssertNil(h.panel.visibleEvent)
        h.enabled = true
        h.coordinator.retryDeferredPresentation()
        XCTAssertNil(h.panel.visibleEvent, "Discarded events must not replay when enabled")
    }

    @MainActor
    func testValidReadinessTimeoutStillPresentsWithoutDetails() async {
        let h = Harness()
        defer { h.close() }
        h.details = false
        h.observe(false)
        h.observe(true)
        await allowScheduledWork(after: 1.1)
        XCTAssertEqual(h.panel.visibleEvent, .connected)
    }

    @MainActor
    func testDetailsArrivalPresentsValidWaitingEvent() async {
        let h = Harness()
        defer { h.close() }
        h.details = false
        h.observe(false)
        h.observe(true)
        XCTAssertNil(h.panel.visibleEvent)
        h.details = true
        h.observe(true)
        XCTAssertEqual(h.panel.visibleEvent, .connected)
    }

    @MainActor
    func testReconnectRemovesDisconnectCardEvenWhenReconnectNotificationIsDisabled() async {
        let h = Harness()
        defer { h.close() }
        h.observe(true)
        h.observe(false)
        await allowScheduledWork(after: 0.75)
        XCTAssertEqual(h.panel.visibleEvent, .unexpectedDisconnected)
        h.reconnectEnabled = false
        h.observe(true)
        XCTAssertNil(h.panel.visibleEvent)
    }

    @MainActor
    func testDisconnectImmediatelyInvalidatesConnectedCardBeforeDebounce() async {
        let h = Harness()
        defer { h.close() }
        h.observe(false)
        h.observe(true)
        XCTAssertEqual(h.panel.visibleEvent, .connected)
        h.observe(false)
        XCTAssertNil(h.panel.visibleEvent)
    }

    @MainActor
    func testPreferenceDiscardsSlotWaitAndVisibleCard() async {
        let h = Harness()
        defer { h.close() }
        h.busy = true
        h.observe(false)
        h.observe(true)
        h.enabled = false
        h.coordinator.retryDeferredPresentation()
        h.busy = false
        h.enabled = true
        h.coordinator.retryDeferredPresentation()
        XCTAssertNil(h.panel.visibleEvent)
        h.observe(false, deliberate: true)
        h.observe(true)
        XCTAssertEqual(h.panel.visibleEvent, .connected)
        h.enabled = false
        h.observe(true)
        XCTAssertNil(h.panel.visibleEvent)
    }

    @MainActor
    func testIdentitySwitchDiscardsSlotWaitAndResetsDeduplication() async {
        let h = Harness()
        defer { h.close() }
        h.busy = true
        h.observe(false, identity: "A")
        h.observe(true, identity: "A")
        h.busy = false
        h.observe(false, identity: "B")
        h.coordinator.retryDeferredPresentation()
        XCTAssertNil(h.panel.visibleEvent)
        XCTAssertEqual(h.snapshotRequests, 0)
        h.observe(true, identity: "B")
        XCTAssertEqual(h.panel.visibleEvent, .connected)
        h.observe(true, identity: "C")
        XCTAssertNil(h.panel.visibleEvent, "Connected identity changes establish a silent baseline")
    }

    @MainActor
    func testIdentitySwitchCancelsReadinessAndPendingDisconnect() async {
        let h = Harness()
        defer { h.close() }
        h.details = false
        h.observe(false, identity: "A")
        h.observe(true, identity: "A")
        h.observe(true, identity: "B")
        await allowScheduledWork(after: 1.1)
        XCTAssertNil(h.panel.visibleEvent)
        h.observe(false, identity: "B")
        h.observe(false, identity: "C")
        await allowScheduledWork(after: 0.75)
        XCTAssertNil(h.panel.visibleEvent)
    }

    @MainActor
    func testRebaselineClearsWaitingAndVisiblePresentation() async {
        let h = Harness()
        defer { h.close() }
        h.busy = true
        h.observe(false)
        h.observe(true)
        h.coordinator.stabilize(with: .init(isConnected: false))
        h.busy = false
        h.coordinator.retryDeferredPresentation()
        XCTAssertNil(h.panel.visibleEvent)
        h.observe(true, identity: "B")
        h.observe(false, deliberate: true, identity: "B")
        h.observe(true, identity: "B")
        XCTAssertEqual(h.panel.visibleEvent, .connected)
        h.coordinator.stabilize(with: .init(isConnected: true, deviceIdentity: "B"))
        XCTAssertNil(h.panel.visibleEvent)
    }

    func testSuppressionArrivingDuringDebounceCancelsDisconnectAndReconnectSemantics() {
        var experience = ConnectionExperience()
        _ = experience.observe(.init(isConnected: true))
        _ = experience.observe(.init(isConnected: false))
        XCTAssertEqual(experience.observe(.init(
            isConnected: false, suppressUnexpectedDisconnect: true)), [.cancelUnexpectedDisconnect])
        XCTAssertNil(experience.confirmUnexpectedDisconnect())
        XCTAssertEqual(experience.observe(.init(isConnected: true)), [.present(.connected)])
    }
}
