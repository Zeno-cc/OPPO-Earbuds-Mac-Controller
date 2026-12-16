import Foundation
import XCTest
@testable import BudsCore
@testable import BudsBar

final class DiagnosticExportTests: XCTestCase {
    @MainActor
    func testCachedEvidenceBeforeDiagnosticInitializationKeepsOriginalAge() async throws {
        let store = DiagnosticStore(now: { 100 })
        store.selectDevice(UUID(), profile: .encoAir5Pro)
        store.recordBattery(slot: .left, reading: BatteryReading(level: 80), source: .report, observedAt: 40)
        store.recordBattery(slot: .right, reading: BatteryReading(level: 70), source: .readback, observedAt: 60)
        let info = DeviceInformation(modelIdentifier: DeviceInformationField("OPPO Enco Air5 Pro", source: .profileMetadata),
            firmwareVersion: DeviceInformationField("158.158.105", source: .remoteQuery))
        store.receiveInformation(.ready(info), refresh: .succeeded, observedAt: 20)
        let snapshot = store.snapshot()
        XCTAssertEqual(snapshot.status.battery.first?.percentage.asOf, -60)
        XCTAssertEqual(snapshot.status.firmware.asOf, -80)
        XCTAssertEqual(snapshot.status.latestValidData.asOf, -40)
        XCTAssertEqual(snapshot.status.latestValidData.source, .readback)
        let preview = try await DiagnosticExporter().prepare(snapshot)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: preview.data) as? [String: Any])
        let status = try XCTUnwrap(json["status"] as? [String: Any])
        let firmware = try XCTUnwrap(status["firmware"] as? [String: Any])
        XCTAssertEqual(firmware["asOf"] as? Double, -80)
    }

    @MainActor private final class Destination: DiagnosticDestinationClient {
        var url: URL?
        var calls = 0
        init(_ url: URL? = nil) { self.url = url }
        func chooseDestination() async -> URL? { calls += 1; return url }
    }
    private actor ExportClient: DiagnosticExportClient {
        var failSave = false
        var saved: [Data] = []
        func setFailSave() { failSave = true }
        func prepare(_ snapshot: DiagnosticSnapshot) async throws -> DiagnosticExportPreview {
            try await DiagnosticExporter().prepare(snapshot)
        }
        func save(_ preview: DiagnosticExportPreview, to url: URL) async throws {
            if failSave { throw DiagnosticExportError.saveFailed }
            saved.append(preview.data)
        }
        func writes() -> [Data] { saved }
    }
    private actor BlockingExportClient: DiagnosticExportClient {
        var started = false
        var startedWaiter: CheckedContinuation<Void, Never>?
        var continuation: CheckedContinuation<Void, Never>?
        var prepareCount = 0
        func waitUntilStarted() async {
            if started { return }
            await withCheckedContinuation { startedWaiter = $0 }
        }
        func release() { continuation?.resume(); continuation = nil }
        func count() -> Int { prepareCount }
        func prepare(_ snapshot: DiagnosticSnapshot) async throws -> DiagnosticExportPreview {
            prepareCount += 1
            await withCheckedContinuation {
                continuation = $0; started = true; startedWaiter?.resume(); startedWaiter = nil
            }
            try Task.checkCancellation()
            return try await DiagnosticExporter().prepare(snapshot)
        }
        func save(_ preview: DiagnosticExportPreview, to url: URL) async throws {}
    }

    @MainActor
    func testSensitiveTransportCurveErrorsAndIdentitiesNeverEnterExportEvenWithRawTraceEnvironment() async throws {
        let privateText = "AA:BB:CC:DD:EE:FF /Users/private/secret custom-private-curve aa0f00"
        let store = DiagnosticStore(appVersion: "1.7.0", osVersion: "26.0", now: { 100 })
        let device = UUID(), session = UUID(), request = UUID()
        store.selectDevice(device, profile: .encoAir5Pro)
        var receipt = CommandReceipt(requestID: request, sessionID: session, generation: 1, feature: .equalizer)
        receipt.createdCurve = CustomEqualizer.newCurve(name: privateText)
        receipt.stage = .terminal; receipt.result = .failed; receipt.errorCode = .sendFailed
        store.record(receipt, source: DiagnosticSource(entry: privateText))
        store.receiveInformation(.failed(privateText), refresh: .failed(privateText))
        store.receiveInformation(.ready(DeviceInformation(
            modelIdentifier: DeviceInformationField(privateText, source: .remoteQuery),
            firmwareVersion: DeviceInformationField(privateText, source: .remoteQuery))), refresh: .failed(privateText))
        let preview = try await DiagnosticExporter().prepare(store.snapshot())
        for forbidden in [privateText, "AA:BB", "/Users/", "custom-private-curve", "aa0f00", device.uuidString, session.uuidString, request.uuidString] {
            XCTAssertFalse(preview.json.contains(forbidden), forbidden)
        }
        XCTAssertTrue(preview.json.contains("device-1"))
        XCTAssertTrue(preview.json.contains("session-1"))
        XCTAssertTrue(preview.json.contains("request-1"))
        XCTAssertTrue(preview.json.contains("SEND_FAILED"))
        XCTAssertEqual(store.snapshot().events.first?.source, .unknown)
        // The exporter has no raw-log input and does not read BUDSBAR_TRACE_RAW or any log file.
    }

    @MainActor
    func testRingKeepsNewest500MarksDropsAndAliasesSameRuntimeIdentity() async throws {
        var clock: TimeInterval = 10
        let store = DiagnosticStore(now: { clock })
        store.selectDevice(UUID(), profile: .encoAir5Pro)
        let session = UUID()
        for _ in 0..<620 {
            clock += 1
            store.append(feature: .noise, stage: .terminal, result: .confirmed, source: .panel,
                         session: session, request: UUID())
        }
        let snapshot = store.snapshot()
        XCTAssertEqual(store.eventCount, 500)
        XCTAssertEqual(snapshot.droppedEventCount, 120)
        XCTAssertEqual(snapshot.events.first?.relativeTime, 121)
        XCTAssertEqual(snapshot.events.last?.relativeTime, 620)
        XCTAssertEqual(Set(snapshot.events.map(\.sessionAlias)), ["session-1"])
        XCTAssertTrue(snapshot.truncated)
        let preview = try await DiagnosticExporter().prepare(snapshot)
        XCTAssertLessThanOrEqual(preview.data.count, 2 * 1024 * 1024)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: preview.data) as? [String: Any])
        XCTAssertEqual(json["truncated"] as? Bool, true)
        XCTAssertEqual(json["droppedEventCount"] as? Int, 120)
    }

    @MainActor
    func testByteLimitTruncatesOldestEventsAndMarksExactOmissions() async throws {
        let store = DiagnosticStore(now: { 0 })
        for _ in 0..<500 { store.append(feature: .gameMode, stage: .terminal, result: .confirmed, source: .intent, request: UUID()) }
        let snapshot = store.snapshot()
        let preview = try await DiagnosticExporter(maximumBytes: 5000).prepare(snapshot)
        XCTAssertLessThanOrEqual(preview.data.count, 5000)
        XCTAssertGreaterThan(preview.byteTruncatedEventCount, 0)
        XCTAssertEqual(preview.eventCount + preview.byteTruncatedEventCount, 500)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: preview.data) as? [String: Any])
        let events = try XCTUnwrap(json["events"] as? [[String: Any]])
        XCTAssertEqual(events.last?["requestAlias"] as? String, snapshot.events.last?.requestAlias)
        XCTAssertEqual(json["truncated"] as? Bool, true)
        XCTAssertEqual(Data(preview.json.utf8), preview.data)
    }

    @MainActor
    func testOversizedMetadataFailsInsteadOfWritingOversizedJSON() async throws {
        var snapshot = DiagnosticStore(now: { 0 }).snapshot()
        snapshot.appVersion = String(repeating: "1", count: 2 * 1024 * 1024 + 1)
        do { _ = try await DiagnosticExporter().prepare(snapshot); XCTFail("Expected bound failure") }
        catch DiagnosticExportError.metadataTooLarge {}
        catch { XCTFail("Unexpected error: \(type(of: error))") }
    }

    @MainActor
    func testUnknownCaseBatteryIsNotZeroOrCopiedAndHistoricalEvidenceKeepsTime() async throws {
        var clock: TimeInterval = 100
        let store = DiagnosticStore(now: { clock })
        store.recordBattery(slot: .left, reading: BatteryReading(level: 80, isCharging: false), source: .report, observedAt: 104)
        store.recordBattery(slot: .right, reading: BatteryReading(level: 60), source: .readback, observedAt: 105)
        clock = 120
        store.updateConnection(systemBluetooth: .disconnected, controlChannel: .disconnected)
        let snapshot = store.snapshot()
        let left = try XCTUnwrap(snapshot.status.battery.first { $0.slot == .left })
        let enclosure = try XCTUnwrap(snapshot.status.battery.first { $0.slot == .enclosure })
        XCTAssertEqual(left.percentage.value, 80)
        XCTAssertEqual(left.percentage.asOf, 4)
        XCTAssertEqual(left.percentage.source, .report)
        XCTAssertTrue(enclosure.percentage.isUnknown)
        XCTAssertNil(enclosure.percentage.value)
        XCTAssertEqual(snapshot.status.latestValidData.asOf, 5)
        let preview = try await DiagnosticExporter().prepare(snapshot)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: preview.data) as? [String: Any])
        let status = try XCTUnwrap(json["status"] as? [String: Any])
        let batteries = try XCTUnwrap(status["battery"] as? [[String: Any]])
        let caseJSON = try XCTUnwrap(batteries.first { $0["slot"] as? String == "enclosure" })
        let percentage = try XCTUnwrap(caseJSON["percentage"] as? [String: Any])
        XCTAssertEqual(percentage["value"] as? String, "unknown")
        XCTAssertEqual(percentage["isUnknown"] as? Bool, true)
        store.recordBattery(slot: .enclosure, reading: BatteryReading(level: 0), source: .report, observedAt: 120)
        XCTAssertEqual(store.status.battery.first { $0.slot == .enclosure }?.percentage.value, 0)
    }

    @MainActor
    func testBluetoothReadyDoesNotImplyControlReadyAndNewDeviceDoesNotInheritCache() async {
        let store = DiagnosticStore(now: { 0 })
        store.selectDevice(UUID(), profile: .encoAir5Pro)
        store.updateConnection(systemBluetooth: .ready, controlChannel: .failed)
        store.recordBattery(slot: .left, reading: BatteryReading(level: 70), source: .report, observedAt: 0)
        XCTAssertEqual(store.status.systemBluetooth, .ready)
        XCTAssertEqual(store.status.controlChannel, .failed)
        store.receive(nil)
        XCTAssertEqual(store.status.systemBluetooth, .ready)
        XCTAssertEqual(store.status.controlChannel, .disconnected)
        XCTAssertEqual(store.status.battery.first?.percentage.value, 70)
        store.selectDevice(UUID(), profile: .encoAir5Pro)
        XCTAssertTrue(store.status.battery.allSatisfy { $0.percentage.isUnknown })
    }

    @MainActor
    func testInformationFailureAndCancelRetainRealFirmwareAndIndependentRefreshState() async {
        let store = DiagnosticStore(now: { 100 })
        store.selectDevice(UUID(), profile: .encoAir5Pro)
        let info = DeviceInformation(modelIdentifier: DeviceInformationField("OPPO Enco Air5 Pro", source: .profileMetadata),
                                     firmwareVersion: DeviceInformationField("158.158.105", source: .remoteQuery))
        store.receiveInformation(.ready(info), refresh: .succeeded, observedAt: 105)
        store.receiveInformation(.failed("/Users/private/address"), refresh: .failed("/Users/private/address"))
        XCTAssertEqual(store.status.model.value, "OPPO Enco Air5 Pro")
        XCTAssertEqual(store.status.firmware.value, "158.158.105")
        XCTAssertEqual(store.status.firmware.asOf, 5)
        XCTAssertEqual(store.status.informationRefresh, .failed)
        store.receiveInformation(.unknown, refresh: .cancelled)
        XCTAssertEqual(store.status.informationRefresh, .cancelled)
        XCTAssertEqual(store.status.firmware.value, "158.158.105")
        XCTAssertEqual(store.status.latestValidData.source, .remoteQuery)
    }

    @MainActor
    func testReceiptStagesKeepActualSentTimeAndCancelledExecutionOutcome() async {
        var clock: TimeInterval = 100
        let store = DiagnosticStore(now: { clock })
        var receipt = CommandReceipt(requestID: UUID(), sessionID: UUID(), generation: 1, feature: .noise)
        store.record(receipt, source: .intent)
        receipt.stage = .queued; store.record(receipt, source: .intent)
        clock = 102; receipt.stage = .sent; receipt.wasSent = true
        store.record(receipt, source: .intent, sentAt: 101.5)
        clock = 104; receipt.stage = .terminal; receipt.result = .cancelled
        receipt.errorCode = .cancelledAfterSend; receipt.executionResult = .confirmed
        store.record(receipt, source: .intent)
        store.record(receipt, source: .intent)
        XCTAssertEqual(store.eventCount, 4)
        let terminal = store.snapshot().events.last
        XCTAssertEqual(terminal?.sentAt, 1.5)
        XCTAssertEqual(terminal?.resultCode, .cancelledAfterSend)
        XCTAssertEqual(terminal?.executionResult, .confirmed)
        XCTAssertEqual(terminal?.stage, .terminal)
        XCTAssertEqual(store.recentRequests.count, 1)
    }

    @MainActor
    func testInjectedProviderKeepsMissingCacheTimeUnknownAndNarrowCommandHookUsesActualReceiptTime() async {
        var clock: TimeInterval = 100
        let device = UUID(), session = UUID(), request = UUID()
        var state = EarbudsState()
        state.connectionGeneration = 1
        var operation = FeatureOperation(id: 1, generation: 1, target: .gameMode(true), phase: .sent,
                                         sentAt: 102.5, deadline: 105.5)
        operation.requestID = request
        state.operations[.gameMode] = operation
        var input = DiagnosticStateInput(deviceID: device, profile: .encoAir5Pro, systemBluetooth: .ready,
            observation: SessionObservation(sessionID: session, connectionState: .ready, intent: .connected,
                state: state, features: [:]),
            battery: [DiagnosticBatteryInput(slot: .combined, reading: BatteryReading(level: 75), source: .systemBattery, observedAt: nil)])
        let store = DiagnosticStore(now: { clock }, provider: { input })
        store.refreshFromProvider()
        XCTAssertEqual(store.status.controlChannel, .ready)
        XCTAssertEqual(store.status.battery.last?.percentage.value, 75)
        XCTAssertNil(store.status.battery.last?.percentage.asOf)
        XCTAssertFalse(store.status.latestValidData.isUnknown)
        XCTAssertNil(store.status.latestValidData.asOf)
        XCTAssertEqual(store.status.latestValidData.source, .systemBattery)
        var receipt = CommandReceipt(requestID: request, sessionID: session, generation: 1, feature: .gameMode)
        clock = 103
        store.recordCommand(receipt: receipt, source: "intent", acceptedAt: 101)
        XCTAssertEqual(store.snapshot().events.last?.relativeTime, 1)
        XCTAssertNil(store.snapshot().events.last?.sentAt, "Provider operations cannot invent a receipt's sent time")
        receipt.stage = .sent
        receipt.sentAt = 102.5
        store.recordCommand(receipt: receipt, source: "intent", acceptedAt: 101)
        XCTAssertEqual(store.snapshot().events.last?.sentAt, 2.5)
        input.observation = nil
        input.battery = [DiagnosticBatteryInput(slot: .combined, reading: nil, source: .unknown, observedAt: nil)]
        store.refreshFromProvider()
        XCTAssertEqual(store.status.battery.last?.percentage.value, 75)
        XCTAssertNil(store.status.battery.last?.percentage.asOf)
        receipt.stage = .terminal; receipt.result = .unconfirmed; receipt.errorCode = .readbackTimeout
        store.recordCommand(receipt: receipt, source: "/Users/private", acceptedAt: 101)
        XCTAssertEqual(store.snapshot().events.last?.sentAt, 2.5)
        XCTAssertEqual(store.snapshot().events.last?.source, .unknown)
        XCTAssertEqual(store.snapshot().events.last?.resultCode, .readbackTimeout)
    }

    @MainActor
    func testScenePartialPreservesCompletedCountAndCodeWithoutSceneOrCurveName() async throws {
        let secretName = "Private 场景"
        let store = DiagnosticStore(now: { 100 })
        let scene = SceneDefinition(name: secretName, noise: .mode(.transparency), gameMode: .enabled(true))
        var run = SceneExecutionState(scene: scene, source: "intent:\(UUID().uuidString)",
            sessionID: UUID(), generation: 1, acceptedAt: 100)
        run.install([ScenePlannedStep(action: .noise(.transparency)), ScenePlannedStep(action: .gameMode(true))])
        store.record(run)
        run.update(step: 0, phase: .confirmed, wasSent: true)
        run.update(step: 1, phase: .unconfirmed, wasSent: true, failure: .readbackTimeout)
        run.finish(failure: .readbackTimeout)
        store.record(run)
        let last = try XCTUnwrap(store.snapshot().events.last)
        XCTAssertEqual(last.feature, .scene)
        XCTAssertEqual(last.stage, .terminal)
        XCTAssertEqual(last.source, .intent)
        XCTAssertEqual(last.resultCode, .readbackTimeout)
        XCTAssertEqual(last.executionResult, .partial)
        XCTAssertEqual(last.completedCount, 1)
        XCTAssertEqual(last.totalCount, 2)
        let preview = try await DiagnosticExporter().prepare(store.snapshot())
        XCTAssertFalse(preview.json.contains(secretName))
        XCTAssertFalse(preview.json.contains(scene.id.uuidString))
    }

    @MainActor
    func testSaveRequiresPreviewAndCancelDoesNotWrite() async {
        let client = ExportClient(), destination = Destination()
        let coordinator = DiagnosticCoordinator(store: DiagnosticStore(now: { 0 }), exporter: client, destination: destination)
        await coordinator.savePreview()
        XCTAssertEqual(destination.calls, 0)
        await coordinator.preparePreview()
        XCTAssertEqual(coordinator.phase, .preview)
        await coordinator.savePreview()
        XCTAssertEqual(coordinator.phase, .cancelled)
        let writes = await client.writes()
        XCTAssertTrue(writes.isEmpty)
        XCTAssertNotNil(coordinator.preview)
    }

    @MainActor
    func testSaveUsesFrozenPreviewDespiteLaterEventsAndFailureDoesNotClaimSuccess() async throws {
        let client = ExportClient()
        let destination = Destination(URL(fileURLWithPath: "/isolated/fake/diagnostics.json"))
        let store = DiagnosticStore(now: { 0 })
        let coordinator = DiagnosticCoordinator(store: store, exporter: client, destination: destination)
        await coordinator.preparePreview()
        let original = try XCTUnwrap(coordinator.preview)
        store.append(feature: .noise, stage: .terminal, result: .sendFailed, source: .panel, request: UUID())
        await coordinator.savePreview()
        XCTAssertEqual(coordinator.phase, .saved)
        let writes = await client.writes()
        XCTAssertEqual(writes, [original.data])
        await client.setFailSave()
        await coordinator.savePreview()
        XCTAssertEqual(coordinator.phase, .failed)
        XCTAssertEqual(coordinator.preview, original)
    }

    @MainActor
    func testBusyPreviewRefusesDuplicateAndCancellationTerminatesWithoutPreview() async {
        let client = BlockingExportClient()
        let coordinator = DiagnosticCoordinator(store: DiagnosticStore(now: { 0 }), exporter: client, destination: Destination())
        let task = Task { await coordinator.preparePreview() }
        await client.waitUntilStarted()
        XCTAssertEqual(coordinator.phase, .preparing)
        await coordinator.preparePreview()
        await coordinator.savePreview()
        coordinator.dismissPreview()
        XCTAssertEqual(coordinator.phase, .preparing)
        task.cancel()
        await client.release()
        await task.value
        XCTAssertEqual(coordinator.phase, .cancelled)
        XCTAssertNil(coordinator.preview)
        let count = await client.count()
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testRealClientWritesExactPreviewOnlyInsideTemporaryDirectoryAndSaveFailureIsSanitized() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = DiagnosticExporter()
        let preview = try await client.prepare(DiagnosticStore(now: { 0 }).snapshot())
        let url = directory.appendingPathComponent("diagnostics.json")
        try await client.save(preview, to: url)
        XCTAssertEqual(try Data(contentsOf: url), preview.data)
        do {
            try await client.save(preview, to: directory.appendingPathComponent("absent-parent/file.json"))
            XCTFail("Expected save failure")
        } catch DiagnosticExportError.saveFailed {} catch { XCTFail("Wrong failure type") }
    }
}
