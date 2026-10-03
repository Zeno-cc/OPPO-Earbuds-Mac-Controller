import XCTest
@testable import BudsCore
@testable import BudsBar

final class IntentStatusReadbackTests: XCTestCase {
    func testWakeReanchorsNewEvidenceWithoutRefreshingCachedObservationDates() throws {
        var dates = IntentObservationDates(date: Date(timeIntervalSince1970: 1000), uptime: 100)
        let beforeSleep = try XCTUnwrap(dates.date(for: 110))
        XCTAssertEqual(beforeSleep, Date(timeIntervalSince1970: 1010))
        dates.wake(date: Date(timeIntervalSince1970: 4610), uptime: 110, retaining: [110])
        XCTAssertEqual(dates.date(for: 110), beforeSleep, "A retained battery/firmware cache is still pre-sleep data")
        XCTAssertEqual(dates.date(for: 120), Date(timeIntervalSince1970: 4620), "Post-wake evidence uses the actual wall clock")
        dates.wake(date: Date(timeIntervalSince1970: 8220), uptime: 120, retaining: [110, 120])
        XCTAssertEqual(dates.date(for: 110), beforeSleep)
        XCTAssertEqual(dates.date(for: 120), Date(timeIntervalSince1970: 4620))
        XCTAssertEqual(dates.date(for: 125), Date(timeIntervalSince1970: 8225))
        XCTAssertNil(dates.date(for: .nan))
    }

    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        var writes: [[UInt8]] = []
        func open() { isOpen = true; eventHandler?(.opened) }
        func close() { isOpen = false; eventHandler?(.closed) }
        func send(_ bytes: [UInt8]) -> Bool { writes.append(bytes); return isOpen }
        func report() {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 4, 2, sequence: 9,
                                                       payload: [3, 1, 1, 4])))
        }
        func respond(_ query: [UInt8], payload: [UInt8]) {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, query[4], query[5] | 0x80,
                                                       sequence: query[6], payload: payload)))
        }
        var settingWrites: Int { writes.filter { $0.count > 5 && $0[5] == 4 }.count }
    }
    @MainActor private final class Harness {
        let clock = TestClock()
        let transport = Transport()
        let session: EarbudsSession
        let service: BudsCommandService
        var informationTime: TimeInterval? = 0
        init() {
            session = EarbudsSession(profile: .encoAir5Pro, transport: transport,
                now: { [clock] in clock.now }, scheduler: clock.schedule)
            session.open()
            clock.advance(by: 20) // Drain the existing bounded startup queries.
            service = BudsCommandService(session: session, targetDeviceID: "isolated-device",
                now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
        }
        func completeInformation() {
            XCTAssertTrue(session.retryDeviceInformationSync())
            clock.advance(by: 0.2)
            guard let firmwareQuery = transport.writes.last else { XCTFail("No firmware query"); return }
            XCTAssertEqual(firmwareQuery[4], 5)
            informationTime = clock.now
            transport.respond(firmwareQuery,
                payload: [0, 4] + Array("1,2,158,2,2,158,3,1,01,3,2,105".utf8))
            XCTAssertEqual(session.state.deviceInformationRefresh, .succeeded)
        }
        func readback() -> IntentStatusReadback {
            IntentStatusReadback(service: service, expected: [.information],
                informationObservedAt: { [weak self] in self?.informationTime },
                now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
        }
    }

    @MainActor
    func testCachedSuccessfulInformationDoesNotFinishRefreshButNewEvidenceDoes() async {
        let h = Harness()
        h.completeInformation()
        h.clock.advance(by: 1)
        let wait = h.readback()
        var dispatched = false
        var finished = false
        let task = Task { let outcome = await wait.refresh { dispatched = true }; finished = true; return outcome }
        for _ in 0..<100 where !dispatched { await Task.yield() }
        XCTAssertTrue(dispatched)
        h.transport.report()
        await Task.yield()
        XCTAssertFalse(finished, "A previously successful cached query is not this refresh")
        h.clock.advance(by: 1)
        h.completeInformation()
        let outcome = await task.value
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(h.service.activeRequestCount, 0)
        XCTAssertEqual(h.transport.settingWrites, 0, "The helper itself neither connects nor sends SET")
    }

    @MainActor
    func testReadOnlyRefreshDeadlineProducesFailureWithoutLateSuccess() async {
        let h = Harness()
        let wait = h.readback()
        var dispatched = false
        let task = Task { await wait.refresh { dispatched = true } }
        for _ in 0..<100 where !dispatched { await Task.yield() }
        XCTAssertTrue(dispatched)
        h.clock.advance(by: 15)
        let result = await task.value
        XCTAssertEqual(result, .failed)
        h.completeInformation()
        let lateResult = await task.value
        XCTAssertEqual(lateResult, .failed)
    }

    @MainActor
    func testSystemCancellationEndsWaitWithoutDispatchingDeviceSettings() async {
        let h = Harness()
        let wait = h.readback()
        var dispatched = false
        let task = Task { await wait.refresh { dispatched = true } }
        for _ in 0..<100 where !dispatched { await Task.yield() }
        XCTAssertTrue(dispatched)
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(outcome, .unavailable)
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.settingWrites, 0)
    }

    @MainActor
    func testSessionReplacementTerminatesRefreshRatherThanAcceptingNewDeviceData() async {
        let h = Harness()
        let wait = h.readback()
        var dispatched = false
        let task = Task { await wait.refresh { dispatched = true } }
        for _ in 0..<100 where !dispatched { await Task.yield() }
        XCTAssertTrue(dispatched)
        h.service.bind(session: nil, targetDeviceID: nil)
        let outcome = await task.value
        XCTAssertEqual(outcome, .unavailable)
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.settingWrites, 0)
    }
}
