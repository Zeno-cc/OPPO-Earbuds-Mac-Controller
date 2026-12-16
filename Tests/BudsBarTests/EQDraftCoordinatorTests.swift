import AppKit
import XCTest
@testable import BudsCore
@testable import BudsBar

final class EQDraftCoordinatorTests: XCTestCase {
    private func curve(name: String = "耳机", gain: Int8 = 0, selected: Bool = true, id: UInt8 = 7) -> CustomEqualizer {
        CustomEqualizer(name: name, frequencies: CustomEqualizer.bandFrequencies,
                        gains: Array(repeating: gain, count: 10), prefix: [selected ? 1 : 0, 250, 6, id])
    }

    func testT1717OnlySelectedDoesNotConflictAndSubmissionUsesLatestBaseline() throws {
        let original = curve()
        var editor = EQDraftCoordinator()
        editor.load(original)
        editor.draft?.gains[0] = 3
        let draft = editor.draft
        let latest = original.selecting(false)
        editor.observe([latest])
        XCTAssertFalse(editor.conflict)
        XCTAssertEqual(editor.draft, draft)
        XCTAssertEqual(editor.remote, latest)
        let submission = try XCTUnwrap(editor.prepareSubmission(latest: [latest]))
        XCTAssertEqual(submission.baseline, latest)
        XCTAssertEqual(submission.target.id, latest.id)
        XCTAssertFalse(submission.target.isSelected)
        XCTAssertEqual(submission.target.gains[0], 3)
    }

    func testT1718ActualChangesFreezeDraftAndRequireExplicitReviewAgain() throws {
        let original = curve()
        var editor = EQDraftCoordinator()
        editor.load(original)
        editor.draft?.name = "本地改名"
        editor.draft?.gains[0] = 3
        let draft = editor.draft
        let changed = curve(name: "手机改名", gain: 2)
        XCTAssertNil(editor.prepareSubmission(latest: [changed]))
        XCTAssertTrue(editor.conflict)
        XCTAssertEqual(editor.draft, draft)
        // Even a subsequent matching report cannot silently resolve a frozen draft.
        editor.observe([original])
        XCTAssertTrue(editor.conflict)
        editor.observe([changed])
        XCTAssertTrue(editor.approveLatestForOverwrite())
        XCTAssertFalse(editor.conflict)
        XCTAssertEqual(editor.draft, draft)
        let prepared = try XCTUnwrap(editor.prepareSubmission(latest: [changed]))
        XCTAssertEqual(prepared.baseline, changed)
        XCTAssertEqual(prepared.target.name, "本地改名")
        XCTAssertEqual(prepared.target.gains[0], 3)
        XCTAssertNil(editor.prepareSubmission(latest: [curve(name: "再次手机修改", gain: 1)]))
        XCTAssertEqual(editor.draft, draft)
    }

    func testNameFrequencyAndGainAreContentSelectedIsMetadata() {
        let original = curve()
        let unsupported = CustomEqualizer(name: original.name, frequencies: [32] + Array(original.frequencies.dropFirst()),
                                          gains: original.gains, prefix: original.prefix)
        for remote in [curve(name: "新名"), curve(gain: 1), unsupported] {
            var editor = EQDraftCoordinator()
            editor.load(original)
            editor.draft?.gains[0] = -3
            let draft = editor.draft
            editor.observe([remote])
            XCTAssertTrue(editor.conflict)
            XCTAssertEqual(editor.draft, draft)
        }
    }

    func testCleanDraftFollowsRemoteButDirtyDeletionIsRetainedAndCanBecomeLocal() {
        var clean = EQDraftCoordinator()
        clean.load(curve())
        clean.observe([curve(name: "新名", gain: 2)])
        XCTAssertFalse(clean.conflict)
        XCTAssertEqual(clean.draft?.name, "新名")
        XCTAssertFalse(clean.isDirty)
        var dirty = EQDraftCoordinator()
        dirty.load(curve())
        dirty.draft?.gains[0] = 3
        let draft = dirty.draft
        dirty.observe([])
        XCTAssertTrue(dirty.conflict)
        XCTAssertNil(dirty.remote)
        XCTAssertEqual(dirty.draft, draft)
        XCTAssertNil(dirty.prepareSubmission(latest: []))
        XCTAssertFalse(dirty.approveLatestForOverwrite())
        dirty.keepAsLocalDraft()
        XCTAssertTrue(dirty.isNew)
        XCTAssertFalse(dirty.conflict)
        XCTAssertEqual(dirty.draft, draft)
        XCTAssertEqual(dirty.target?.id, 0, "Explicit recreation uses new-curve ID, never the deleted slot")
    }

    func testLoadRemoteIsExplicitDiscardChoice() {
        var editor = EQDraftCoordinator()
        editor.load(curve())
        editor.draft?.gains[0] = 3
        let remote = curve(name: "手机", gain: -2)
        editor.observe([remote])
        XCTAssertTrue(editor.needsDepartureDecision)
        editor.loadRemoteDiscardingDraft()
        XCTAssertEqual(editor.draft, EQDraftContent(remote))
        XCTAssertFalse(editor.conflict)
        XCTAssertFalse(editor.isDirty)
        XCTAssertFalse(editor.needsDepartureDecision)
    }

    func testUnresolvedConflictStillRequiresDepartureChoiceWhenDraftReturnsToOldBase() {
        var editor = EQDraftCoordinator()
        editor.load(curve())
        editor.draft?.gains[0] = 3
        editor.observe([curve(gain: -2)])
        editor.draft?.gains[0] = 0 // Undo the local edit, not the remote change.
        XCTAssertFalse(editor.isDirty)
        XCTAssertTrue(editor.conflict)
        XCTAssertTrue(editor.needsDepartureDecision, "Close/switch must not silently drop the retained old content")
        XCTAssertNil(editor.prepareSubmission(latest: [curve(gain: -2)]))
        editor.markSaved() // The explicit save choice preserves that content locally.
        XCTAssertFalse(editor.needsDepartureDecision)
    }

    func testConflictCopyAndOfflineSaveKeepDraftWithoutAnyDeviceWrite() async throws {
        let fixture = try LibraryTestFixture()
        var editor = EQDraftCoordinator()
        editor.load(curve())
        editor.draft?.gains[0] = 3
        editor.observe([curve(name: "手机", gain: -1)])
        let draft = editor.draft
        let store = fixture.store()
        let saved = try await store.save(try XCTUnwrap(editor.target))
        editor.keepAsLocalDraft()
        editor.markSaved()
        XCTAssertEqual(editor.draft, draft)
        XCTAssertEqual(saved.gains[0], 3)
        XCTAssertFalse(editor.needsDepartureDecision)
        XCTAssertTrue(editor.isNew)
        let restored = try XCTUnwrap(saved.draft)
        var offline = EQDraftCoordinator()
        offline.startLocal(restored, alreadySaved: true)
        XCTAssertFalse(offline.needsDepartureDecision)
        offline.draft?.name = "离线改稿"
        XCTAssertTrue(offline.needsDepartureDecision)
        let updated = try await store.update(id: saved.id, curve: try XCTUnwrap(offline.target), expectedRevision: saved.revision)
        offline.markSaved()
        XCTAssertEqual(updated.id, saved.id)
        XCTAssertEqual(updated.revision, 2)
        XCTAssertFalse(offline.needsDepartureDecision)
    }

    func testDepartureSaveDiscardContinueAndFailedSavePreserveUnsavedDraft() async throws {
        let fixture = try LibraryTestFixture()
        var editor = EQDraftCoordinator()
        editor.startLocal(.newCurve(name: "草稿"))
        editor.draft?.gains[0] = 4
        let draft = editor.draft
        XCTAssertTrue(editor.needsDepartureDecision)
        // Continue editing leaves content and departure requirement untouched.
        XCTAssertEqual(editor.draft, draft)
        let failing = fixture.store { if $0 == .temporaryWritten { throw CocoaError(.fileWriteUnknown) } }
        do { _ = try await failing.save(try XCTUnwrap(editor.target)); XCTFail("Failure not injected") }
        catch {}
        XCTAssertTrue(editor.needsDepartureDecision)
        XCTAssertEqual(editor.draft, draft)
        _ = try await fixture.store().save(try XCTUnwrap(editor.target))
        editor.markSaved()
        XCTAssertFalse(editor.needsDepartureDecision)
        XCTAssertEqual(editor.draft, draft)
        editor.draft?.gains[0] = 5
        XCTAssertTrue(editor.needsDepartureDecision)
        editor.load(curve()) // Explicit discard before switching to a selected entry.
        XCTAssertFalse(editor.needsDepartureDecision)
        XCTAssertEqual(editor.draft?.gains[0], 0)
    }

    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        var sent: [[UInt8]] = []
        func open() { isOpen = true; eventHandler?(.opened) }
        func close() { isOpen = false; eventHandler?(.closed) }
        func send(_ bytes: [UInt8]) -> Bool { sent.append(bytes); return isOpen }
        func respond(_ query: [UInt8], curves: [CustomEqualizer]) {
            let payload: [UInt8] = [0, UInt8(curves.count)] + curves.flatMap {
                [$0.prefix[0]] + Array($0.writePayload!.dropFirst())
            }
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, query[4], query[5] | 0x80,
                                                       sequence: query[6], payload: payload)))
        }
        func report(_ curves: [CustomEqualizer]) {
            let payload: [UInt8] = [UInt8(curves.count)] + curves.flatMap {
                [$0.prefix[0]] + Array($0.writePayload!.dropFirst())
            }
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 6, 5, sequence: 99, payload: payload)))
        }
        var writes: [[UInt8]] { sent.filter { $0.count > 5 && Array($0[4...5]) == [0x18, 4] } }
    }

    @MainActor private final class Harness {
        let clock = TestClock()
        let transport = Transport()
        let session: EarbudsSession
        let service: BudsCommandService
        init() {
            session = EarbudsSession(profile: .encoAir5Pro, transport: transport,
                now: { [clock] in clock.now }, scheduler: clock.schedule)
            session.open()
            clock.advance(by: 12)
            service = BudsCommandService(session: session, targetDeviceID: "fixture-device",
                now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
        }
        func readback() -> EQDraftReadback {
            EQDraftReadback(service: service, schedule: { [clock] delay, work in
                clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
            })
        }
        func load(_ curves: [CustomEqualizer]) throws {
            XCTAssertTrue(service.refreshCustomEqualizer())
            let query = try XCTUnwrap(transport.sent.last)
            XCTAssertEqual(Array(query[4...5]), [0x22, 1])
            transport.respond(query, curves: curves)
            clock.advance(by: 0.2)
        }
    }

    @MainActor
    func testFreshReadIgnoresReportUsesNewestBaselineAndSETNeedsFullReadback() async throws {
        let h = Harness()
        let original = curve()
        try h.load([original])
        var editor = EQDraftCoordinator()
        editor.load(original); editor.draft?.gains[0] = 3
        let lease = try XCTUnwrap(h.service.acquireWriteLease())
        defer { h.service.releaseWriteLease(lease) }
        let readback = h.readback()
        let task = Task { try await readback.read() }
        for _ in 0..<10 { await Task.yield() }
        let query = try XCTUnwrap(h.transport.sent.last)
        XCTAssertEqual(Array(query[4...5]), [0x22, 1])
        let latest = original.selecting(false)
        h.transport.report([latest])
        XCTAssertTrue(h.transport.writes.isEmpty)
        XCTAssertEqual(h.session.observerCount, 1, "Readback borrows the existing service observation bridge")
        h.clock.advance(by: 0.2)
        h.transport.respond(query, curves: [latest])
        // A failed fixture response must reach a bounded read failure, not hang XCTest.
        h.clock.advance(by: 15)
        let values = try await task.value
        XCTAssertEqual(values, [latest])
        XCTAssertEqual(h.session.observerCount, 1)
        let prepared = try XCTUnwrap(editor.prepareSubmission(latest: values))
        XCTAssertEqual(prepared.baseline, latest)
        let handle = h.service.submit(.manageCustomEqualizer(.update, baseline: prepared.baseline,
                                                            target: prepared.target), source: "eqEditor", lease: lease)
        XCTAssertTrue(handle.isAccepted)
        h.clock.advance(by: 0.2)
        XCTAssertEqual(h.transport.writes.count, 1)
        XCTAssertNil(handle.receipt.result)
        // An unsolicited matching report alone is not this management query's confirmation.
        h.transport.report([prepared.target.selecting(true)])
        XCTAssertNil(handle.receipt.result)
        // SET and its verification query each occupy the queue's 150 ms pacing lane.
        h.clock.advance(by: 0.2)
        let confirmation = try XCTUnwrap(h.transport.sent.last)
        XCTAssertEqual(Array(confirmation[4...5]), [0x22, 1])
        h.transport.respond(confirmation, curves: [prepared.target.selecting(true)])
        XCTAssertEqual(handle.receipt.stage, .terminal, "A full readback must complete the real request")
        // Preserve the failure assertion above but ensure result() cannot wait forever.
        if handle.receipt.stage != .terminal { h.clock.advance(by: 15) }
        let result = await handle.result()
        XCTAssertEqual(result.result, .confirmed)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testPreflightContentConflictProducesNoSETAndRetainsDraft() async throws {
        let h = Harness()
        let original = curve()
        try h.load([original])
        var editor = EQDraftCoordinator()
        editor.load(original); editor.draft?.gains[0] = 3
        let draft = editor.draft
        let readback = h.readback()
        let task = Task { try await readback.read() }
        for _ in 0..<10 { await Task.yield() }
        h.transport.respond(try XCTUnwrap(h.transport.sent.last), curves: [curve(name: "手机", gain: -1)])
        h.clock.advance(by: 15)
        let values = try await task.value
        XCTAssertNil(editor.prepareSubmission(latest: values))
        XCTAssertEqual(editor.draft, draft)
        XCTAssertTrue(editor.conflict)
        XCTAssertTrue(h.transport.writes.isEmpty)
    }

    @MainActor
    func testReadTimeoutAndDisconnectEndWaitAndRemoveObserversWithoutWrites() async throws {
        for disconnect in [false, true] {
            let h = Harness()
            let readback = h.readback()
            let task = Task { try await readback.read() }
            for _ in 0..<10 { await Task.yield() }
            if disconnect { h.session.close() } else { h.clock.advance(by: 15) }
            do { _ = try await task.value; XCTFail("Unavailable fresh read succeeded") }
            catch { XCTAssertTrue(error is EQDraftReadback.ReadError) }
            XCTAssertEqual(h.session.observerCount, 1)
            XCTAssertTrue(h.transport.writes.isEmpty)
        }
    }

    @MainActor
    func testNativeWindowCloseRoutesRequestWithoutClosingOrCancellingDeviceRequest() async throws {
        let fixture = try LibraryTestFixture()
        let h = Harness()
        let settings = AppSettings(defaults: fixture.defaults)
        let buds = Buds(session: h.session, now: { h.clock.now }, scheduleTimeout: { delay, work in
            h.clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
        }, settings: settings)
        let signal = EQEditorCloseRequest()
        let controller = CustomEqualizerPanelController(buds: buds, closeRequest: signal)
        let handle = h.service.submit(.gameMode(true), source: "fixture")
        let stage = handle.receipt.stage
        let writes = h.transport.sent.count
        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        XCTAssertFalse(controller.windowShouldClose(window))
        XCTAssertEqual(signal.revision, 1)
        XCTAssertEqual(handle.receipt.stage, stage)
        XCTAssertEqual(h.transport.sent.count, writes)
        XCTAssertNil(handle.receipt.result)
        signal.request() // Same signal used for subsequent close routes.
        XCTAssertEqual(signal.revision, 2)
        h.clock.advance(by: 15)
    }
}
