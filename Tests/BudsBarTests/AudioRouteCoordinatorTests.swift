import Foundation
import XCTest
@testable import BudsBar

actor FakeAudioHardwareClient: AudioHardwareClient {
    enum Behavior: Sendable { case confirm, silent, deferred, fail(Int32) }
    struct Write: Equatable, Sendable {
        let direction: AudioRouteDirection
        let uid: String
        let objectID: UInt32
    }
    private(set) var value: AudioRouteSnapshot
    private(set) var writes: [Write] = []
    private(set) var attempts: [AudioRouteDirection] = []
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var isMonitoring = false
    var inputBehavior: Behavior = .confirm
    var outputBehavior: Behavior = .confirm
    private var sink: AsyncStream<AudioHardwareEvent>.Continuation?
    private var time: TimeInterval = 0
    private var inputChangeBeforeOutput: String?
    private var snapshotFailure: AudioRouteError?
    init(_ value: AudioRouteSnapshot = FakeAudioHardwareClient.baseline) { self.value = value }
    static var baseline: AudioRouteSnapshot {
        AudioRouteSnapshot(devices: [
            AudioRouteDevice(uid: "old-in", objectID: 1, name: "内置麦克风", isAlive: true, inputChannels: 1, outputChannels: 0),
            AudioRouteDevice(uid: "old-out", objectID: 2, name: "Mac 扬声器", isAlive: true, inputChannels: 0, outputChannels: 2),
            AudioRouteDevice(uid: "new-in", objectID: 3, name: "USB 麦克风", isAlive: true, inputChannels: 1, outputChannels: 0),
            AudioRouteDevice(uid: "new-out", objectID: 4, name: "Air5 Pro", isAlive: true, inputChannels: 1, outputChannels: 2),
            AudioRouteDevice(uid: "same-name", objectID: 5, name: "Air5 Pro", isAlive: true, inputChannels: 1, outputChannels: 2)
        ], defaultInputUID: "old-in", defaultOutputUID: "old-out", inputSettable: true, outputSettable: true)
    }
    func snapshot() async throws -> AudioRouteSnapshot {
        if let snapshotFailure { throw snapshotFailure }
        return value
    }
    func startMonitoring() async throws -> AsyncStream<AudioHardwareEvent> {
        starts += 1
        isMonitoring = true
        let (stream, continuation) = AsyncStream<AudioHardwareEvent>.makeStream()
        sink = continuation
        return stream
    }
    func stopMonitoring() async {
        if isMonitoring { stops += 1 }
        isMonitoring = false
        sink?.finish()
        sink = nil
    }
    func writeDefault(_ direction: AudioRouteDirection, uid: String,
                      expectedCurrentUID: String?, expectedOtherUID: String?) async throws -> AudioHardwareWrite {
        try Task.checkCancellation()
        if direction == .output, let uid = inputChangeBeforeOutput {
            value.defaultInputUID = uid
            inputChangeBeforeOutput = nil
        }
        guard let device = value.device(uid), device.isAvailable(for: direction) else {
            throw AudioRouteError.unavailable(direction)
        }
        guard value.isSettable(direction) else { throw AudioRouteError.notSettable(direction) }
        guard value.current(direction) == expectedCurrentUID else { throw AudioRouteError.externalChange(direction) }
        let other: AudioRouteDirection = direction == .input ? .output : .input
        guard value.current(other) == expectedOtherUID else { throw AudioRouteError.externalChange(other) }
        attempts.append(direction)
        let behavior = direction == .input ? inputBehavior : outputBehavior
        if case .fail(let status) = behavior { throw AudioRouteError.hardware(operation: "设置", status: status) }
        writes.append(Write(direction: direction, uid: uid, objectID: device.objectID))
        switch behavior {
        case .confirm: setCurrent(direction, uid: uid); sink?.yield(.defaultChanged(direction))
        case .silent: setCurrent(direction, uid: uid)
        case .deferred, .fail: break
        }
        return AudioHardwareWrite(sentAt: time)
    }
    func configure(input: Behavior = .confirm, output: Behavior = .confirm) {
        inputBehavior = input; outputBehavior = output
    }
    func setTime(_ time: TimeInterval) { self.time = time }
    func changeInputBeforeNextOutput(_ uid: String) { inputChangeBeforeOutput = uid }
    func failSnapshots(_ failure: AudioRouteError?) { snapshotFailure = failure }
    func replace(_ value: AudioRouteSnapshot, event: AudioHardwareEvent? = nil) {
        self.value = value
        if let event { sink?.yield(event) }
    }
    func changeDefault(_ direction: AudioRouteDirection, uid: String, emit: Bool = true) {
        setCurrent(direction, uid: uid)
        if emit { sink?.yield(.defaultChanged(direction)) }
    }
    func emit(_ event: AudioHardwareEvent) { sink?.yield(event) }
    private func setCurrent(_ direction: AudioRouteDirection, uid: String) {
        if direction == .input { value.defaultInputUID = uid } else { value.defaultOutputUID = uid }
    }
}

@MainActor
final class AudioRouteTestFixture {
    let suite = "AudioRouteTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let preferences: AudioRoutePreferences
    let client: FakeAudioHardwareClient
    let clock = TestClock()
    let coordinator: AudioRouteCoordinator
    init(value: AudioRouteSnapshot = FakeAudioHardwareClient.baseline) {
        defaults = UserDefaults(suiteName: suite)!
        preferences = AudioRoutePreferences(defaults: defaults)
        client = FakeAudioHardwareClient(value)
        let clock = clock
        coordinator = AudioRouteCoordinator(client: client, preferences: preferences,
            now: { clock.now }, schedule: { delay, work in
                clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
            })
    }
    isolated deinit { defaults.removePersistentDomain(forName: suite) }
    func ready() async {
        await coordinator.setEnabled(true)
        coordinator.selectInput("new-in")
        coordinator.selectOutput("new-out")
        coordinator.confirmSelectedOutput()
    }
}

final class AudioRouteCoordinatorTests: XCTestCase {
    // Ordinary arguments let async actor reads settle before XCTest's autoclosures.
    private func expectEqual<T: Equatable>(_ actual: T, _ expected: T,
        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual, expected, file: file, line: line)
    }
    private func expectTrue(_ actual: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(actual, file: file, line: line)
    }
    private func expectFalse(_ actual: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(actual, file: file, line: line)
    }
    @MainActor
    private func settle(_ message: String = "Audio operation did not reach the expected state",
                        until condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail(message)
    }

    @MainActor
    func testDefaultOffAndEnableOnlyEnumeratesAndPreferencesAreIndependent() async throws {
        let f = AudioRouteTestFixture()
        XCTAssertFalse(f.preferences.enabled)
        XCTAssertFalse(f.coordinator.enabled)
        XCTAssertNil(f.coordinator.selectedInputUID)
        let disabled = f.coordinator.apply()
        XCTAssertEqual(disabled.receipt.error, .disabled)
        await f.ready()
        XCTAssertTrue(f.coordinator.isMonitoring)
        let writes = await f.client.writes
        XCTAssertTrue(writes.isEmpty)
        let reloaded = AudioRoutePreferences(defaults: f.defaults)
        XCTAssertTrue(reloaded.enabled)
        XCTAssertEqual(reloaded.inputUID, "new-in")
        XCTAssertEqual(reloaded.confirmedOutputUID, "new-out")
        let restarted = AudioRouteCoordinator(client: f.client, preferences: reloaded)
        XCTAssertNil(restarted.lastAppliedReceipt)
        XCTAssertFalse(restarted.canRestore)
        await restarted.shutdown()
        await f.coordinator.shutdown()
    }

    @MainActor
    func testT1808DuplicateNamesRequireExplicitConfirmedUID() async throws {
        let f = AudioRouteTestFixture()
        await f.coordinator.setEnabled(true)
        f.coordinator.selectInput("new-in")
        f.coordinator.selectOutput("same-name")
        XCTAssertEqual(f.coordinator.apply().receipt.error, .outputConfirmationRequired)
        f.coordinator.confirmSelectedOutput()
        let handle = f.coordinator.apply()
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.phase, .completed)
        let writes = await f.client.writes
        XCTAssertEqual(writes.map(\.uid), ["new-in", "same-name"])
        XCTAssertEqual(handle.receipt.output.afterUID, "same-name")
        f.coordinator.selectOutput("new-out")
        XCTAssertNil(f.coordinator.confirmedOutputUID)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testT1809RemapsObjectIDFromUIDAtEachWriteAndNeverRebindsMissingUID() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        var fresh = await f.client.value
        fresh.devices = fresh.devices.map { device in
            AudioRouteDevice(uid: device.uid, objectID: device.objectID + 100, name: device.name,
                isAlive: device.isAlive, inputChannels: device.inputChannels, outputChannels: device.outputChannels)
        }
        await f.client.replace(fresh)
        let handle = f.coordinator.apply()
        await settle { handle.receipt.phase.isTerminal }
        let writes = await f.client.writes
        XCTAssertEqual(writes.map(\.objectID), [103, 104])
        fresh = await f.client.value
        fresh.devices.removeAll { $0.uid == "new-out" }
        await f.client.replace(fresh, event: .devicesChanged)
        await settle { f.coordinator.snapshot.device("new-out") == nil }
        XCTAssertEqual(f.coordinator.selectedOutputUID, "new-out")
        XCTAssertEqual(f.coordinator.apply().receipt.error, .unavailable(.output))
        expectEqual(await f.client.writes.count, 2)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testT1810StatusZeroAndMatchingReadbackWithoutListenerNeverComplete() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .silent)
        let handle = f.coordinator.apply()
        await settle { handle.receipt.input.phase == .waiting }
        XCTAssertFalse(handle.receipt.input.confirmed)
        f.clock.advance(by: 2.99)
        XCTAssertFalse(handle.receipt.phase.isTerminal)
        f.clock.advance(by: 3 - f.clock.now)
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.phase, .failed)
        XCTAssertEqual(handle.receipt.input.error, .timeout(.input))
        XCTAssertTrue(handle.receipt.input.actuallyChanged)
        XCTAssertTrue(f.coordinator.canRestore)
        expectEqual(await f.client.writes.map(\.direction), [.input])
        await f.client.emit(.defaultChanged(.input))
        try await Task.sleep(nanoseconds: 2_000_000)
        XCTAssertEqual(handle.receipt.phase, .failed)
        expectEqual(await f.client.writes.count, 1)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testT1811InputConfirmedOutputFailureAndProtectedRestore() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(output: .fail(-42))
        let handle = f.coordinator.apply()
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.phase, .partial)
        XCTAssertTrue(handle.receipt.input.confirmed)
        XCTAssertTrue(handle.receipt.input.actuallyChanged)
        XCTAssertFalse(handle.receipt.output.sent)
        expectEqual(await f.client.writes.map(\.direction), [.input])
        await f.client.configure()
        let restore = f.coordinator.restore()
        await settle { restore.receipt.phase.isTerminal }
        XCTAssertEqual(restore.receipt.phase, .completed)
        XCTAssertEqual(restore.receipt.restoringRequestID, handle.receipt.requestID)
        XCTAssertEqual(restore.receipt.output.phase, .unchanged)
        expectEqual(await f.client.writes.map(\.uid), ["new-in", "old-in"])
        XCTAssertFalse(f.coordinator.canRestore)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testT1812ExternalChangeIsNeverOverwrittenAndOtherOwnedFieldCanRestore() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        let handle = f.coordinator.apply()
        await settle { handle.receipt.phase.isTerminal }
        await f.client.changeDefault(.input, uid: "old-in")
        let restore = f.coordinator.restore()
        await settle { restore.receipt.phase.isTerminal }
        XCTAssertEqual(restore.receipt.phase, .partial)
        XCTAssertEqual(restore.receipt.input.phase, .skipped)
        XCTAssertEqual(restore.receipt.input.error, .externalChange(.input))
        XCTAssertTrue(restore.receipt.output.confirmed)
        expectEqual(await f.client.writes.map(\.uid), ["new-in", "new-out", "old-out"])
        expectEqual(await f.client.value.defaultInputUID, "old-in")
        await f.coordinator.shutdown()
    }

    @MainActor
    func testT1813OriginalOfflineIsSkippedAndNeverReplacedWithSameName() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        let handle = f.coordinator.apply()
        await settle { handle.receipt.phase.isTerminal }
        var fresh = await f.client.value
        fresh.devices.removeAll { $0.uid == "old-in" }
        fresh.devices.append(AudioRouteDevice(uid: "replacement", objectID: 9,
            name: "内置麦克风", isAlive: true, inputChannels: 1, outputChannels: 0))
        await f.client.replace(fresh, event: .devicesChanged)
        let restore = f.coordinator.restore()
        await settle { restore.receipt.phase.isTerminal }
        XCTAssertEqual(restore.receipt.phase, .partial)
        XCTAssertEqual(restore.receipt.input.error, .originalUnavailable(.input))
        expectEqual(await f.client.writes.map(\.uid), ["new-in", "new-out", "old-out"])
        await f.coordinator.shutdown()
    }

    @MainActor
    func testT1814DisableStopsListenersSealsPendingAndNeverRestoresAutomatically() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .deferred)
        let handle = f.coordinator.apply()
        await settle { handle.receipt.input.phase == .waiting }
        await f.coordinator.setEnabled(false)
        XCTAssertFalse(f.preferences.enabled)
        XCTAssertFalse(AudioRoutePreferences(defaults: f.defaults).enabled)
        XCTAssertEqual(handle.receipt.phase, .cancelled)
        XCTAssertEqual(handle.receipt.error, .disabled)
        expectFalse(await f.client.isMonitoring)
        expectEqual(await f.client.stops, 1)
        f.clock.advance(by: 10)
        expectEqual(await f.client.writes.count, 1)
        XCTAssertEqual(f.coordinator.apply().receipt.error, .disabled)
        expectEqual((await handle.result()).phase, .cancelled)
    }

    @MainActor
    func testT1814ReleaseCompletesRetainedHandleAndReclaimsMonitor() async throws {
        let suite = "AudioRelease.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeAudioHardwareClient()
        await client.configure(input: .deferred)
        let clock = TestClock()
        var coordinator: AudioRouteCoordinator? = AudioRouteCoordinator(client: client,
            preferences: AudioRoutePreferences(defaults: defaults),
            now: { clock.now }, schedule: { delay, work in
                clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
            })
        await coordinator!.setEnabled(true)
        coordinator!.selectInput("new-in")
        coordinator!.selectOutput("new-out")
        coordinator!.confirmSelectedOutput()
        let handle = coordinator!.apply()
        await settle { handle.receipt.input.phase == .waiting }
        XCTAssertEqual(handle.receipt.input.phase, .waiting)
        XCTAssertFalse(handle.receipt.phase.isTerminal)
        let released = { [weak coordinator] in coordinator }
        coordinator = nil
        XCTAssertNil(released())
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.error, .released)
        expectFalse(await client.isMonitoring)
    }

    @MainActor
    func testPreflightChecksBothDirectionsBeforeAnyWrite() async throws {
        var bad = FakeAudioHardwareClient.baseline
        bad.outputSettable = false
        let f = AudioRouteTestFixture(value: bad)
        await f.ready()
        XCTAssertEqual(f.coordinator.apply().receipt.error, .notSettable(.output))
        expectTrue(await f.client.writes.isEmpty)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testBusyAndUnchangedSelectionDoNotWriteOrReplaceActiveReceipt() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .deferred)
        let handle = f.coordinator.apply()
        let busy = f.coordinator.apply()
        XCTAssertEqual(busy.receipt.error, .busy)
        XCTAssertEqual(f.coordinator.receipt?.requestID, handle.receipt.requestID)
        await settle { handle.receipt.input.phase == .waiting }
        await f.coordinator.setEnabled(false)
        await f.client.configure()
        await f.coordinator.setEnabled(true)
        f.coordinator.selectInput("old-in")
        f.coordinator.selectOutput("old-out")
        f.coordinator.confirmSelectedOutput()
        let unchanged = f.coordinator.apply()
        await settle { unchanged.receipt.phase.isTerminal }
        XCTAssertEqual(unchanged.receipt.input.phase, .unchanged)
        XCTAssertEqual(unchanged.receipt.output.phase, .unchanged)
        expectEqual(await f.client.writes.count, 1)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testExternalDefaultChangeOrTargetDisappearanceStopsLaterOutput() async throws {
        for disappear in [false, true] {
            let f = AudioRouteTestFixture()
            await f.ready()
            await f.client.configure(input: .deferred)
            let handle = f.coordinator.apply()
            await settle { handle.receipt.input.phase == .waiting }
            if disappear {
                var fresh = await f.client.value
                fresh.devices.removeAll { $0.uid == "new-out" }
                await f.client.replace(fresh, event: .devicesChanged)
            } else {
                await f.client.changeDefault(.output, uid: "same-name")
            }
            await settle { handle.receipt.phase.isTerminal }
            XCTAssertEqual(handle.receipt.error, disappear ? .unavailable(.output) : .externalChange(.output))
            expectEqual(await f.client.writes.map(\.direction), [.input])
            await f.coordinator.shutdown()
        }
    }

    @MainActor
    func testCancellationAfterSendRetainsNaturalConfirmationAndStopsOutput() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .deferred)
        let handle = f.coordinator.apply()
        await settle { handle.receipt.input.phase == .waiting }
        handle.cancel()
        XCTAssertFalse(handle.receipt.phase.isTerminal)
        await f.client.changeDefault(.input, uid: "new-in")
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.phase, .cancelled)
        XCTAssertTrue(handle.receipt.input.confirmed)
        XCTAssertEqual(handle.receipt.output.phase, .skipped)
        expectEqual(await f.client.writes.map(\.direction), [.input])
        await f.coordinator.shutdown()
    }

    @MainActor
    func testOutputHasIndependentThreeSecondWindowAndRestoreAlsoNeedsListener() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .deferred, output: .deferred)
        let handle = f.coordinator.apply()
        await settle { handle.receipt.input.phase == .waiting }
        f.clock.advance(by: 2)
        await f.client.setTime(f.clock.now)
        await f.client.changeDefault(.input, uid: "new-in")
        await settle { handle.receipt.output.phase == .waiting }
        f.clock.advance(by: 2)
        XCTAssertFalse(handle.receipt.phase.isTerminal)
        f.clock.advance(by: 1)
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.phase, .partial)
        XCTAssertEqual(handle.receipt.output.sentAt, 2)
        await f.client.setTime(f.clock.now)
        await f.client.configure(input: .silent)
        let restore = f.coordinator.restore()
        await settle { restore.receipt.input.phase == .waiting }
        f.clock.advance(by: 3)
        await settle { restore.receipt.phase.isTerminal }
        XCTAssertEqual(restore.receipt.input.error, .timeout(.input))
        XCTAssertFalse(restore.receipt.input.confirmed)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testNoRuntimeReceiptRestoreDoesNotApplyAndCancelBeforeSendDoesNotWrite() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        let empty = f.coordinator.restore()
        XCTAssertEqual(empty.receipt.phase, .failed)
        let handle = f.coordinator.apply()
        handle.cancel()
        XCTAssertEqual(handle.receipt.phase, .cancelled)
        try await Task.sleep(nanoseconds: 2_000_000)
        expectTrue(await f.client.writes.isEmpty)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testOtherDirectionIsRecheckedBeforeNextWriteWithoutWaitingForItsListener() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.changeInputBeforeNextOutput("old-in")
        let handle = f.coordinator.apply()
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.phase, .partial)
        XCTAssertEqual(handle.receipt.error, .externalChange(.input))
        expectEqual(await f.client.writes.map(\.direction), [.input])
        await f.coordinator.shutdown()
    }

    @MainActor
    func testDeviceListEventCannotSubstituteForDefaultPropertyConfirmation() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .silent)
        let handle = f.coordinator.apply()
        await settle { handle.receipt.input.phase == .waiting }
        await f.client.emit(.devicesChanged)
        await settle { f.coordinator.snapshot.defaultInputUID == "new-in" }
        XCTAssertFalse(handle.receipt.input.confirmed)
        XCTAssertFalse(handle.receipt.phase.isTerminal)
        f.clock.advance(by: 3)
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.input.error, .timeout(.input))
        await f.coordinator.shutdown()
    }

    @MainActor
    func testRestorationCanBePartialAndRetainsRemainingOwnedField() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        let applied = f.coordinator.apply()
        await settle { applied.receipt.phase.isTerminal }
        await f.client.configure(output: .fail(-71))
        let restore = f.coordinator.restore()
        await settle { restore.receipt.phase.isTerminal }
        XCTAssertEqual(restore.receipt.phase, .partial)
        XCTAssertTrue(restore.receipt.input.confirmed)
        XCTAssertFalse(f.coordinator.lastAppliedReceipt!.input.actuallyChanged)
        XCTAssertTrue(f.coordinator.lastAppliedReceipt!.output.actuallyChanged)
        expectEqual(await f.client.writes.map(\.uid), ["new-in", "new-out", "old-in"])
        await f.coordinator.shutdown()
    }

    @MainActor
    func testHundredEnableDisableCyclesReleaseListenersAndIssueNoWrites() async throws {
        let f = AudioRouteTestFixture()
        for _ in 0..<100 {
            await f.coordinator.setEnabled(true)
            XCTAssertTrue(f.coordinator.isMonitoring)
            await f.coordinator.setEnabled(false)
            XCTAssertFalse(f.coordinator.isMonitoring)
        }
        expectEqual(await f.client.starts, 100)
        expectEqual(await f.client.stops, 100)
        expectTrue(await f.client.writes.isEmpty)
    }

    @MainActor
    func testAppShutdownPreservesOptInButDropsRuntimeOwnership() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(input: .deferred)
        let pending = f.coordinator.apply()
        await settle { pending.receipt.input.phase == .waiting }
        await f.coordinator.shutdown()
        XCTAssertTrue(f.preferences.enabled)
        XCTAssertTrue(AudioRoutePreferences(defaults: f.defaults).enabled)
        XCTAssertEqual(f.preferences.inputUID, "new-in")
        XCTAssertEqual(f.preferences.confirmedOutputUID, "new-out")
        XCTAssertFalse(f.coordinator.enabled)
        XCTAssertFalse(f.coordinator.isMonitoring)
        XCTAssertEqual(pending.receipt.phase, .cancelled)
        XCTAssertEqual(pending.receipt.error, .released)
        expectFalse(await f.client.isMonitoring)
        expectEqual(await f.client.writes.count, 1)
        expectEqual(await f.client.value.defaultInputUID, "old-in")
        let nextLaunch = AudioRouteCoordinator(client: f.client, preferences: f.preferences)
        XCTAssertTrue(nextLaunch.enabled)
        XCTAssertNil(nextLaunch.lastAppliedReceipt)
        await nextLaunch.startIfEnabled()
        expectEqual(await f.client.writes.count, 1)
        await nextLaunch.shutdown()
    }

    @MainActor
    func testCancellationAtSendingHandoffDoesNotIssuePlatformWrite() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        let handle = f.coordinator.apply()
        let token = handle.observe { value in
            if value.input.phase == .sending { handle.cancel() }
        }
        await settle { handle.receipt.phase.isTerminal }
        handle.removeObserver(token)
        XCTAssertEqual(handle.receipt.phase, .cancelled)
        XCTAssertFalse(handle.receipt.input.sent)
        expectTrue(await f.client.writes.isEmpty)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testExternalChangeDuringRunPreservesHistoricalModificationForRestoreExplanation() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        await f.client.configure(output: .deferred)
        let handle = f.coordinator.apply()
        await settle { handle.receipt.output.phase == .waiting }
        await f.client.changeDefault(.input, uid: "old-in")
        await settle { handle.receipt.phase.isTerminal }
        XCTAssertEqual(handle.receipt.error, .externalChange(.input))
        XCTAssertTrue(handle.receipt.input.actuallyChanged)
        XCTAssertTrue(f.coordinator.lastAppliedReceipt!.input.actuallyChanged)
        let restore = f.coordinator.restore()
        await settle { restore.receipt.phase.isTerminal }
        XCTAssertEqual(restore.receipt.input.phase, .skipped)
        XCTAssertEqual(restore.receipt.input.error, .externalChange(.input))
        expectEqual(await f.client.writes.count, 2)
        await f.coordinator.shutdown()
    }

    @MainActor
    func testOldSuccessReceiptDoesNotMaskEnableFailureOrDisabledState() async throws {
        let f = AudioRouteTestFixture()
        await f.ready()
        let completed = f.coordinator.apply()
        await settle { completed.receipt.phase.isTerminal }
        XCTAssertEqual(completed.receipt.phase, .completed)
        await f.coordinator.setEnabled(false)
        XCTAssertTrue(AudioRouteView.status(for: f.coordinator).contains("功能已关闭"))
        let failure = AudioRouteError.hardware(operation: "读取", status: -78)
        await f.client.failSnapshots(failure)
        await f.coordinator.setEnabled(true)
        XCTAssertFalse(f.coordinator.isMonitoring)
        XCTAssertEqual(f.coordinator.receipt?.phase, .completed)
        XCTAssertEqual(AudioRouteView.status(for: f.coordinator), failure.message)
        expectFalse(await f.client.isMonitoring)
        await f.coordinator.shutdown()
    }
}
