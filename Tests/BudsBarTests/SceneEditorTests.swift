import AppKit
import SwiftUI
import Synchronization
import XCTest
@testable import BudsCore
@testable import BudsBar

final class SceneEditorTests: XCTestCase {
    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        var packets: [[UInt8]] = []
        func open() { isOpen = true; eventHandler?(.opened) }
        func close() { isOpen = false; eventHandler?(.closed) }
        func send(_ bytes: [UInt8]) -> Bool { packets.append(bytes); return isOpen }
        var writes: [[UInt8]] {
            packets.filter { $0.count > 5 && $0[5] == 4 && [UInt8(4), 6, 3, 0x18].contains($0[4]) }
        }
        func reportDeepNoise() {
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 4, 2, sequence: 90, payload: [3, 1, 1, 0x10, 0])))
        }
        func respondCurves(_ curves: [CustomEqualizer]) throws {
            let query = try XCTUnwrap(packets.last)
            guard query.count > 6, Array(query[4...5]) == [0x22, 1] else {
                XCTFail("Expected the real full-list query, after queue pacing")
                throw CocoaError(.coderInvalidValue)
            }
            let payload: [UInt8] = [0, UInt8(curves.count)] + curves.flatMap {
                [$0.prefix[0]] + Array($0.writePayload!.dropFirst())
            }
            eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 0x22, 0x81,
                sequence: query[6], payload: payload)))
        }
    }

    @MainActor
    private final class Harness {
        let suite = "SceneEditorTests.\(UUID().uuidString)"
        let directory: URL
        let defaults: UserDefaults
        let library: LocalEqualizerStore
        let clock = TestClock()
        let transport = Transport()
        let session: EarbudsSession?
        let service: BudsCommandService
        let coordinator: SceneCoordinator
        let model: SceneEditorModel

        init(connected: Bool = false, fault: (@Sendable (LibraryWriteStage) throws -> Void)? = nil) {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
            defaults = UserDefaults(suiteName: suite)!
            library = LocalEqualizerStore(suiteName: suite, directory: directory, fault: fault)
            if connected {
                session = EarbudsSession(profile: .encoAir5Pro, transport: transport,
                    now: { [clock] in clock.now }, scheduler: clock.schedule)
                session?.open()
                clock.advance(by: 12)
            } else { session = nil }
            service = BudsCommandService(session: session, targetDeviceID: connected ? "fixture-device" : nil,
                now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
            coordinator = SceneCoordinator(service: service, store: SceneStore(libraryStore: library),
                profile: { .encoAir5Pro }, now: { [clock] in clock.now }, schedule: { [clock] delay, work in
                    clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
                })
            model = SceneEditorModel(coordinator: coordinator, library: library,
                                     deviceWriteBusy: { [service] in service.isWriteBusy })
        }
        func cleanUp() {
            coordinator.shutdown()
            service.bind(session: nil, targetDeviceID: nil)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @MainActor
    func testTemplatesAreUnsavedAndNeverExecuteMusicRequiresExplicitEQ() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        XCTAssertNil(h.model.draft)
        XCTAssertEqual(h.coordinator.scenes, [])
        for template in SceneEditorTemplate.allCases {
            let editor = SceneEditorModel(coordinator: h.coordinator, library: h.library,
                                          deviceWriteBusy: { h.service.isWriteBusy })
            editor.request(.new(template))
            XCTAssertNil(editor.baseline)
            XCTAssertTrue(editor.isDirty)
            XCTAssertEqual(h.coordinator.scenes, [])
            XCTAssertEqual(h.transport.writes.count, 0)
            if template == .music {
                XCTAssertFalse(editor.canSave)
                XCTAssertNotNil(editor.validationMessage)
                editor.draft?.eq = .preset(.bass)
                XCTAssertTrue(editor.canSave)
            } else { XCTAssertTrue(editor.canSave) }
        }
    }

    @MainActor
    func testOfflineLocalSaveDoesNotQueueApplicationAndBlankCannotSave() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(nil))
        XCTAssertFalse(h.model.canSave)
        h.model.draft?.name = "保持"
        XCTAssertFalse(h.model.canSave, "All-keep remains invalid")
        h.model.draft?.noise = .ancLevel(.max)
        XCTAssertTrue(h.model.canSave)
        XCTAssertFalse(h.model.canApply)
        let rejected = await h.model.save(apply: true)
        XCTAssertFalse(rejected)
        XCTAssertEqual(h.coordinator.scenes.count, 0)
        let saved = await h.model.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(h.coordinator.scenes.count, 1)
        XCTAssertEqual(h.model.message, "已保存到 Mac。")
        XCTAssertFalse(h.model.isDirty)
        XCTAssertEqual(h.service.activeRequestCount, 0)
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testUnsavedSwitchSupportsContinueDiscardAndSaveBeforeNavigation() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        _ = await h.model.save()
        let originalID = try XCTUnwrap(h.model.draft?.id)
        let other = try await h.coordinator.save(SceneEditorTemplate.conversation.make(order: 1))
        h.model.draft?.name = "改名草稿"
        h.model.request(.scene(other.id))
        XCTAssertEqual(h.model.pendingDestination, .scene(other.id))
        await h.model.resolveUnsaved(.keepEditing)
        XCTAssertEqual(h.model.draft?.id, originalID)
        XCTAssertEqual(h.model.draft?.name, "改名草稿")
        h.model.request(.scene(other.id))
        await h.model.resolveUnsaved(.discard)
        XCTAssertEqual(h.model.draft?.id, other.id)
        XCTAssertEqual(h.coordinator.scenes.first(where: { $0.id == originalID })?.name, "专注")
        h.model.draft?.name = "已保存的交流"
        h.model.request(.scene(originalID))
        await h.model.resolveUnsaved(.save)
        XCTAssertEqual(h.model.draft?.id, originalID)
        XCTAssertEqual(h.coordinator.scenes.first(where: { $0.id == other.id })?.name, "已保存的交流")
        XCTAssertNil(h.model.pendingDestination)
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testEscapeAndSaveShortcutResolveCloseWithoutLosingDirtyDraft() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        var closeCount = 0
        h.model.closeWindow = { closeCount += 1 }
        h.model.escape()
        XCTAssertEqual(h.model.pendingDestination, .close)
        XCTAssertEqual(closeCount, 0)
        h.model.escape()
        XCTAssertNil(h.model.pendingDestination)
        XCTAssertTrue(h.model.isDirty)
        h.model.request(.close)
        await h.model.saveShortcut()
        XCTAssertEqual(closeCount, 1)
        XCTAssertFalse(h.model.isDirty)
        XCTAssertEqual(h.coordinator.scenes.count, 1)
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testContinuingDuringActualAsyncSaveWithdrawsThePendingClose() async throws {
        for useEscape in [false, true] {
            let duringWrite = Mutex<(@MainActor @Sendable () async -> Void)?>(nil)
            let h = Harness(fault: { stage in
                guard stage == .temporaryWritten, let action = duringWrite.withLock({ $0 }) else { return }
                // Pause only the isolated file actor, giving the user action a
                // deterministic suspension point before the real commit completes.
                let resumed = DispatchSemaphore(value: 0)
                Task { @MainActor in await action(); resumed.signal() }
                guard resumed.wait(timeout: .now() + 3) == .success else {
                    throw CocoaError(.fileWriteUnknown)
                }
            })
            defer { duringWrite.withLock { $0 = nil }; h.cleanUp() }
            await h.model.load()
            h.model.request(.new(.focus))
            let initialSave = await h.model.save()
            XCTAssertTrue(initialSave)
            h.model.draft?.name = "保存中继续编辑"
            var closes = 0
            h.model.closeWindow = { closes += 1 }
            h.model.request(.close)
            let action: @MainActor @Sendable () async -> Void = {
                XCTAssertTrue(h.model.localBusy)
                if useEscape { h.model.escape() }
                else { await h.model.resolveUnsaved(.keepEditing) }
                XCTAssertNil(h.model.pendingDestination)
            }
            duringWrite.withLock { $0 = action }
            await h.model.resolveUnsaved(.save)
            duringWrite.withLock { $0 = nil }
            XCTAssertNil(h.model.error, "The actual save must complete, rather than fail the paused fixture")
            XCTAssertEqual(closes, 0, "A completed save must not revive the withdrawn close request")
            XCTAssertNil(h.model.pendingDestination)
            XCTAssertEqual(h.model.draft?.name, "保存中继续编辑")
            XCTAssertEqual(h.coordinator.scenes.first?.name, "保存中继续编辑")
            XCTAssertFalse(h.model.isDirty)
            XCTAssertEqual(h.transport.writes.count, 0)
        }
    }

    @MainActor
    func testNewDraftEditsReplaceHistoricalSaveFeedbackUntilSavedAgain() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        let saved = await h.model.save()
        XCTAssertTrue(saved)
        let savedFeedback = try XCTUnwrap(h.model.localFeedback)
        XCTAssertEqual(savedFeedback, h.model.message)
        let baseline = try XCTUnwrap(h.model.baseline)
        h.model.draft?.name = "尚未保存的名称"
        h.model.draft?.eq = .preset(.bass)
        XCTAssertTrue(h.model.isDirty)
        XCTAssertNil(h.model.error)
        XCTAssertNil(h.model.validationMessage)
        XCTAssertNotEqual(h.model.localFeedback, savedFeedback, "The footer consumes current draft feedback, not the previous success")
        XCTAssertEqual(h.model.message, savedFeedback, "History may remain stored without masquerading as current draft success")
        XCTAssertEqual(h.model.baseline, baseline)
        XCTAssertEqual(h.coordinator.scenes.first, baseline)
        let savedAgain = await h.model.save()
        XCTAssertTrue(savedAgain)
        XCTAssertFalse(h.model.isDirty)
        XCTAssertEqual(h.model.localFeedback, h.model.message)
        XCTAssertEqual(h.coordinator.scenes.first?.eq, .preset(.bass))
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testRejectedRecoveryDoesNotMakeALaterNormalReadActivateACurve() async throws {
        let h = Harness(connected: true)
        defer { h.cleanUp() }
        let scheme = try await h.library.save(.newCurve(name: "恢复曲线"))
        await h.model.load()
        h.model.request(.new(.music))
        h.model.chooseScheme(scheme.id)
        h.model.prepareEQ()
        try h.transport.respondCurves([])
        h.model.preparationChanged()
        h.clock.advance(by: 0.2)
        h.model.createEQ()
        try h.transport.respondCurves([])
        h.clock.advance(by: 0.4)
        let created = CustomEqualizer(name: scheme.name, frequencies: scheme.frequenciesHz,
            gains: scheme.gainsDb, prefix: [0, 250, 6, 9])
        try h.transport.respondCurves([created])
        h.model.preparationChanged()
        h.clock.advance(by: 0.4)
        try h.transport.respondCurves([created]) // Created, but activation never matches selected.
        let session = try XCTUnwrap(h.session)
        let deadline = try XCTUnwrap(session.state.operations[.equalizer]?.deadline)
        h.clock.advance(by: deadline - h.clock.now)
        h.model.preparationChanged()
        XCTAssertEqual(h.model.createdCurve, created)
        XCTAssertFalse(h.model.customEQReady)
        XCTAssertEqual(h.coordinator.bindingPreparation, .failed(.differentState))
        let originalName = try XCTUnwrap(h.model.draft?.name)
        h.model.draft?.name = ""
        h.model.retryCreatedActivation() // Invalid draft: cannot start this recovery read.
        let writes = h.transport.writes.count
        h.model.draft?.name = originalName
        h.clock.advance(by: 0.2)
        h.model.prepareEQ() // Read-only discovery must not inherit that rejected intent.
        try h.transport.respondCurves([created])
        h.model.preparationChanged()
        XCTAssertEqual(h.coordinator.bindingPreparation, .candidates([created]))
        h.clock.advance(by: 15)
        XCTAssertEqual(h.transport.writes.count, writes)
        XCTAssertFalse(h.model.customEQReady)
        XCTAssertEqual(h.model.createdCurve, created)
        XCTAssertEqual(h.service.activeRequestCount, 0)
        // An explicit, valid recovery still activates the existing assigned ID.
        h.model.retryCreatedActivation()
        try h.transport.respondCurves([created])
        h.model.preparationChanged()
        h.clock.advance(by: 0.2)
        try h.transport.respondCurves([created])
        h.clock.advance(by: 0.4)
        try h.transport.respondCurves([created.selecting(true)])
        h.model.preparationChanged()
        XCTAssertTrue(h.model.customEQReady)
        XCTAssertNil(h.model.createdCurve)
        XCTAssertEqual(h.transport.writes.count, writes + 1)
        XCTAssertEqual(h.transport.writes.last?[9], 2, "Recovery updates the existing curve; it never creates again")
    }

    @MainActor
    func testSaveConflictRetainsDraftAndPendingCloseInsteadOfReportingSuccess() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        _ = await h.model.save()
        let baseline = try XCTUnwrap(h.model.baseline)
        var external = baseline
        external.name = "另一窗口的名称"
        _ = try await h.coordinator.save(external, expectedRevision: baseline.revision)
        h.model.draft?.name = "我的草稿"
        var closeCount = 0
        h.model.closeWindow = { closeCount += 1 }
        h.model.request(.close)
        await h.model.resolveUnsaved(.save)
        XCTAssertEqual(closeCount, 0)
        XCTAssertEqual(h.model.pendingDestination, .close)
        XCTAssertEqual(h.model.draft?.name, "我的草稿")
        XCTAssertNotNil(h.model.error)
        XCTAssertTrue(h.model.isDirty)
        XCTAssertEqual(h.coordinator.scenes.first?.name, "另一窗口的名称")
    }

    @MainActor
    func testCopyFavoriteOrderAndDeleteAreLocalAndPreserveIdentityRules() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        _ = await h.model.save()
        let first = try XCTUnwrap(h.model.draft)
        h.model.draft?.name = "尚未保存的新名称"
        await h.model.setFavorite(first.id, true)
        XCTAssertTrue(h.model.isDirty, "List metadata changes must preserve the content draft")
        XCTAssertEqual(h.model.draft?.name, "尚未保存的新名称")
        XCTAssertTrue(h.model.draft?.isFavorite == true)
        _ = await h.model.save()
        h.model.request(.copy(first.id))
        let copy = try XCTUnwrap(h.model.draft)
        XCTAssertNotEqual(copy.id, first.id)
        XCTAssertEqual(copy.revision, 1)
        XCTAssertFalse(copy.isFavorite)
        XCTAssertNil(h.model.baseline)
        _ = await h.model.save()
        await h.model.move(copy.id, by: -1)
        XCTAssertEqual(h.model.scenes.map(\.id), [copy.id, first.id])
        XCTAssertEqual(h.model.scenes.map(\.order), [0, 1])
        h.model.request(.delete(copy.id))
        XCTAssertEqual(h.model.deleteCandidate, copy.id)
        h.model.escape()
        XCTAssertEqual(h.model.scenes.count, 2)
        h.model.request(.delete(copy.id))
        await h.model.deleteConfirmed()
        XCTAssertEqual(h.model.scenes.map(\.id), [first.id])
        XCTAssertEqual(h.model.draft?.id, first.id)
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testMetadataRevisionRebaseKeepsCleanCloseAndPreservesUnsavedTargets() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        let initialSave = await h.model.save()
        XCTAssertTrue(initialSave)
        let original = try XCTUnwrap(h.model.baseline)
        _ = try await h.coordinator.save(SceneEditorTemplate.game.make(order: 1))
        var closes = 0
        h.model.closeWindow = { closes += 1 }

        await h.model.setFavorite(original.id, true)
        XCTAssertEqual(h.model.draft?.revision, original.revision + 1)
        XCTAssertEqual(h.model.draft, h.model.baseline)
        XCTAssertFalse(h.model.isDirty, "Committed metadata alone must not create an unsaved draft")
        h.model.request(.close)
        XCTAssertNil(h.model.pendingDestination)
        XCTAssertEqual(closes, 1)

        h.model.draft?.name = "我的改名"
        h.model.draft?.noise = .mode(.transparency)
        h.model.draft?.eq = .preset(.bass)
        h.model.draft?.gameMode = .enabled(true)
        await h.model.move(original.id, by: 1)
        await h.model.setFavorite(original.id, false)
        XCTAssertEqual(h.model.draft?.revision, h.model.baseline?.revision)
        XCTAssertEqual(h.model.draft?.revision, original.revision + 3)
        XCTAssertTrue(h.model.isDirty)
        XCTAssertEqual(h.model.draft?.name, "我的改名")
        XCTAssertEqual(h.model.draft?.noise, .mode(.transparency))
        XCTAssertEqual(h.model.draft?.eq, .preset(.bass))
        XCTAssertEqual(h.model.draft?.gameMode, .enabled(true))
        XCTAssertEqual(h.model.baseline?.name, original.name)
        XCTAssertEqual(h.model.baseline?.noise, original.noise)

        h.model.request(.close)
        XCTAssertEqual(h.model.pendingDestination, .close)
        XCTAssertEqual(closes, 1)
        await h.model.resolveUnsaved(.save)
        XCTAssertEqual(closes, 2)
        XCTAssertNil(h.model.pendingDestination)
        XCTAssertFalse(h.model.isDirty)
        let stored = try XCTUnwrap(h.coordinator.scenes.first(where: { $0.id == original.id }))
        XCTAssertEqual(stored.revision, original.revision + 4)
        XCTAssertEqual(stored.name, "我的改名")
        XCTAssertEqual(stored.noise, .mode(.transparency))
        XCTAssertEqual(stored.eq, .preset(.bass))
        XCTAssertEqual(stored.gameMode, .enabled(true))
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testCustomSnapshotSavesOfflineSourceUpdateIsExplicitAndDeletionKeepsContent() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let scheme = try await h.library.save(CustomEqualizer.newCurve(name: "原方案"))
        await h.model.load()
        h.model.request(.new(.music))
        h.model.chooseScheme(scheme.id)
        XCTAssertTrue(h.model.canSave)
        XCTAssertFalse(h.model.customEQReady)
        XCTAssertFalse(h.model.canApply)
        _ = await h.model.save()
        let original = try XCTUnwrap(h.model.draft)
        let updatedCurve = try XCTUnwrap(scheme.draft?.renamed("新方案").replacingGains(Array(repeating: 1, count: 10)))
        _ = try await h.library.update(id: scheme.id, curve: updatedCurve, expectedRevision: scheme.revision)
        await h.model.load()
        XCTAssertEqual(h.model.sourceStatus, .updateAvailable)
        XCTAssertEqual(h.model.draft?.eq, original.eq, "A source edit must not silently mutate the snapshot")
        h.model.updateSourceSnapshot()
        XCTAssertTrue(h.model.isDirty)
        XCTAssertNotEqual(h.model.draft?.eq, original.eq)
        _ = await h.model.save()
        let updatedSnapshot = h.model.draft?.eq
        try await h.library.delete(id: scheme.id)
        await h.model.load()
        XCTAssertEqual(h.model.sourceStatus, .deleted)
        XCTAssertEqual(h.model.draft?.eq, updatedSnapshot)
        XCTAssertEqual(h.coordinator.scenes.first?.eq, updatedSnapshot)
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    @MainActor
    func testCloseAfterDiscardLeavesAppOwnedRunAlive() async throws {
        let h = Harness(connected: true)
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        h.model.draft?.gameMode = .keep
        _ = await h.model.save()
        let scene = try XCTUnwrap(h.model.draft)
        let run = h.coordinator.apply(scene, source: "scene-manager")
        XCTAssertTrue(h.coordinator.isRunning)
        h.model.draft?.name = "未保存的改名"
        var closeCount = 0
        h.model.closeWindow = { closeCount += 1 }
        h.model.request(.close)
        await h.model.resolveUnsaved(.discard)
        XCTAssertEqual(closeCount, 1)
        XCTAssertTrue(h.coordinator.isRunning)
        XCTAssertFalse(run.state.cancelRequested)
        h.transport.reportDeepNoise()
        XCTAssertEqual(run.state.phase, .completed)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testOrdinarySETBlocksDeviceWriteButLocalSaveRemainsAvailable() async throws {
        let h = Harness(connected: true)
        defer { h.cleanUp() }
        await h.model.load()
        h.model.request(.new(.focus))
        h.model.draft?.gameMode = .keep
        let ordinary = h.service.submit(.ancLevel(.max), source: "panel")
        XCTAssertNil(ordinary.receipt.result)
        XCTAssertTrue(h.model.deviceWriteBlocked)
        XCTAssertTrue(h.model.canSave)
        XCTAssertFalse(h.model.canApply)
        let applied = await h.model.save(apply: true)
        XCTAssertFalse(applied)
        let saved = await h.model.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(h.transport.writes.count, 1, "Editor must not submit another device write")
        h.transport.reportDeepNoise()
        XCTAssertEqual(ordinary.receipt.result, .confirmed)
        XCTAssertFalse(h.model.deviceWriteBlocked)
        XCTAssertTrue(h.model.canApply)
    }

    @MainActor
    func testReadonlyLibraryIsExplicitAndCannotSave() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        try FileManager.default.createDirectory(at: h.directory, withIntermediateDirectories: true)
        let bytes = Data("{\"schemaVersion\":2,\"revision\":1,\"schemes\":[],\"scenes\":[]}".utf8)
        let file = h.directory.appendingPathComponent("library.json")
        try bytes.write(to: file)
        await h.model.load()
        XCTAssertNotNil(h.model.readOnlyReason)
        h.model.request(.new(.focus))
        XCTAssertFalse(h.model.canSave)
        let saved = await h.model.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(h.transport.writes.count, 0)
    }

    func testPickerChoicesKeepOneNoiseAndOneGameTargetWithoutChangingCoreTypes() {
        XCTAssertEqual(SceneEditorNoiseChoice(target: .ancLevel(.max)), .max)
        XCTAssertEqual(SceneEditorNoiseChoice.max.target, .ancLevel(.max))
        XCTAssertEqual(SceneEditorNoiseChoice(target: .mode(.noiseCancellation)), .anc)
        XCTAssertEqual(SceneEditorNoiseChoice.anc.target, .mode(.noiseCancellation))
        XCTAssertEqual(SceneEditorNoiseChoice.keep.target, .keep)
        XCTAssertEqual(SceneEditorGameChoice(target: .enabled(false)), .off)
        XCTAssertEqual(SceneEditorGameChoice.on.target, .enabled(true))
        XCTAssertEqual(SceneEditorGameChoice.keep.target, .keep)
    }

    @MainActor
    func testNativeFrameContainsTitlebarAndMinimumYieldToSmallVisibleScreen() async {
        _ = NSApplication.shared
        let panel = SceneEditorPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: SceneEditorPanelController.styleMask, backing: .buffered, defer: true)
        let desktop = NSRect(x: -900, y: 80, width: 1280, height: 800)
        SceneEditorPanelController.fit(panel, to: desktop, useInitialSize: true)
        XCTAssertEqual(panel.contentRect(forFrameRect: panel.frame).size, NSSize(width: 720, height: 520))
        XCTAssertEqual(panel.contentMinSize, NSSize(width: 640, height: 440))
        XCTAssertTrue(desktop.contains(panel.frame), "The whole native frame, including titlebar, must fit")
        let small = NSRect(x: 100, y: 100, width: 520, height: 360)
        SceneEditorPanelController.fit(panel, to: small, useInitialSize: false)
        XCTAssertTrue(small.contains(panel.frame))
        XCTAssertLessThanOrEqual(panel.contentMinSize.height, panel.contentRect(forFrameRect: panel.frame).height)
        XCTAssertLessThanOrEqual(panel.contentMinSize.width, panel.contentRect(forFrameRect: panel.frame).width)
        XCTAssertGreaterThan(panel.frame.height, panel.contentRect(forFrameRect: panel.frame).height)
        panel.close()
    }

    @MainActor
    func testNativeHostDoesNotResizeWindowWhenContentChanges() async {
        _ = NSApplication.shared
        let host = SceneEditorPanelController.makeHost(rootView: Text("正常"))
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: SceneEditorPanelController.styleMask, backing: .buffered, defer: true)
        panel.contentViewController = host
        let frame = panel.frame
        host.rootView = Text(String(repeating: "等待或错误详情\n", count: 80))
        XCTAssertTrue(host.sizingOptions.isEmpty)
        XCTAssertEqual(panel.frame, frame)
        XCTAssertFalse(panel.styleMask.contains(.nonactivatingPanel), "Management must support key focus")
        panel.close()
    }

    @MainActor
    func testNativeCommandSAndEscapeRouteThroughEditorActions() async throws {
        _ = NSApplication.shared
        let panel = SceneEditorPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: SceneEditorPanelController.styleMask, backing: .buffered, defer: true)
        var saves = 0
        var escapes = 0
        panel.saveCommand = { saves += 1 }
        panel.escapeCommand = { escapes += 1 }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "s",
            charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        XCTAssertTrue(panel.performKeyEquivalent(with: event))
        panel.cancelOperation(nil)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(escapes, 1)
        panel.close()
    }
}
