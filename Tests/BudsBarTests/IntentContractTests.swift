import AppIntents
import XCTest
@testable import BudsCore
@testable import BudsBar

/// Real session/queue events; this fixture does not mock the executor or receipts.
final class IntentFakeTransport: ControlTransport {
    var eventHandler: ((ControlTransportEvent) -> Void)?
    var isOpen = false
    var opens = 0
    var packets: [[UInt8]] = []
    var failNextWrite = false
    func open() { opens += 1; isOpen = true; eventHandler?(.opened) }
    func close() { isOpen = false; eventHandler?(.closed) }
    func send(_ bytes: [UInt8]) -> Bool {
        packets.append(bytes)
        if bytes.count > 5, bytes[5] == 4, failNextWrite {
            failNextWrite = false; return false
        }
        return isOpen
    }
    var writes: [[UInt8]] { packets.filter { $0.count > 5 && $0[5] == 4 } }
    func reportNoise(deep: Bool = true) {
        eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 4, 2, sequence: 90,
            payload: deep ? [3, 1, 1, 0x10, 0] : [3, 1, 1, 0, 1])))
    }
    func reply(_ opcode: [UInt8], payload: [UInt8], file: StaticString = #filePath, line: UInt = #line) throws {
        let query = try XCTUnwrap(packets.last, file: file, line: line)
        guard query.count > 6, Array(query[4...5]) == opcode else {
            XCTFail("Expected actual query \(opcode), after queue pacing", file: file, line: line)
            throw CocoaError(.coderInvalidValue)
        }
        eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, query[4], query[5] | 0x80,
            sequence: query[6], payload: payload)))
    }
}

@MainActor
final class IntentTestProviders {
    var permission: IntentBluetoothPermission = .allowed
    var userDisconnected = false
    var battery = EarbudsStatusBattery()
    var firmware: EarbudsStatusField<String> = .unknown
    var refreshCalls = 0
    var refreshOutcome: EarbudsStatusRefreshOutcome = .unavailable
}

/// Register before launching the task; a failed wait throws before awaiting its result.
@MainActor
final class IntentSceneStateWait {
    let expectation: XCTestExpectation
    private var state: SceneExecutionState?
    private let coordinator: SceneCoordinator
    private var token: UUID?

    init(coordinator: SceneCoordinator, scene: SceneDefinition, description: String,
         matching: @escaping @MainActor (SceneExecutionState) -> Bool) {
        self.coordinator = coordinator
        expectation = XCTestExpectation(description: description)
        token = coordinator.observeRuns { [weak self] state in
            guard let self, self.state == nil,
                  state.sceneID == scene.id, state.sceneRevision == scene.revision,
                  state.source.hasPrefix("intent:"), matching(state) else { return }
            self.state = state
            self.expectation.fulfill()
        }
    }

    func wait(in test: XCTestCase, file: StaticString = #filePath,
              line: UInt = #line) async throws -> SceneExecutionState {
        await test.fulfillment(of: [expectation], timeout: 2)
        return try XCTUnwrap(state, "Expected actual scene boundary: \(expectation.expectationDescription)",
                             file: file, line: line)
    }

    func detach() {
        if let token { coordinator.removeRunObserver(token) }
        token = nil
    }
}

@MainActor
final class IntentTestHarness {
    let fixture: LibraryTestFixture
    let clock = TestClock()
    let transport = IntentFakeTransport()
    let providers = IntentTestProviders()
    let session: EarbudsSession
    let service: BudsCommandService
    let coordinator: SceneCoordinator
    let executor: EarbudsIntentExecutor
    let store: SceneStore

    init() throws {
        fixture = try LibraryTestFixture()
        store = SceneStore(libraryStore: fixture.store())
        session = EarbudsSession(profile: .encoAir5Pro, transport: transport,
            now: { [clock] in clock.now }, scheduler: clock.schedule)
        session.open()
        clock.advance(by: 12) // Exhaust unrelated existing startup queries.
        service = BudsCommandService(session: session, targetDeviceID: "fixture-device",
            now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
            })
        coordinator = SceneCoordinator(service: service, store: store, profile: { .encoAir5Pro },
            now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
            })
        executor = EarbudsIntentExecutor(service: service, scenes: coordinator,
            permission: { [providers] in providers.permission },
            userDisconnected: { [providers] in providers.userDisconnected },
            status: { [service, providers] in
                EarbudsStatusSnapshot.project(observation: service.observation,
                    dateForObservation: { Date(timeIntervalSince1970: 1_000 + $0) },
                    systemBattery: providers.battery, firmware: providers.firmware)
            }, refreshStatus: { [providers] in
                providers.refreshCalls += 1
                return providers.refreshOutcome
            }, library: store.libraryStore)
    }
    func cleanUp() { coordinator.shutdown(); service.bind(session: nil, targetDeviceID: nil) }
    func settle() async { for _ in 0..<30 { await Task.yield() } }
    func observeIntentSent(_ feature: ControlFeature, fulfilling expectation: XCTestExpectation) -> UUID {
        var fulfilled = false
        return service.observeRequests { source, _, receipt in
            guard !fulfilled, source == "intent", receipt.feature == feature,
                  receipt.stage == .sent, receipt.sentAt != nil else { return }
            fulfilled = true
            expectation.fulfill()
        }
    }
    func observeSceneSent(_ scene: SceneDefinition, fulfilling expectation: XCTestExpectation) -> UUID {
        var fulfilled = false
        return coordinator.observeRuns { state in
            guard !fulfilled, state.sceneID == scene.id, state.sceneRevision == scene.revision,
                  state.source.hasPrefix("intent:"),
                  state.steps.contains(where: { $0.phase == .sent && $0.wasSent }) else { return }
            fulfilled = true
            expectation.fulfill()
        }
    }
    func observeSceneState(_ scene: SceneDefinition, description: String,
                           matching: @escaping @MainActor (SceneExecutionState) -> Bool) -> IntentSceneStateWait {
        IntentSceneStateWait(coordinator: coordinator, scene: scene,
                             description: description, matching: matching)
    }
    func save(_ scene: SceneDefinition) async throws -> SceneDefinition { try await coordinator.save(scene) }
    func blockWithRead() {
        _ = session.enqueueQuery(PendingCommand(packet: [0x42], sequence: 0, timeout: 30, retryLimit: 0,
            responseMatcher: { $0.opcode == 0x7781 })) { _ in }
    }
    func drain() async { await settle(); clock.advance(by: 30); await settle() }
}

final class IntentContractTests: XCTestCase {
    @MainActor
    func testAllFourActualPerformMethodsUseConfiguredOwnersAndActualReceipts() async throws {
        let h = try IntentTestHarness()
        EarbudsIntentRuntime.shared.configure(executor: h.executor, updateParameters: {})
        defer { EarbudsIntentRuntime.shared.clear(); h.cleanUp() }
        let noiseSent = expectation(description: "Actual noise intent SET sent")
        let noiseToken = h.observeIntentSent(.noise, fulfilling: noiseSent)
        defer { h.service.removeRequestObserver(noiseToken) }
        let noise = Task { try await SetEarbudNoiseIntent(mode: .noiseCancellation, level: .max).perform() }
        defer { noise.cancel() }
        await fulfillment(of: [noiseSent], timeout: 2)
        _ = try XCTUnwrap(h.session.observation.state.operations[.noise]?.sentAt)
        h.transport.reportNoise()
        let noiseResult = try await noise.value
        XCTAssertEqual(noiseResult.value, "降噪 · 深度已确认")
        h.clock.advance(by: 30) // Clear queue pacing, not an async-I/O wait.

        let gameSent = expectation(description: "Actual game intent SET sent")
        let gameToken = h.observeIntentSent(.gameMode, fulfilling: gameSent)
        defer { h.service.removeRequestObserver(gameToken) }
        let game = Task { try await SetEarbudGameModeIntent(enabled: true).perform() }
        defer { game.cancel() }
        await fulfillment(of: [gameSent], timeout: 2)
        _ = try XCTUnwrap(h.session.observation.state.operations[.gameMode]?.sentAt)
        h.clock.advance(by: 0.2)
        try h.transport.reply([0x0d, 1], payload: [0, 1, 6, 1])
        let gameResult = try await game.value
        XCTAssertEqual(gameResult.value, "游戏模式开启已确认")
        h.clock.advance(by: 30) // Keep the next scene SET outside the previous query's pacing.

        let scene = try await h.save(SceneDefinition(name: "交流", noise: .mode(.transparency)))
        let sceneSent = expectation(description: "Stored scene UUID/revision reached sent")
        let sceneToken = h.observeSceneSent(scene, fulfilling: sceneSent)
        defer { h.coordinator.removeRunObserver(sceneToken) }
        let apply = Task { try await ApplyEarbudSceneIntent(scene: SceneEntity(scene)).perform() }
        defer { apply.cancel() }
        await fulfillment(of: [sceneSent], timeout: 2)
        _ = try XCTUnwrap(h.coordinator.status?.steps.first { $0.phase == .sent && $0.wasSent })
        h.transport.reportNoise(deep: false)
        let sceneResult = try await apply.value
        let sceneValue = try XCTUnwrap(sceneResult.value)
        XCTAssertTrue(sceneValue.contains("已完成"))
        let statusResult = try await GetEarbudStatusIntent(refresh: false).perform()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let statusJSON = try XCTUnwrap(statusResult.value)
        let status = try decoder.decode(EarbudsStatusSnapshot.self, from: Data(statusJSON.utf8))
        XCTAssertEqual(status.noise.value, "通透")
        XCTAssertEqual(status.gameMode.source, .readback)
        XCTAssertEqual(h.transport.writes.count, 3)
        XCTAssertEqual(h.transport.opens, 1)
        XCTAssertEqual(h.service.activeRequestCount, 0)
    }

    @MainActor
    func testUnconfiguredRuntimeFailsImmediatelyAndAllFourActualIntentsUseIt() async throws {
        let runtime = EarbudsIntentRuntime(updateParameters: {})
        XCTAssertThrowsError(try runtime.requireExecutor()) { error in
            XCTAssertEqual((error as? EarbudsIntentError)?.code, "APP_NOT_READY")
        }
        // Production singleton is unconfigured in this test process. No system
        // parameter update, real app launch or device discovery is invoked.
        EarbudsIntentRuntime.shared.clear()
        let scene = SceneEntity(id: UUID(), name: "不会按名称猜测")
        do { _ = try await ApplyEarbudSceneIntent(scene: scene).perform(); XCTFail("Unexpected success") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "APP_NOT_READY") }
        do { _ = try await SetEarbudNoiseIntent(mode: .noiseCancellation, level: .max).perform(); XCTFail("Unexpected success") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "APP_NOT_READY") }
        do { _ = try await SetEarbudGameModeIntent(enabled: true).perform(); XCTFail("Unexpected success") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "APP_NOT_READY") }
        do { _ = try await GetEarbudStatusIntent(refresh: false).perform(); XCTFail("Unexpected success") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "APP_NOT_READY") }
    }

    @MainActor
    func testExplicitNoiseStrengthIsOneActualSETAndInvalidParametersSendNothing() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        do { _ = try await h.executor.setNoise(mode: .transparency, level: .max); XCTFail("Invalid combination accepted") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "INVALID_PARAMETER") }
        XCTAssertTrue(h.transport.writes.isEmpty)
        let task = Task { try await h.executor.setNoise(mode: .noiseCancellation, level: .max) }
        await h.settle()
        XCTAssertEqual(h.service.activeRequestCount, 1)
        XCTAssertEqual(h.transport.writes.count, 1, "No preliminary generic ANC write")
        h.transport.reportNoise()
        await h.drain()
        let receipt = try await task.value
        XCTAssertEqual(receipt.result, .confirmed)
        XCTAssertTrue(receipt.wasSent)
        XCTAssertEqual(h.service.activeRequestCount, 0)
        XCTAssertEqual(h.transport.opens, 1)
    }

    @MainActor
    func testGameModeAwaitsFullReadbackInsteadOfAcceptedBool() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        var finished = false
        let task = Task { defer { finished = true }; return try await h.executor.setGameMode(enabled: true) }
        await h.settle()
        XCTAssertFalse(finished)
        h.clock.advance(by: 0.2)
        try h.transport.reply([0x0d, 1], payload: [0, 1, 6, 1])
        await h.drain()
        let receipt = try await task.value
        XCTAssertEqual(receipt.result, .confirmed)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testT1803PartialIsErrorWithRealCompletedAndUnconfirmedSteps() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let scene = try await h.save(SceneDefinition(name: "部分", noise: .ancLevel(.max),
            eq: .preset(.bass), gameMode: .enabled(true)))
        let eqSent = h.observeSceneState(scene, description: "Partial scene EQ SET sent") {
            $0.steps.contains { $0.action == .equalizer(.bass) && $0.phase == .sent && $0.wasSent }
        }
        let noiseQueued = h.observeSceneState(scene, description: "Partial scene noise step queued after EQ") {
            $0.steps.contains { $0.action == .ancLevel(.max) && $0.phase == .queued }
        }
        let noiseSent = h.observeSceneState(scene, description: "Partial scene noise SET sent") {
            $0.steps.contains { $0.action == .ancLevel(.max) && $0.phase == .sent && $0.wasSent }
        }
        defer { eqSent.detach(); noiseQueued.detach(); noiseSent.detach() }
        let task = Task { try await h.executor.applyScene(id: scene.id) }
        defer { task.cancel() }
        _ = try await eqSent.wait(in: self)
        h.clock.advance(by: 0.2)
        try h.transport.reply([0x0f, 1], payload: [0, EQPreset.bass.rawValue])
        _ = try await noiseQueued.wait(in: self)
        h.clock.advance(by: 0.2) // Release queue pacing after the actual EQ query/readback.
        _ = try await noiseSent.wait(in: self)
        let deadline = try XCTUnwrap(h.session.state.operations[.noise]?.deadline)
        h.clock.advance(by: deadline - h.clock.now) // No report: expire its actual natural window.
        do { _ = try await task.value; XCTFail("Partial scene cannot succeed") }
        catch {
            let failure = try XCTUnwrap(error as? EarbudsIntentError)
            XCTAssertEqual(failure.code, "READBACK_TIMEOUT")
            XCTAssertEqual(failure.sceneState?.phase, .partial)
            XCTAssertEqual(failure.sceneState?.steps.map(\.phase), [.confirmed, .unconfirmed, .skipped])
            XCTAssertTrue(failure.message.contains("EQ：已确认"))
            XCTAssertTrue(failure.message.contains("未确认"))
        }
        XCTAssertEqual(h.transport.writes.count, 2)
        XCTAssertFalse(h.transport.writes.contains { $0[4] == 3 }, "Third step must not send")
    }

    @MainActor
    func testT1804IndependentIntentInvocationsAreBusyWithoutSharingCancellation() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let scene = try await h.save(SceneDefinition(name: "专注", noise: .ancLevel(.max)))
        let sent = h.observeSceneState(scene, description: "First independent scene owns a sent request") {
            $0.steps.contains { $0.phase == .sent && $0.wasSent }
        }
        defer { sent.detach() }
        let first = Task { try await h.executor.applyScene(id: scene.id) }
        defer { first.cancel() }
        _ = try await sent.wait(in: self)
        let activeID = try XCTUnwrap(h.coordinator.status?.requestID)
        do { _ = try await h.executor.applyScene(id: scene.id); XCTFail("Independent invocation reused active run") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "BUSY") }
        do { _ = try await h.executor.setGameMode(enabled: true); XCTFail("Competing ordinary command accepted") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.receipt?.result, .busy) }
        XCTAssertEqual(h.coordinator.status?.requestID, activeID)
        XCTAssertFalse(h.coordinator.status?.cancelRequested ?? true)
        h.transport.reportNoise()
        let completed = try await first.value
        XCTAssertEqual(completed.phase, .completed)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testT1805CancelBeforeSendLeavesReadAndCannotWriteAfterReconnect() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        h.blockWithRead()
        let task = Task { try await h.executor.setNoise(mode: .noiseCancellation, level: .max) }
        await h.settle()
        XCTAssertEqual(h.service.activeRequestCount, 1)
        XCTAssertTrue(h.transport.writes.isEmpty)
        task.cancel(); await h.settle()
        XCTAssertEqual(h.session.connectionState, .ready, "Cancellation does not disconnect the control channel")
        XCTAssertEqual(h.transport.opens, 1)
        do { _ = try await task.value; XCTFail("Cancelled command succeeded") }
        catch {
            let error = try XCTUnwrap(error as? EarbudsIntentError)
            XCTAssertEqual(error.code, "CANCELLED")
            XCTAssertEqual(error.receipt?.result, .cancelled)
            XCTAssertFalse(error.receipt?.wasSent ?? true)
        }
        h.transport.eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 0x77, 0x81, sequence: 0, payload: [])))
        h.session.close(); h.session.open()
        await h.drain()
        XCTAssertTrue(h.transport.writes.isEmpty)
        XCTAssertEqual(h.service.activeRequestCount, 0)
    }

    @MainActor
    func testT1805SentSceneCancellationPreservesActualConfirmationAndStopsLaterWrites() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let scene = try await h.save(SceneDefinition(name: "取消", noise: .ancLevel(.max), gameMode: .enabled(true)))
        let sent = h.observeSceneState(scene, description: "Cancellable scene noise SET sent") {
            $0.steps.contains { $0.action == .ancLevel(.max) && $0.phase == .sent && $0.wasSent }
        }
        let cancelRequested = h.observeSceneState(scene, description: "Sent scene received task cancellation") {
            $0.cancelRequested && $0.wasSent && !$0.phase.isTerminal
        }
        defer { sent.detach(); cancelRequested.detach() }
        var finished = false
        let task = Task { defer { finished = true }; return try await h.executor.applyScene(id: scene.id) }
        defer { task.cancel() }
        _ = try await sent.wait(in: self)
        XCTAssertEqual(h.transport.writes.count, 1)
        task.cancel()
        _ = try await cancelRequested.wait(in: self)
        XCTAssertFalse(finished, "Sent cancellation must wait for real confirmation window")
        XCTAssertTrue(h.coordinator.status?.cancelRequested == true)
        h.transport.reportNoise()
        do { _ = try await task.value; XCTFail("Cancelled scene succeeded") }
        catch {
            let error = try XCTUnwrap(error as? EarbudsIntentError)
            XCTAssertEqual(error.code, "CANCELLED_AFTER_SEND")
            XCTAssertEqual(error.sceneState?.phase, .cancelled)
            XCTAssertEqual(error.sceneState?.steps.map(\.phase), [.confirmed, .skipped])
        }
        XCTAssertEqual(h.transport.writes.count, 1)
        XCTAssertNil(h.session.writeLeaseID)
    }

    @MainActor
    func testSentCommandCancellationUsesNaturalWindowAndRetainsExecutionOutcome() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let task = Task { try await h.executor.setNoise(mode: .noiseCancellation, level: .max) }
        await h.settle(); task.cancel(); await h.settle()
        let deadline = try XCTUnwrap(h.session.state.operations[.noise]?.deadline)
        h.clock.advance(by: deadline - h.clock.now - 0.01)
        XCTAssertEqual(h.service.activeRequestCount, 1)
        h.clock.advance(by: deadline - h.clock.now)
        await h.drain()
        do { _ = try await task.value; XCTFail("Unconfirmed cancellation succeeded") }
        catch {
            let error = try XCTUnwrap(error as? EarbudsIntentError)
            XCTAssertEqual(error.code, "CANCELLED_AFTER_SEND")
            XCTAssertEqual(error.receipt?.executionResult, .unconfirmed)
        }
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testT1807UserDisconnectedAndPermissionFailuresNeverReconnectOrWrite() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        for permission in [IntentBluetoothPermission.denied, .restricted, .notDetermined] {
            h.providers.permission = permission
            do { _ = try await h.executor.setGameMode(enabled: true); XCTFail("Missing permission accepted") }
            catch {
                let error = try XCTUnwrap(error as? EarbudsIntentError)
                XCTAssertTrue(error.code.hasPrefix("BLUETOOTH_PERMISSION"))
                XCTAssertTrue(error.message.contains("应用"))
            }
        }
        h.providers.permission = .allowed
        h.session.close(intent: .disconnectedByUser)
        do { _ = try await h.executor.setGameMode(enabled: true); XCTFail("Disconnected action accepted") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "USER_DISCONNECTED") }
        // The production host unbinds the closed session, not merely closes it.
        h.providers.userDisconnected = true
        h.service.bind(session: nil, targetDeviceID: nil)
        do { _ = try await h.executor.setGameMode(enabled: true); XCTFail("Unbound disconnected action accepted") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "USER_DISCONNECTED") }
        h.providers.userDisconnected = false
        do { _ = try await h.executor.setGameMode(enabled: true); XCTFail("Unbound action accepted") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "DEVICE_NOT_READY") }
        XCTAssertTrue(h.transport.writes.isEmpty)
        XCTAssertEqual(h.transport.opens, 1)
    }

    @MainActor
    func testT1806UnknownAndHistoricalSystemBatteryKeepSourceAndTimeWithoutZeroOrFreshening() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let old = Date(timeIntervalSince1970: 800)
        h.providers.battery.combined = .init(value: 72, source: .systemBattery, asOf: old)
        h.providers.battery.left = .init(value: 0, source: .systemBattery, asOf: nil)
        h.providers.firmware = .init(value: "158.158.105", source: .remoteQuery, asOf: old)
        let before = h.transport.packets.count
        let first = try await h.executor.getStatus()
        h.clock.advance(by: 60)
        let second = try await h.executor.getStatus()
        XCTAssertEqual(first, second)
        XCTAssertEqual(second.battery.combined.asOf, old)
        XCTAssertEqual(second.battery.combined.source, .systemBattery)
        XCTAssertNil(second.battery.left.asOf)
        XCTAssertFalse(second.battery.left.isUnknown, "Actual zero is distinct from unknown")
        XCTAssertTrue(second.battery.enclosure.isUnknown)
        XCTAssertTrue(second.noise.isUnknown)
        XCTAssertTrue(second.equalizer.isUnknown)
        XCTAssertTrue(second.gameMode.isUnknown)
        XCTAssertEqual(second.firmware.asOf, old)
        XCTAssertEqual(h.transport.packets.count, before)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(second.json().utf8)) as? [String: Any])
        let battery = try XCTUnwrap(json["battery"] as? [String: Any])
        let enclosure = try XCTUnwrap(battery["enclosure"] as? [String: Any])
        XCTAssertTrue(enclosure["value"] is NSNull)
        XCTAssertTrue(enclosure["asOf"] is NSNull)
        XCTAssertEqual(enclosure["isUnknown"] as? Bool, true)
        XCTAssertFalse(try second.json().contains("fixture-device"))
    }

    @MainActor
    func testReportedFeatureSourceAndOriginalTimestampSurviveCachedStatusReads() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        h.transport.reportNoise()
        let first = try await h.executor.getStatus()
        XCTAssertEqual(first.noise.value, "降噪")
        XCTAssertEqual(first.ancLevel.value, "深度")
        XCTAssertEqual(first.noise.source, .report)
        XCTAssertEqual(first.noise.asOf, Date(timeIntervalSince1970: 1_000 + h.clock.now))
        h.clock.advance(by: 20)
        let later = try await h.executor.getStatus()
        XCTAssertEqual(later.noise, first.noise)
        h.session.close(); h.session.open()
        let reopened = try await h.executor.getStatus()
        XCTAssertTrue(reopened.noise.isUnknown, "Do not revive a prior-session state")
    }

    @MainActor
    func testOptionalRefreshUsesOnlyPassedProviderAndFailedRefreshRetainsKnownValues() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        h.providers.battery.combined = .init(value: 65, source: .systemBattery, asOf: nil)
        _ = try await h.executor.getStatus()
        XCTAssertEqual(h.providers.refreshCalls, 0)
        h.providers.refreshOutcome = .partial
        let refreshed = try await h.executor.getStatus(refresh: true)
        XCTAssertEqual(refreshed.refresh, .partial)
        XCTAssertEqual(refreshed.battery.combined.value, 65)
        XCTAssertNil(refreshed.battery.combined.asOf)
        XCTAssertEqual(h.providers.refreshCalls, 1)
        XCTAssertTrue(h.transport.writes.isEmpty)
        h.providers.permission = .denied
        do { _ = try await h.executor.getStatus(refresh: true); XCTFail("Denied refresh reached provider") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "BLUETOOTH_PERMISSION_DENIED") }
        XCTAssertEqual(h.providers.refreshCalls, 1)
        let cached = try await h.executor.getStatus()
        XCTAssertEqual(cached.permission, .denied)
        XCTAssertTrue(cached.summary.contains("系统设置"))
    }

    @MainActor
    func testDifferentReadbackReturnsActualUnconfirmedReceiptAndNeverRetriesSET() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let task = Task { try await h.executor.setGameMode(enabled: true) }
        await h.settle()
        h.clock.advance(by: 0.2)
        try h.transport.reply([0x0d, 1], payload: [0, 1, 6, 0])
        await h.drain()
        do { _ = try await task.value; XCTFail("A different state succeeded") }
        catch {
            let error = try XCTUnwrap(error as? EarbudsIntentError)
            XCTAssertEqual(error.code, "DIFFERENT_STATE")
            XCTAssertEqual(error.receipt?.result, .unconfirmed)
            XCTAssertEqual(error.receipt?.executionResult, .unconfirmed)
        }
        XCTAssertEqual(h.transport.writes.count, 1)
        let status = try await h.executor.getStatus()
        XCTAssertEqual(status.gameMode.value, false, "Live observation wins over the requested target")
        XCTAssertEqual(status.gameMode.source, .readback)
    }

    @MainActor
    func testSendFailureAndSessionReplacementPreserveServiceErrorsWithoutPrivateDetails() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        h.transport.failNextWrite = true
        let failed = Task { try await h.executor.setNoise(mode: .noiseCancellation, level: .max) }
        await h.drain()
        do { _ = try await failed.value; XCTFail("Send failure accepted") }
        catch {
            let error = try XCTUnwrap(error as? EarbudsIntentError)
            XCTAssertEqual(error.code, "SEND_FAILED")
            XCTAssertEqual(error.receipt?.result, .failed)
            XCTAssertFalse(error.message.contains("fixture-device"))
        }
        let task = Task { try await h.executor.setNoise(mode: .noiseCancellation, level: .max) }
        await h.settle()
        h.service.bind(session: nil, targetDeviceID: nil)
        h.transport.reportNoise()
        await h.drain()
        do { _ = try await task.value; XCTFail("Old session completed new runtime state") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.receipt?.result, .disconnected) }
        XCTAssertEqual(h.service.activeRequestCount, 0)
    }
}
