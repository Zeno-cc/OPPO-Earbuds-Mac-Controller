import XCTest
@testable import BudsCore
@testable import BudsBar

/// Synthetic fault/timing coverage over the real service and queue, not hardware evidence.
final class SceneExecutionTests: XCTestCase {
    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        var sent: [[UInt8]] = []
        var failNextSET = false

        func open() { isOpen = true; eventHandler?(.opened) }
        func close() { isOpen = false; eventHandler?(.closed) }
        func send(_ bytes: [UInt8]) -> Bool {
            sent.append(bytes)
            if Self.isSET(bytes), failNextSET { failNextSET = false; return false }
            return isOpen
        }
        static func isSET(_ bytes: [UInt8]) -> Bool {
            bytes.count > 5 && bytes[5] == 4 && [UInt8(4), 6, 3, 0x18].contains(bytes[4])
        }
        var writes: [[UInt8]] { sent.filter(Self.isSET) }
        var writeOpcodes: [[UInt8]] { writes.map { Array($0[4...5]) } }
        func reportNoise(_ value: UInt16) {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 4, 2, sequence: 90,
                payload: [3, 1, 1, UInt8(truncatingIfNeeded: value), UInt8(value >> 8)])))
        }
        func reportPreset(_ preset: EQPreset) {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 4, 5, sequence: 91, payload: [preset.rawValue])))
        }
        func respond(to query: [UInt8], payload: [UInt8]) {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, query[4], query[5] | 0x80,
                sequence: query[6], payload: payload)))
        }
        func reportCurves(_ curves: [CustomEqualizer]) {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 6, 5, sequence: 92,
                payload: Array(Self.list(curves).dropFirst()))))
        }
        static func list(_ curves: [CustomEqualizer]) -> [UInt8] {
            [0, UInt8(curves.count)] + curves.flatMap { [$0.prefix[0]] + Array($0.writePayload!.dropFirst()) }
        }
    }

    @MainActor
    private final class Harness {
        let clock = TestClock()
        let transport = Transport()
        let session: EarbudsSession
        let service: BudsCommandService
        let coordinator: SceneCoordinator
        let directory: URL
        let suite: String
        let defaults: UserDefaults

        init() {
            suite = "SceneExecutionTests.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suite)!
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
            session = EarbudsSession(profile: .encoAir5Pro, transport: transport,
                now: { [clock] in clock.now }, scheduler: clock.schedule)
            session.open()
            // Exhaust existing startup queries; scene tests own subsequent responses.
            clock.advance(by: 12)
            service = BudsCommandService(session: session, targetDeviceID: "synthetic-device",
                now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
            coordinator = SceneCoordinator(service: service,
                store: SceneStore(libraryStore: LocalEqualizerStore(suiteName: suite, directory: directory)),
                profile: { .encoAir5Pro }, now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
        }
        func cleanUp() {
            coordinator.shutdown()
            service.bind(session: nil, targetDeviceID: nil)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func query(_ opcode: [UInt8]) throws -> [UInt8] {
            let query = try XCTUnwrap(transport.sent.last)
            XCTAssertEqual(Array(query[4...5]), opcode)
            return query
        }
        func respondCurves(_ curves: [CustomEqualizer]) throws {
            transport.respond(to: try query([0x22, 1]), payload: Transport.list(curves))
        }
        func bind(_ scene: SceneDefinition, curves: [CustomEqualizer], choose id: UInt8) throws {
            coordinator.prepareBinding(for: scene)
            // This helper models a curve already selected on the device. Explicit
            // activation and creation are exercised separately below.
            try respondCurves(curves.map { $0.selecting($0.id == id) })
            XCTAssertTrue(coordinator.confirmBinding(for: scene, curveID: id))
            clock.advance(by: 0.2)
        }
        func blockWithRead(timeout: TimeInterval = 30) {
            _ = session.enqueueQuery(PendingCommand(packet: [0x42], sequence: 0,
                timeout: timeout, retryLimit: 0, responseMatcher: { $0.opcode == 0x7781 })) { _ in }
        }
        func finishBlockingRead() {
            transport.eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 0x77, 0x81, sequence: 0, payload: [])))
        }
        func observeGame(_ enabled: Bool) throws {
            XCTAssertTrue(service.refreshSoundFeatures())
            transport.respond(to: try query([0x0f, 1]), payload: [0, EQPreset.original.rawValue])
            clock.advance(by: 0.2)
            transport.respond(to: try query([0x0d, 1]), payload: [0, 1, 6, enabled ? 1 : 0])
            clock.advance(by: 0.2)
        }
        func confirmGame(_ enabled: Bool) throws {
            clock.advance(by: 0.2)
            transport.respond(to: try query([0x0d, 1]), payload: [0, 1, 6, enabled ? 1 : 0])
        }
        func confirmPreset(_ preset: EQPreset) throws {
            clock.advance(by: 0.2)
            transport.respond(to: try query([0x0f, 1]), payload: [0, preset.rawValue])
        }
    }

    private func curve(id: UInt8 = 7, selected: Bool = false, gain: Int8 = 0) -> CustomEqualizer {
        CustomEqualizer(name: "音乐", frequencies: CustomEqualizer.bandFrequencies,
            gains: Array(repeating: gain, count: 10), prefix: [selected ? 1 : 0, 250, 6, id])
    }
    private func customScene(_ curve: CustomEqualizer) -> SceneDefinition {
        SceneDefinition(name: "听歌", noise: .ancLevel(.max),
            eq: .customSnapshot(SceneEQSnapshot(name: curve.name, gainsDb: curve.gains)), gameMode: .enabled(false))
    }

    @MainActor
    func testT1701AllKeepHasNoSETAndCannotPersist() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let scene = SceneDefinition(name: "空场景")
        let run = h.coordinator.apply(scene)
        XCTAssertEqual(run.state.failure, .invalidScene)
        XCTAssertEqual(run.state.phase, .failed)
        do { _ = try await h.coordinator.save(scene); XCTFail("All-keep cannot be saved") }
        catch { XCTAssertEqual(error as? SceneValidationError, .allKeep) }
        XCTAssertEqual(h.transport.writes.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.directory.path))
    }

    @MainActor
    func testFullSuccessUsesEQNoiseGameOrderAndOneDeepSET() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let scene = SceneDefinition(name: "专注", noise: .ancLevel(.max), eq: .preset(.bass), gameMode: .enabled(false))
        let run = h.coordinator.apply(scene)
        XCTAssertEqual(h.transport.writeOpcodes, [[6, 4]])
        XCTAssertFalse(run.state.phase.isTerminal)
        try h.confirmPreset(.bass)
        h.clock.advance(by: 0.2)
        XCTAssertEqual(h.transport.writeOpcodes, [[6, 4], [4, 4]])
        XCTAssertEqual(Array(h.transport.writes[1].suffix(3)), [1, 1, 0x10], "Depth sends the level directly")
        h.transport.reportNoise(0x10)
        h.clock.advance(by: 0.2)
        try h.confirmGame(false)
        XCTAssertEqual(run.state.phase, .completed)
        XCTAssertEqual(run.state.steps.map(\.phase), [.confirmed, .confirmed, .confirmed])
        XCTAssertEqual(h.transport.writeOpcodes, [[6, 4], [4, 4], [3, 4]])
        XCTAssertNil(h.session.writeLeaseID)
        XCTAssertEqual(h.coordinator.match(scene), .matching)
    }

    @MainActor
    func testAllFreshTargetsAreUnchangedAndFiveSecondBoundaryDoesNotWrite() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        try h.observeGame(false)
        h.transport.reportNoise(0x10)
        let scene = SceneDefinition(name: "专注", noise: .ancLevel(.max), gameMode: .enabled(false))
        let run = h.coordinator.apply(scene)
        XCTAssertEqual(run.state.phase, .completed)
        XCTAssertEqual(run.state.steps.map(\.phase), [.unchanged, .unchanged])
        h.clock.advance(by: 5)
        let noiseOnly = SceneDefinition(name: "降噪", noise: .ancLevel(.max))
        XCTAssertEqual(h.coordinator.apply(noiseOnly).state.steps.first?.phase, .unchanged)
        XCTAssertEqual(h.transport.writes.count, 0)
        h.clock.advance(by: 0.001)
        let stale = h.coordinator.apply(noiseOnly)
        XCTAssertEqual(stale.state.steps.first?.phase, .sent)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testT1704MissingBindingRefreshesBeforeFailingWithZeroSET() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve()
        let run = h.coordinator.apply(customScene(remote))
        XCTAssertEqual(run.state.phase, .preflight)
        XCTAssertNotNil(h.session.writeLeaseID)
        XCTAssertEqual(h.transport.writes.count, 0)
        try h.respondCurves([remote])
        XCTAssertEqual(run.state.phase, .failed)
        XCTAssertEqual(run.state.failure, .eqBindingStale)
        XCTAssertEqual(h.transport.writes.count, 0)
        XCTAssertNil(h.session.writeLeaseID)
    }

    @MainActor
    func testT1704BoundIDDisappearsOrChangesNeverSubstitutesEqualContent() async throws {
        for replacement in [curve(id: 8), curve(id: 7, gain: 1)] {
            let h = Harness()
            defer { h.cleanUp() }
            let remote = curve()
            let scene = customScene(remote)
            try h.bind(scene, curves: [remote], choose: remote.id)
            let run = h.coordinator.apply(scene)
            try h.respondCurves([replacement])
            XCTAssertEqual(run.state.failure, .eqBindingStale)
            XCTAssertEqual(run.state.phase, .failed)
            XCTAssertEqual(h.transport.writes.count, 0, "ANC/game must not run after EQ preflight failure")
        }
    }

    @MainActor
    func testDuplicateContentNeedsExplicitIDChoiceAndExecutionRechecksFullList() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let first = curve(id: 7)
        let second = curve(id: 8)
        var scene = customScene(first)
        scene.noise = .keep
        scene.gameMode = .keep
        h.coordinator.prepareBinding(for: scene)
        try h.respondCurves([first, second])
        XCTAssertEqual(h.coordinator.bindingPreparation, .candidates([first, second]))
        h.clock.advance(by: 0.2)
        let unbound = h.coordinator.apply(scene)
        try h.respondCurves([first, second])
        XCTAssertEqual(unbound.state.failure, .eqBindingStale)
        h.clock.advance(by: 0.2)
        try h.bind(scene, curves: [first, second], choose: 8)
        let run = h.coordinator.apply(scene)
        // A unsolicited list is not the full query response that this preflight requires.
        h.transport.reportCurves([first, second])
        XCTAssertEqual(run.state.phase, .preflight)
        XCTAssertEqual(h.transport.writes.count, 0)
        try h.respondCurves([first, second])
        h.clock.advance(by: 0.4)
        XCTAssertEqual(h.transport.writeOpcodes, [[0x18, 4]])
        XCTAssertEqual(h.transport.writes[0][9], 2, "Existing binding activates exactly once, no create/delete")
        XCTAssertEqual(h.transport.writes[0][12], 8)
        try h.respondCurves([first, second.selecting(true)])
        XCTAssertEqual(run.state.phase, .completed)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testT1707SecondStepTimeoutRetainsFirstAndNeverSendsThird() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let scene = SceneDefinition(name: "组合", noise: .ancLevel(.max), eq: .preset(.bass), gameMode: .enabled(true))
        let run = h.coordinator.apply(scene)
        try h.confirmPreset(.bass)
        h.clock.advance(by: 0.2)
        let deadline = try XCTUnwrap(h.session.state.operations[.noise]?.deadline)
        h.clock.advance(by: deadline - h.clock.now)
        XCTAssertEqual(run.state.phase, .partial)
        XCTAssertEqual(run.state.completedCount, 1)
        XCTAssertEqual(run.state.steps.map(\.phase), [.confirmed, .unconfirmed, .skipped])
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.writeOpcodes, [[6, 4], [4, 4]], "No SET retries or rollback")
    }

    @MainActor
    func testFirstSendFailureStopsEverythingAndLastFailureKeepsPartial() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let scene = SceneDefinition(name: "组合", noise: .ancLevel(.max), eq: .preset(.bass), gameMode: .enabled(true))
        h.transport.failNextSET = true
        let failed = h.coordinator.apply(scene)
        XCTAssertEqual(failed.state.phase, .failed)
        XCTAssertEqual(failed.state.steps.map(\.phase), [.failed, .skipped, .skipped])
        h.clock.advance(by: 0.2)
        let retried = h.coordinator.apply(scene)
        try h.confirmPreset(.bass)
        h.clock.advance(by: 0.2)
        h.transport.reportNoise(0x10)
        h.clock.advance(by: 0.2)
        // Complete the read with the wrong value, then let the original sent window expire.
        try h.confirmGame(false)
        let deadline = try XCTUnwrap(h.session.state.operations[.gameMode]?.deadline)
        h.clock.advance(by: deadline - h.clock.now)
        XCTAssertEqual(retried.state.phase, .partial)
        XCTAssertEqual(retried.state.completedCount, 2)
        XCTAssertEqual(retried.state.steps.last?.phase, .unconfirmed)
        XCTAssertEqual(retried.state.failure, .differentState)
    }

    @MainActor
    func testT1708ExternalReportImmediatelyDeviatesWithoutCorrectiveWriteAndReconnectAwaitsSync() async {
        let h = Harness()
        defer { h.cleanUp() }
        let scene = SceneDefinition(name: "交流", noise: .mode(.transparency))
        let run = h.coordinator.apply(scene)
        h.transport.reportNoise(0x0100)
        XCTAssertEqual(run.state.phase, .completed)
        XCTAssertEqual(h.coordinator.match(scene), .matching)
        let writes = h.transport.writes.count
        h.transport.reportNoise(0x0008)
        XCTAssertEqual(h.coordinator.match(scene), .deviated)
        XCTAssertEqual(run.state.phase, .completed, "Historical summary is preserved")
        XCTAssertEqual(h.transport.writes.count, writes)
        h.session.close()
        h.session.open()
        XCTAssertEqual(h.coordinator.match(scene), .awaitingSync)
        XCTAssertEqual(h.transport.writes.count, writes)
    }

    @MainActor
    func testT1712SameSourceSceneRevisionReusesAndEverythingElseIsBusy() async {
        let h = Harness()
        defer { h.cleanUp() }
        let scene = SceneDefinition(name: "专注", noise: .ancLevel(.max))
        let run = h.coordinator.apply(scene, source: "panel")
        XCTAssertTrue(h.coordinator.apply(scene, source: "panel") === run)
        XCTAssertEqual(h.coordinator.apply(scene, source: "hotkey").state.failure, .busy)
        var edited = scene
        edited.revision += 1
        XCTAssertEqual(h.coordinator.apply(edited).state.failure, .busy)
        XCTAssertEqual(h.coordinator.apply(SceneDefinition(name: "交流", noise: .mode(.transparency))).state.failure, .busy)
        XCTAssertEqual(h.service.submit(.gameMode(true)).receipt.result, .busy)
        XCTAssertEqual(h.transport.writes.count, 1)
        h.transport.reportNoise(0x10)
        XCTAssertEqual(run.state.phase, .completed)
        XCTAssertEqual(h.coordinator.status?.requestID, run.state.requestID)
    }

    @MainActor
    func testOrdinaryPendingWriteCannotBePreemptedByScene() async {
        let h = Harness()
        defer { h.cleanUp() }
        let ordinary = h.service.submit(.ancLevel(.max))
        let run = h.coordinator.apply(SceneDefinition(name: "交流", noise: .mode(.transparency)))
        XCTAssertEqual(run.state.failure, .busy)
        XCTAssertEqual(h.transport.writes.count, 1)
        h.transport.reportNoise(0x10)
        XCTAssertEqual(ordinary.receipt.result, .confirmed)
    }

    @MainActor
    func testUnsentCancelRemovesOnlyOwnedWriteKeepsReadAndNoDelayedSET() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.blockWithRead()
        let run = h.coordinator.apply(SceneDefinition(name: "组合", noise: .ancLevel(.max), gameMode: .enabled(true)))
        XCTAssertEqual(run.state.steps.first?.phase, .queued)
        var completions = 0
        run.observe { if $0.phase.isTerminal { completions += 1 } }
        run.cancel()
        run.cancel()
        XCTAssertEqual(run.state.phase, .cancelled)
        XCTAssertFalse(run.state.wasSent)
        XCTAssertEqual(run.state.steps.map(\.phase), [.skipped, .skipped])
        h.finishBlockingRead()
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.writes.count, 0)
        XCTAssertEqual(completions, 1)
        XCTAssertNil(h.session.writeLeaseID)
    }

    @MainActor
    func testSentCancelWaitsForActualConfirmationAndStopsLaterSteps() async {
        let h = Harness()
        defer { h.cleanUp() }
        let run = h.coordinator.apply(SceneDefinition(name: "组合", noise: .ancLevel(.max), gameMode: .enabled(true)))
        var completions = 0
        run.observe { if $0.phase.isTerminal { completions += 1 } }
        run.cancel()
        XCTAssertFalse(run.state.phase.isTerminal)
        XCTAssertEqual(h.service.submit(.gameMode(false)).receipt.result, .busy)
        h.transport.reportNoise(0x10)
        XCTAssertEqual(run.state.phase, .cancelled)
        XCTAssertEqual(run.state.failure, .cancelledAfterSend)
        XCTAssertEqual(run.state.steps.map(\.phase), [.confirmed, .skipped])
        h.clock.advance(by: 20)
        h.transport.reportNoise(0x10)
        XCTAssertEqual(completions, 1)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testSentCancelWithoutReportWaitsExactThreeSecondWindow() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let run = h.coordinator.apply(SceneDefinition(name: "组合", noise: .ancLevel(.max), gameMode: .enabled(true)))
        let deadline = try XCTUnwrap(h.session.state.operations[.noise]?.deadline)
        run.cancel()
        h.clock.advance(by: deadline - h.clock.now - 0.01)
        XCTAssertFalse(run.state.phase.isTerminal)
        h.clock.advance(by: deadline - h.clock.now)
        XCTAssertEqual(run.state.phase, .cancelled)
        XCTAssertEqual(run.state.steps.map(\.phase), [.unconfirmed, .skipped])
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testPreflightCancelIsZeroSETAndReadbackCannotRevive() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let run = h.coordinator.apply(customScene(curve()))
        run.cancel()
        let terminal = run.state
        try h.respondCurves([curve()])
        h.clock.advance(by: 20)
        XCTAssertEqual(run.state, terminal)
        XCTAssertEqual(run.state.phase, .cancelled)
        XCTAssertEqual(h.transport.writes.count, 0)
        XCTAssertNil(h.session.writeLeaseID)
    }

    @MainActor
    func testFifteenSecondDeadlineIncludesPreflightQueueAndSealsSentStep() async throws {
        for sentBeforeDeadline in [false, true] {
            let h = Harness()
            defer { h.cleanUp() }
            h.blockWithRead()
            let scene = SceneDefinition(name: "组合", noise: .ancLevel(.max), gameMode: .enabled(true))
            let run = h.coordinator.apply(scene)
            var completions = 0
            run.observe { if $0.phase.isTerminal { completions += 1 } }
            h.clock.advance(by: 14)
            if sentBeforeDeadline {
                h.finishBlockingRead()
                h.clock.advance(by: 0.2)
                XCTAssertTrue(run.state.wasSent)
            }
            h.clock.advance(by: run.state.deadline - h.clock.now - 0.01)
            XCTAssertFalse(run.state.phase.isTerminal)
            h.clock.advance(by: run.state.deadline - h.clock.now)
            XCTAssertEqual(run.state.phase, .failed)
            XCTAssertEqual(run.state.failure, .readbackTimeout)
            let terminal = run.state
            if sentBeforeDeadline {
                XCTAssertEqual(h.service.submit(.gameMode(true)).receipt.result, .busy)
                h.transport.reportNoise(0x10)
            } else { h.finishBlockingRead() }
            h.clock.advance(by: 20)
            XCTAssertEqual(run.state, terminal)
            XCTAssertEqual(completions, 1)
            XCTAssertEqual(h.transport.writes.count, sentBeforeDeadline ? 1 : 0)
            XCTAssertNil(h.session.writeLeaseID)
        }

        let h = Harness()
        defer { h.cleanUp() }
        h.blockWithRead()
        let run = h.coordinator.apply(customScene(curve()))
        h.clock.advance(by: run.state.deadline - h.clock.now)
        XCTAssertEqual(run.state.phase, .failed)
        XCTAssertEqual(run.state.failure, .readbackTimeout)
        h.finishBlockingRead()
        h.clock.advance(by: 0.2)
        try h.respondCurves([curve()])
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testOldSessionAndReopenCannotReviveAndExplicitRetryReplans() async throws {
        let h = Harness()
        let replacement = Harness()
        defer { h.cleanUp(); replacement.cleanUp() }
        let scene = SceneDefinition(name: "组合", noise: .ancLevel(.max), gameMode: .enabled(false))
        let old = h.coordinator.apply(scene)
        h.service.bind(session: replacement.session, targetDeviceID: "replacement-device")
        let oldTerminal = old.state
        XCTAssertEqual(old.state.phase, .failed)
        XCTAssertEqual(old.state.failure, .deviceNotReady)
        let next = h.coordinator.apply(scene)
        XCTAssertNotEqual(next.state.sessionID, old.state.sessionID)
        XCTAssertEqual(next.state.generation, old.state.generation)
        h.transport.reportNoise(0x10)
        XCTAssertEqual(old.state, oldTerminal)
        XCTAssertFalse(next.state.phase.isTerminal)
        replacement.transport.reportNoise(0x10)
        replacement.clock.advance(by: 0.4)
        replacement.transport.respond(to: try replacement.query([0x0d, 1]), payload: [0, 1, 6, 0])
        XCTAssertEqual(next.state.phase, .completed)
        h.clock.advance(by: replacement.clock.now - h.clock.now)
        let count = replacement.transport.writes.count
        let retry = h.coordinator.apply(scene)
        XCTAssertEqual(retry.state.steps.map(\.phase), [.unchanged, .unchanged])
        XCTAssertEqual(replacement.transport.writes.count, count)
        replacement.session.close()
        replacement.session.open()
        XCTAssertEqual(h.coordinator.match(scene), .awaitingSync)
        h.clock.advance(by: 20)
        replacement.clock.advance(by: 20)
        XCTAssertEqual(next.state.phase, .completed)
        XCTAssertEqual(replacement.transport.writes.count, count)
    }

    @MainActor
    func testRetryRefreshesCustomBindingAndSkipsOnlyFreshConfirmedDifferences() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve()
        let scene = customScene(remote)
        try h.bind(scene, curves: [remote], choose: 7)
        let first = h.coordinator.apply(scene)
        try h.respondCurves([remote])
        h.clock.advance(by: 0.4)
        try h.respondCurves([remote.selecting(true)])
        h.clock.advance(by: 0.2)
        let noiseDeadline = try XCTUnwrap(h.session.state.operations[.noise]?.deadline)
        h.clock.advance(by: noiseDeadline - h.clock.now)
        XCTAssertEqual(first.state.phase, .partial)
        let count = h.transport.writes.count
        let retry = h.coordinator.apply(scene)
        XCTAssertEqual(retry.state.phase, .preflight)
        XCTAssertEqual(h.transport.writes.count, count)
        try h.respondCurves([remote.selecting(true)])
        h.clock.advance(by: 0.2)
        XCTAssertEqual(retry.state.steps.first?.phase, .unchanged)
        XCTAssertEqual(h.transport.writes.count, count + 1, "Only noise is retried, EQ is not replayed")
        h.transport.reportNoise(0x10)
        h.clock.advance(by: 0.2)
        try h.confirmGame(false)
        XCTAssertEqual(retry.state.phase, .completed)
    }

    @MainActor
    func testLocalSaveAndListAreIndependentOfWindowAndBluetoothWrites() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let scene = SceneDefinition(name: "  专注  ", noise: .ancLevel(.max))
        let saved = try await h.coordinator.save(scene)
        XCTAssertEqual(saved.name, "专注")
        XCTAssertEqual(h.coordinator.scenes, [saved])
        XCTAssertEqual(h.transport.writes.count, 0)
        let run = h.coordinator.apply(saved)
        // Reload is a management action, with no cancellation link to its window.
        try await h.coordinator.reload()
        h.transport.reportNoise(0x10)
        XCTAssertEqual(run.state.phase, .completed)
        try await h.coordinator.delete(id: saved.id)
        XCTAssertEqual(h.coordinator.scenes, [])
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testUnselectedCandidateCannotConfirmReadyAndExplicitChoiceActivatesOnlyChosenID() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let first = curve(id: 7)
        let second = curve(id: 8)
        var scene = customScene(first)
        scene.noise = .keep
        scene.gameMode = .keep
        h.coordinator.prepareBinding(for: scene)
        try h.respondCurves([first, second])
        XCTAssertFalse(h.coordinator.confirmBinding(for: scene, curveID: 8))
        XCTAssertEqual(h.coordinator.bindingPreparation, .candidates([first, second]))
        XCTAssertEqual(h.transport.writes.count, 0)
        h.clock.advance(by: 0.2)
        XCTAssertTrue(h.coordinator.selectAndActivateBinding(for: scene, curveID: 8))
        XCTAssertFalse(h.coordinator.selectAndActivateBinding(for: scene, curveID: 8), "Repeated click cannot enqueue another activation")
        XCTAssertEqual(h.coordinator.apply(scene).state.failure, .busy)
        try h.respondCurves([first, second])
        XCTAssertEqual(h.coordinator.bindingPreparation, .activating)
        h.clock.advance(by: 0.4)
        XCTAssertEqual(h.transport.writes.count, 1)
        XCTAssertEqual(h.transport.writes[0][9], 2)
        XCTAssertEqual(h.transport.writes[0][12], 8)
        XCTAssertFalse(h.coordinator.bindingReceipt?.activationConfirmed ?? false)
        try h.respondCurves([first, second.selecting(true)])
        guard case .bound(let binding) = h.coordinator.bindingPreparation else { return XCTFail("Selected readback must bind") }
        XCTAssertEqual(binding.curve.id, 8)
        XCTAssertTrue(h.coordinator.bindingReceipt?.activationConfirmed == true)
        XCTAssertEqual(h.coordinator.bindingReceipt?.result, .confirmed)
        h.clock.advance(by: 0.2)
        let run = h.coordinator.apply(scene)
        try h.respondCurves([first, second.selecting(true)])
        XCTAssertEqual(run.state.phase, .completed)
        XCTAssertEqual(run.state.steps.first?.phase, .unchanged)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testExplicitCreationWaitsForAssignedIDActivationAndNeverCreatesTwice() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve(id: 9)
        let scene = customScene(remote)
        h.coordinator.prepareBinding(for: scene)
        try h.respondCurves([])
        XCTAssertEqual(h.coordinator.bindingPreparation, .needsCreation)
        XCTAssertEqual(h.transport.writes.count, 0)
        h.clock.advance(by: 0.2)
        XCTAssertTrue(h.coordinator.createAndActivateBinding(for: scene))
        XCTAssertFalse(h.coordinator.createAndActivateBinding(for: scene))
        try h.respondCurves([])
        h.clock.advance(by: 0.4)
        XCTAssertEqual(h.coordinator.bindingPreparation, .creating)
        XCTAssertEqual(h.transport.writes.count, 1)
        XCTAssertEqual(h.transport.writes[0][9], 1)
        try h.respondCurves([remote])
        XCTAssertEqual(h.coordinator.bindingReceipt?.createdCurve?.id, 9)
        XCTAssertFalse(h.coordinator.bindingReceipt?.activationConfirmed ?? false)
        XCTAssertEqual(h.coordinator.bindingPreparation, .creating, "Created but unselected is never ready")
        h.clock.advance(by: 0.4)
        XCTAssertEqual(h.transport.writes.count, 2)
        XCTAssertEqual(h.transport.writes[1][9], 2)
        XCTAssertEqual(h.transport.writes[1][12], 9)
        try h.respondCurves([remote.selecting(true)])
        guard case .bound(let binding) = h.coordinator.bindingPreparation else { return XCTFail("Activation must finish first") }
        XCTAssertEqual(binding.curve.id, 9)
        XCTAssertTrue(h.coordinator.bindingReceipt?.activationConfirmed == true)
        XCTAssertEqual(h.coordinator.bindingReceipt?.createdCurve?.id, 9)
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.writes.count, 2)
        XCTAssertEqual(h.transport.writes.filter { $0[9] == 1 }.count, 1)
    }

    @MainActor
    func testCreationWithUnconfirmedActivationPreservesCreatedCurveAndDoesNotBecomeReady() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve(id: 9)
        let scene = customScene(remote)
        h.coordinator.prepareBinding(for: scene)
        try h.respondCurves([])
        h.clock.advance(by: 0.2)
        XCTAssertTrue(h.coordinator.createAndActivateBinding(for: scene))
        try h.respondCurves([])
        h.clock.advance(by: 0.4)
        try h.respondCurves([remote])
        h.clock.advance(by: 0.4)
        try h.respondCurves([remote])
        let deadline = try XCTUnwrap(h.session.state.operations[.equalizer]?.deadline)
        h.clock.advance(by: deadline - h.clock.now)
        XCTAssertEqual(h.coordinator.bindingPreparation, .failed(.differentState))
        XCTAssertEqual(h.coordinator.bindingReceipt?.createdCurve?.id, 9)
        XCTAssertFalse(h.coordinator.bindingReceipt?.activationConfirmed ?? false)
        h.clock.advance(by: 0.2)
        let run = h.coordinator.apply(scene)
        try h.respondCurves([remote])
        XCTAssertEqual(run.state.failure, .eqBindingStale)
        XCTAssertEqual(h.transport.writes.count, 2, "Ordinary apply cannot create again")
    }

    @MainActor
    func testCreationRechecksAndReturnsNewCandidatesRatherThanDuplicateCreate() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve(id: 9)
        let scene = customScene(remote)
        h.coordinator.prepareBinding(for: scene)
        try h.respondCurves([])
        h.clock.advance(by: 0.2)
        XCTAssertTrue(h.coordinator.createAndActivateBinding(for: scene))
        try h.respondCurves([remote])
        XCTAssertEqual(h.coordinator.bindingPreparation, .candidates([remote]))
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testCancelBindingRefreshIgnoresLateReadbackWithZeroSET() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve(id: 9)
        let scene = customScene(remote)
        h.coordinator.prepareBinding(for: scene)
        XCTAssertEqual(h.coordinator.bindingPreparation, .refreshing)
        h.coordinator.cancel()
        XCTAssertEqual(h.coordinator.bindingPreparation, .failed(.cancelled))
        try h.respondCurves([remote.selecting(true)])
        h.clock.advance(by: 20)
        XCTAssertEqual(h.coordinator.bindingPreparation, .failed(.cancelled))
        XCTAssertTrue(h.transport.writes.isEmpty)
        XCTAssertNil(h.session.writeLeaseID)
    }

    @MainActor
    func testCancelQueuedBindingActivationRemovesSETAndReleasesLease() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve()
        let scene = customScene(remote)
        h.coordinator.prepareBinding(for: scene)
        try h.respondCurves([remote])
        h.clock.advance(by: 0.2)
        XCTAssertTrue(h.coordinator.selectAndActivateBinding(for: scene, curveID: remote.id))
        try h.respondCurves([remote])
        XCTAssertEqual(h.coordinator.bindingReceipt?.stage, .queued)
        h.coordinator.cancel()
        XCTAssertEqual(h.coordinator.bindingPreparation, .failed(.cancelled))
        XCTAssertEqual(h.coordinator.bindingReceipt?.result, .cancelled)
        XCTAssertFalse(h.coordinator.bindingReceipt?.wasSent ?? true)
        h.clock.advance(by: 20)
        XCTAssertTrue(h.transport.writes.isEmpty)
        XCTAssertNil(h.session.writeLeaseID)
    }

    @MainActor
    func testCancelSentBindingCreationRetainsCreatedCurveWithoutActivatingIt() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let remote = curve(id: 9)
        let scene = customScene(remote)
        h.coordinator.prepareBinding(for: scene)
        try h.respondCurves([])
        h.clock.advance(by: 0.2)
        XCTAssertTrue(h.coordinator.createAndActivateBinding(for: scene))
        try h.respondCurves([])
        h.clock.advance(by: 0.4)
        XCTAssertEqual(h.coordinator.bindingReceipt?.stage, .sent)
        h.coordinator.cancel()
        XCTAssertEqual(h.coordinator.bindingPreparation, .creating, "A sent step must finish its real confirmation window")
        XCTAssertEqual(h.service.submit(.gameMode(true)).receipt.result, .busy)
        try h.respondCurves([remote])
        XCTAssertEqual(h.coordinator.bindingPreparation, .failed(.cancelledAfterSend))
        XCTAssertEqual(h.coordinator.bindingReceipt?.createdCurve, remote)
        XCTAssertEqual(h.coordinator.bindingReceipt?.executionResult, .confirmed)
        XCTAssertFalse(h.coordinator.bindingReceipt?.activationConfirmed ?? true)
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.writes.count, 1)
        XCTAssertEqual(h.transport.writes[0][9], 1, "No automatic activation or duplicate create after cancellation")
        XCTAssertNil(h.session.writeLeaseID)
    }
}
