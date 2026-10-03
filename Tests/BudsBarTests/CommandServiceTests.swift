import XCTest
@testable import BudsCore
@testable import BudsBar

final class CommandServiceTests: XCTestCase {
    func testDiagnosticRetryPreservesOffAndTransparencyWithRememberedANCLevel() {
        for mode in [NoiseMode.off, .transparency] {
            XCTAssertEqual(BudsCommand.diagnosticRetry(for: .noise(mode, .max)),
                .noise(mode, rememberedLevel: .max), "A remembered level cannot turn this target into ANC")
            XCTAssertEqual(BudsCommand.diagnosticRetry(for: .noise(mode, nil)), .noise(mode))
        }
        XCTAssertEqual(BudsCommand.diagnosticRetry(for: .noise(.noiseCancellation, .max)), .ancLevel(.max))
        XCTAssertEqual(BudsCommand.diagnosticRetry(for: .noise(.noiseCancellation, nil)), .noise(.noiseCancellation))
        XCTAssertEqual(BudsCommand.diagnosticRetry(for: .gameMode(false)), .gameMode(false))
        let curve = CustomEqualizer.newCurve(name: "Requires fresh baseline")
        XCTAssertNil(BudsCommand.diagnosticRetry(for: .customEqualizer(curve)))
        XCTAssertNil(BudsCommand.diagnosticRetry(for: .customEQManagement(.update, curve, [])))
    }

    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        var sent: [[UInt8]] = []
        var failNextWrite = false
        var disconnectOnWrite = false
        func open() { isOpen = true; eventHandler?(.opened) }
        func close() { isOpen = false; eventHandler?(.closed) }
        func send(_ bytes: [UInt8]) -> Bool {
            sent.append(bytes)
            if bytes.count > 5, [UInt8(4), 0x18, 6, 3].contains(bytes[4]), bytes[5] == 4 {
                if disconnectOnWrite {
                    isOpen = false
                    eventHandler?(.failed(TransportError("private address and hex")))
                    return false
                }
                if failNextWrite { failNextWrite = false; return false }
            }
            return isOpen
        }
        func reportNoise(_ value: UInt8) {
            // Synthetic T500 notification: exercises association, not new protocol evidence.
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 4, 2, sequence: 90,
                payload: [3, 1, 1, value])))
        }
        func respond(to query: [UInt8], payload: [UInt8]) {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, query[4], query[5] | 0x80,
                sequence: query[6], payload: payload)))
        }
        var noiseWrites: Int { sent.filter { $0.count > 5 && Array($0[4...5]) == [4, 4] }.count }
        var customWrites: [[UInt8]] { sent.filter { $0.count > 5 && Array($0[4...5]) == [0x18, 4] } }
    }

    @MainActor
    private final class Harness {
        let clock = TestClock()
        let transport = Transport()
        let session: EarbudsSession
        let service: BudsCommandService
        init(profile: BudsProtocol.Profile = .t500Pro) {
            session = EarbudsSession(profile: profile, transport: transport,
                now: { [clock] in clock.now }, scheduler: clock.schedule)
            session.open()
            // Let Air5's unrelated initial queries exhaust their existing bounded retries.
            if profile == .encoAir5Pro { clock.advance(by: 12) }
            service = BudsCommandService(session: session, targetDeviceID: "private-device",
                now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
        }
        func blockWithRead() {
            _ = session.enqueueQuery(PendingCommand(packet: [0x42], sequence: 0,
                timeout: 5, retryLimit: 0, responseMatcher: { $0.opcode == 0x7781 })) { _ in }
        }
        func finishBlockingRead() {
            transport.eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 0x77, 0x81,
                sequence: 0, payload: [])))
        }
        func loadCurves(_ curves: [CustomEqualizer]) throws {
            XCTAssertTrue(service.refreshCustomEqualizer())
            let query = try XCTUnwrap(transport.sent.last)
            XCTAssertEqual(Array(query[4...5]), [0x22, 1])
            transport.respond(to: query, payload: Self.list(curves))
            clock.advance(by: 0.2)
        }
        static func list(_ curves: [CustomEqualizer]) -> [UInt8] {
            [0, UInt8(curves.count)] + curves.flatMap { [$0.prefix[0]] + Array($0.writePayload!.dropFirst()) }
        }
    }

    @MainActor
    func testAcceptedQueuedIsNotSuccessAndSentStartsThreeSecondWindow() async throws {
        let h = Harness()
        h.blockWithRead()
        let handle = h.service.submit(.noise(.transparency))
        XCTAssertTrue(handle.isAccepted)
        XCTAssertEqual(handle.receipt.stage, .queued)
        XCTAssertNotNil(handle.receipt.queuedCommandID)
        XCTAssertNil(handle.receipt.result)
        h.clock.advance(by: 2)
        XCTAssertEqual(handle.receipt.stage, .queued)
        h.finishBlockingRead()
        h.clock.advance(by: 0.2)
        XCTAssertEqual(handle.receipt.stage, .sent)
        XCTAssertEqual(h.transport.noiseWrites, 1)
        let operation = try XCTUnwrap(h.session.state.operations[.noise])
        let sentAt = try XCTUnwrap(operation.sentAt)
        let deadline = try XCTUnwrap(operation.deadline)
        XCTAssertEqual(sentAt, h.clock.now, "Confirmation starts at dispatch, not acceptance")
        XCTAssertEqual(deadline, sentAt + 3)
        h.clock.advance(by: 2.9)
        XCTAssertNil(handle.receipt.result)
        // Repeated decimal additions can stop one ULP short of the scheduled deadline.
        h.clock.advance(by: deadline - h.clock.now)
        XCTAssertEqual(h.clock.now, deadline)
        XCTAssertEqual(h.session.state.operations[.noise]?.phase, .timedOut)
        XCTAssertEqual(handle.receipt.result, .unconfirmed)
        XCTAssertEqual(handle.receipt.errorCode, .readbackTimeout)
        XCTAssertEqual(h.transport.noiseWrites, 1, "SET never retries")
    }

    @MainActor
    func testGlobalReceiptObserversShareActualStagesAndSendTimeAndDetach() async throws {
        let h = Harness()
        h.blockWithRead()
        var seen: [(String, TimeInterval, CommandReceipt)] = []
        let token = h.service.observeRequests { seen.append(($0, $1, $2)) }
        let request = h.service.submit(.noise(.transparency), source: "intent")
        XCTAssertEqual(seen.first?.2.stage, .accepted)
        XCTAssertEqual(seen.last?.2.stage, .queued)
        XCTAssertTrue(seen.allSatisfy { $0.0 == "intent" && $0.1 == request.acceptedAt })
        XCTAssertNil(seen.last?.2.sentAt, "Acceptance and queue time are not send evidence")
        h.clock.advance(by: 2)
        h.finishBlockingRead()
        h.clock.advance(by: 0.2)
        let actualSend = try XCTUnwrap(h.session.state.operations[.noise]?.sentAt)
        XCTAssertEqual(seen.last?.2.sentAt, actualSend)
        XCTAssertGreaterThan(actualSend, request.acceptedAt)
        h.transport.reportNoise(2)
        let terminal = request.receipt
        XCTAssertEqual(terminal.stage, .terminal)
        XCTAssertEqual(terminal.result, .confirmed)
        XCTAssertEqual(seen.last?.2, terminal, "Diagnostics and caller consume exactly the same receipt")
        XCTAssertEqual(seen.filter { $0.2.stage == .terminal }.count, 1)
        let count = seen.count
        h.service.removeRequestObserver(token)
        _ = h.service.submit(.noise(.off), source: "panel")
        XCTAssertEqual(seen.count, count)
    }

    @MainActor
    func testUnsentCancellationLeavesQueriesAndCannotSendLater() async {
        let h = Harness()
        h.blockWithRead()
        var backgroundResult: QueryCommandResult?
        _ = h.session.enqueueQuery(PendingCommand(packet: [0x43], sequence: 0,
            retryLimit: 0, responseMatcher: { $0.opcode == 0x7881 })) { backgroundResult = $0 }
        let handle = h.service.submit(.noise(.transparency))
        handle.cancel()
        XCTAssertEqual(handle.receipt.result, .cancelled)
        XCTAssertFalse(handle.receipt.wasSent)
        h.finishBlockingRead()
        h.clock.advance(by: 0.2)
        XCTAssertEqual(h.transport.sent.last, [0x43])
        h.transport.eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 0x78, 0x81, sequence: 0, payload: [])))
        if case .success? = backgroundResult {} else { XCTFail("Background read must survive") }
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.noiseWrites, 0)
        XCTAssertEqual(h.service.activeRequestCount, 0)
        XCTAssertNil(h.session.writeLeaseID)
    }

    @MainActor
    func testSentCancellationWaitsForRealConfirmationAndFinishesOnce() async {
        let h = Harness()
        let handle = h.service.submit(.noise(.transparency))
        var terminal: [CommandReceipt] = []
        handle.observe { if $0.stage == .terminal { terminal.append($0) } }
        handle.cancel()
        handle.cancel()
        XCTAssertEqual(handle.receipt.stage, .sent)
        XCTAssertEqual(h.service.submit(.noise(.off)).receipt.result, .busy)
        h.transport.reportNoise(2)
        XCTAssertEqual(handle.receipt.result, .cancelled)
        XCTAssertEqual(handle.receipt.executionResult, .confirmed)
        XCTAssertEqual(handle.receipt.errorCode, .cancelledAfterSend)
        h.transport.reportNoise(2)
        h.clock.advance(by: 20)
        XCTAssertEqual(terminal.count, 1)
        XCTAssertEqual(h.transport.noiseWrites, 1)
        XCTAssertEqual(h.session.state.mode, .transparency)
        XCTAssertEqual(h.service.activeRequestCount, 0)
    }

    @MainActor
    func testSentCancellationWithoutReportUsesNaturalWindow() async {
        let h = Harness()
        let handle = h.service.submit(.noise(.off))
        handle.cancel()
        h.clock.advance(by: 2.9)
        XCTAssertNil(handle.receipt.result)
        h.clock.advance(by: 0.1)
        XCTAssertEqual(handle.receipt.result, .cancelled)
        XCTAssertEqual(handle.receipt.executionResult, .unconfirmed)
        h.transport.reportNoise(3)
        XCTAssertEqual(handle.receipt.executionResult, .unconfirmed)
    }

    @MainActor
    func testOverallDeadlineBeforeSendAndAfterSendClosesOnlyRequest() async {
        for sent in [false, true] {
            let h = Harness()
            if !sent { h.blockWithRead() }
            let handle = h.service.submit(.noise(.transparency), overallTimeout: 0.5)
            var completions = 0
            handle.observe { if $0.stage == .terminal { completions += 1 } }
            h.clock.advance(by: 0.5)
            XCTAssertEqual(handle.receipt.result, .unconfirmed)
            XCTAssertEqual(handle.receipt.wasSent, sent)
            if sent {
                XCTAssertEqual(h.service.submit(.noise(.off)).receipt.result, .busy,
                               "Deadline cannot free a still pending feature slot")
                h.transport.reportNoise(2)
                XCTAssertEqual(h.session.state.mode, .transparency)
            } else { h.finishBlockingRead() }
            h.clock.advance(by: 20)
            XCTAssertEqual(completions, 1)
            XCTAssertEqual(h.transport.noiseWrites, sent ? 1 : 0)
            XCTAssertEqual(h.transport.isOpen, true)
        }
    }

    @MainActor
    func testOldSessionWithSameNumericIDsCannotCompleteReplacement() async throws {
        let old = Harness()
        let first = old.service.submit(.noise(.transparency))
        let replacement = Harness()
        old.service.bind(session: replacement.session, targetDeviceID: "private-device")
        let second = old.service.submit(.noise(.transparency))
        XCTAssertNotEqual(first.receipt.sessionID, second.receipt.sessionID)
        XCTAssertEqual(first.receipt.generation, second.receipt.generation)
        XCTAssertEqual(first.receipt.operationID, second.receipt.operationID)
        XCTAssertEqual(first.receipt.result, .disconnected)
        XCTAssertEqual(old.session.observerCount, 0)
        old.transport.reportNoise(2)
        old.clock.advance(by: 3)
        XCTAssertNil(second.receipt.result)
        replacement.transport.reportNoise(2)
        XCTAssertEqual(second.receipt.result, .confirmed)
        old.service.bind(session: nil, targetDeviceID: nil)
        XCTAssertEqual(replacement.session.observerCount, 1, "Only replacement's own service remains")
    }

    @MainActor
    func testIndependentObservationKeepsBudsCallbackAndDetaches() async {
        let h = Harness()
        var presentationCalls = 0
        h.session.onStateChange = { presentationCalls += 1 }
        var observations: [SessionObservation?] = []
        let token = h.service.observe { observations.append($0) }
        h.transport.reportNoise(2)
        XCTAssertEqual(presentationCalls, 1)
        let observation = h.service.observation
        XCTAssertEqual(observation?.features[.noise]?.value, .noise(.transparency, nil))
        XCTAssertEqual(observation?.features[.noise]?.sessionID, h.session.sessionID)
        XCTAssertEqual(observation?.features[.noise]?.observedAt, h.clock.now)
        h.service.removeObserver(token)
        let count = observations.count
        h.transport.reportNoise(3)
        XCTAssertEqual(observations.count, count)
        h.service.bind(session: nil, targetDeviceID: nil)
        XCTAssertEqual(h.session.observerCount, 0)
        XCTAssertNotNil(h.session.onStateChange)
    }

    @MainActor
    func testSceneLeaseRejectsAllOrdinaryWritesAllowsReadAndDisconnect() async throws {
        let h = Harness(profile: .encoAir5Pro)
        try h.loadCurves([CustomEqualizer(name: "existing", frequencies: CustomEqualizer.bandFrequencies,
            gains: Array(repeating: 0, count: 10), prefix: [0, 250, 6, 4])])
        guard case .ready(let curves) = h.session.state.customEqualizerFeature else {
            return XCTFail("Expected a loaded curve")
        }
        let curve = try XCTUnwrap(curves.first)
        let lease = try XCTUnwrap(h.service.acquireWriteLease())
        let count = h.transport.sent.count
        XCTAssertFalse(h.session.set(mode: .off))
        XCTAssertFalse(h.session.set(ancLevel: .max))
        XCTAssertFalse(h.session.set(equalizer: EQPreset(rawValue: 0)!))
        XCTAssertFalse(h.session.set(gameMode: true))
        XCTAssertFalse(h.session.set(customEqualizer: curve, gains: curve.gains))
        XCTAssertFalse(h.session.manageCustomEqualizer(.delete, baseline: curve, target: curve))
        XCTAssertEqual(h.service.submit(.noise(.off)).receipt.result, .busy)
        XCTAssertEqual(h.transport.sent.count, count)
        XCTAssertTrue(h.service.refreshCustomEqualizer())
        h.transport.respond(to: h.transport.sent.last!, payload: Harness.list([curve]))
        h.clock.advance(by: 0.2)
        let step = h.service.submit(.ancLevel(.max), lease: lease)
        XCTAssertTrue(step.isAccepted)
        h.service.releaseWriteLease(lease)
        XCTAssertEqual(h.session.writeLeaseID, lease.id, "Cannot release while a step is active")
        h.session.close()
        XCTAssertEqual(step.receipt.result, .disconnected)
        XCTAssertNil(h.session.writeLeaseID)
        XCTAssertFalse(h.transport.isOpen)
    }

    @MainActor
    func testExistingOrdinaryPendingWritePreventsSceneLease() async {
        let h = Harness()
        XCTAssertTrue(h.session.set(mode: .transparency))
        XCTAssertNil(h.service.acquireWriteLease())
        h.transport.reportNoise(2)
        XCTAssertNotNil(h.service.acquireWriteLease())
    }

    @MainActor
    func testSynchronousSendFailureAndDisconnectDoNotDoubleCompleteOrLeakLease() async {
        for disconnect in [false, true] {
            let h = Harness()
            h.transport.failNextWrite = !disconnect
            h.transport.disconnectOnWrite = disconnect
            let handle = h.service.submit(.noise(.transparency))
            var completions = 0
            handle.observe { if $0.stage == .terminal { completions += 1 } }
            XCTAssertEqual(handle.receipt.result, disconnect ? .disconnected : .failed)
            XCTAssertFalse(handle.receipt.message?.contains("private") == true)
            h.transport.reportNoise(2)
            h.clock.advance(by: 20)
            XCTAssertEqual(completions, 1)
            XCTAssertEqual(h.service.activeRequestCount, 0)
            XCTAssertNil(h.session.writeLeaseID)
        }
    }

    @MainActor
    func testSentGameCancellationPreservesVerificationRead() async throws {
        let h = Harness(profile: .encoAir5Pro)
        let handle = h.service.submit(.gameMode(true))
        handle.cancel()
        XCTAssertNil(handle.receipt.result)
        h.clock.advance(by: 0.2)
        let query = try XCTUnwrap(h.transport.sent.last)
        XCTAssertEqual(Array(query[4...5]), [0x0d, 1])
        h.transport.respond(to: query, payload: [0, 1, 6, 1])
        XCTAssertEqual(handle.receipt.result, .cancelled)
        XCTAssertEqual(handle.receipt.executionResult, .confirmed)
        XCTAssertEqual(h.session.state.gameModeFeature, .ready(true))
    }

    @MainActor
    func testCreateOnlyConfirmsNewIDAndContentWithoutClaimingActivation() async throws {
        let h = Harness(profile: .encoAir5Pro)
        try h.loadCurves([])
        let target = CustomEqualizer.newCurve(name: "created")
        let handle = h.service.submit(.manageCustomEqualizer(.create, baseline: nil, target: target))
        h.clock.advance(by: 0.2)
        let created = CustomEqualizer(name: target.name, frequencies: target.frequencies,
            gains: target.gains, prefix: [0, 250, 6, 7])
        h.transport.respond(to: h.transport.sent.last!, payload: Harness.list([created]))
        XCTAssertEqual(handle.receipt.result, .confirmed)
        XCTAssertEqual(handle.receipt.createdCurve?.id, 7)
        XCTAssertFalse(handle.receipt.activationConfirmed)
        XCTAssertEqual(h.transport.customWrites.count, 1)
    }

    @MainActor
    func testCreateAndActivateUsesAssignedIDOnceAndRequiresSelectedReadback() async throws {
        for selectedAtCreation in [false, true] {
            let h = Harness(profile: .encoAir5Pro)
            try h.loadCurves([])
            let target = CustomEqualizer.newCurve(name: "created")
            let handle = h.service.submit(.createAndActivate(target))
            h.clock.advance(by: 0.2)
            let created = CustomEqualizer(name: target.name, frequencies: target.frequencies,
                gains: target.gains, prefix: [selectedAtCreation ? 1 : 0, 250, 6, 7])
            h.transport.respond(to: h.transport.sent.last!, payload: Harness.list([created]))
            if !selectedAtCreation {
                XCTAssertNil(handle.receipt.result)
                XCTAssertFalse(handle.receipt.activationConfirmed)
                h.clock.advance(by: 0.4)
                let activation = try XCTUnwrap(h.transport.customWrites.last)
                XCTAssertEqual(activation[9], 2)
                XCTAssertEqual(activation[12], 7, "Enable the new ID, never create twice")
                h.transport.respond(to: h.transport.sent.last!, payload: Harness.list([created.selecting(true)]))
            }
            XCTAssertEqual(handle.receipt.result, .confirmed)
            XCTAssertTrue(handle.receipt.activationConfirmed)
            XCTAssertEqual(h.transport.customWrites.count, selectedAtCreation ? 1 : 2)
            h.clock.advance(by: 20)
            XCTAssertEqual(h.transport.customWrites.count, selectedAtCreation ? 1 : 2)
        }
    }

    @MainActor
    func testCreationSuccessActivationFailurePreservesCreatedCurve() async throws {
        let h = Harness(profile: .encoAir5Pro)
        try h.loadCurves([])
        let target = CustomEqualizer.newCurve(name: "created")
        let handle = h.service.submit(.createAndActivate(target))
        h.clock.advance(by: 0.2)
        let created = CustomEqualizer(name: target.name, frequencies: target.frequencies,
            gains: target.gains, prefix: [0, 250, 6, 7])
        h.transport.respond(to: h.transport.sent.last!, payload: Harness.list([created]))
        h.clock.advance(by: 0.4)
        h.transport.respond(to: h.transport.sent.last!, payload: Harness.list([created]))
        h.clock.advance(by: 3)
        XCTAssertEqual(handle.receipt.result, .unconfirmed)
        XCTAssertEqual(handle.receipt.createdCurve, created)
        XCTAssertFalse(handle.receipt.activationConfirmed)
        XCTAssertEqual(h.transport.customWrites.count, 2)
    }

    @MainActor
    func testCancelDuringCreationDoesNotSendActivation() async throws {
        let h = Harness(profile: .encoAir5Pro)
        try h.loadCurves([])
        let target = CustomEqualizer.newCurve(name: "created")
        let handle = h.service.submit(.createAndActivate(target))
        handle.cancel()
        h.clock.advance(by: 0.2)
        let created = CustomEqualizer(name: target.name, frequencies: target.frequencies,
            gains: target.gains, prefix: [0, 250, 6, 7])
        h.transport.respond(to: h.transport.sent.last!, payload: Harness.list([created]))
        XCTAssertEqual(handle.receipt.result, .cancelled)
        XCTAssertEqual(handle.receipt.createdCurve, created)
        h.clock.advance(by: 20)
        XCTAssertEqual(h.transport.customWrites.count, 1)
    }
}
