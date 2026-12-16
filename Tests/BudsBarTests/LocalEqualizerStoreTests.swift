@testable import BudsCore
import XCTest
@testable import BudsBar

/// Shared fixtures always isolate BOTH legacy defaults and the new file library.
final class LibraryTestFixture {
    let suite = "LibraryTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let directory: URL
    var primary: URL { directory.appendingPathComponent("library.json") }
    var backup: URL { directory.appendingPathComponent("library.backup.json") }

    init() throws {
        defaults = UserDefaults(suiteName: suite)!
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
    func store(fault: (@Sendable (LibraryWriteStage) throws -> Void)? = nil) -> LocalEqualizerStore {
        LocalEqualizerStore(suiteName: suite, directory: directory, fault: fault)
    }
    func seedLegacy(id: UUID = UUID(), name: String = "旧方案") throws -> UUID {
        let record: [String: Any] = ["id": id.uuidString, "name": name, "gains": [-6,-4,-2,0,2,4,6,1,0,-1]]
        defaults.set(try JSONSerialization.data(withJSONObject: [record]), forKey: LocalEqualizerStore.storageKey)
        return id
    }
}

func expectLibraryError(_ expected: LocalEqualizerStore.StoreError? = nil,
                        file: StaticString = #filePath, line: UInt = #line,
                        _ operation: () async throws -> Void) async {
    do {
        try await operation()
        XCTFail("Expected library operation to fail", file: file, line: line)
    } catch {
        if let expected { XCTAssertEqual(error as? LocalEqualizerStore.StoreError, expected, file: file, line: line) }
    }
}

final class LocalEqualizerStoreTests: XCTestCase {
    func testUpdateRenameDuplicateAndDeleteKeepStableIdentity() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        let first = try await store.save(.newCurve(name: "听歌"))
        let curve = CustomEqualizer.newCurve(name: "听歌 2").replacingGains([-6,-4,-2,0,2,4,6,1,0,-1])!
        let updated = try await store.update(id: first.id, curve: curve, expectedRevision: first.revision)
        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(updated.revision, 2)
        let renamed = try await store.rename(id: first.id, name: "通勤", expectedRevision: 2)
        XCTAssertEqual(renamed.revision, 3)
        XCTAssertEqual(renamed.gains, updated.gains)
        let copy = try await store.duplicate(id: first.id)
        XCTAssertNotEqual(copy.id, first.id)
        XCTAssertEqual(copy.revision, 1)
        XCTAssertEqual(copy.gains, updated.gains)
        let reopened = fixture.store()
        let values = try await reopened.load()
        XCTAssertEqual(values, [renamed, copy])
        try await store.delete(id: first.id)
        let remaining = try await store.load()
        XCTAssertEqual(remaining, [copy])
        let reread = try await reopened.reload()
        XCTAssertEqual(reread.library.schemes, [copy])
    }

    func testSavedDeviceCurveHasOnlyContentAndRestoresUnselectedDraft() async throws {
        let fixture = try LibraryTestFixture()
        let bytes: [UInt8] = [0,1,1,250,6,42,1,65,10]
            + CustomEqualizer.bandFrequencies.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8), 2] }
        let device = try XCTUnwrap(CustomEqualizer.decode(bytes))
        let saved = try await fixture.store().save(device)
        let draft = try XCTUnwrap(saved.draft)
        XCTAssertEqual(device.id, 42)
        XCTAssertTrue(device.isSelected)
        XCTAssertEqual(draft.id, 0)
        XCTAssertFalse(draft.isSelected)
        XCTAssertEqual(draft.gains, device.gains)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["id", "name", "frequenciesHz", "gainsDb", "revision"]))
    }

    func testEQAndSceneWritesShareOwnerAndSnapshotsSurviveSourceEditsAndDeletion() async throws {
        let fixture = try LibraryTestFixture()
        let eq = fixture.store()
        let scenes = SceneStore(libraryStore: eq)
        let source = try await eq.save(.newCurve(name: "听歌"))
        var scene = SceneDefinition(name: "通勤", icon: "tram", order: 3, isFavorite: true,
                                    noise: .ancLevel(.max), eq: .customSnapshot(source.snapshot), gameMode: .enabled(false))
        scene = try await scenes.save(scene)
        let renamed = try await eq.rename(id: source.id, name: "新版听歌")
        let afterRename = try await scenes.load()
        XCTAssertEqual(afterRename, [scene])
        XCTAssertEqual(SceneStore.sourceStatus(source.snapshot, schemes: [renamed]), .updateAvailable)
        let refreshed = try await scenes.updateSnapshot(sceneID: scene.id, expectedRevision: scene.revision)
        XCTAssertEqual(refreshed.revision, 2)
        XCTAssertEqual(refreshed.eq, .customSnapshot(renamed.snapshot))
        try await eq.delete(id: source.id)
        let afterDelete = try await scenes.load()
        XCTAssertEqual(afterDelete, [refreshed])
        XCTAssertEqual(SceneStore.sourceStatus(renamed.snapshot, schemes: []), .deleted)
        let newEQ = try await eq.save(.newCurve(name: "游戏"))
        let newScene = SceneDefinition(name: "游戏", gameMode: .enabled(true))
        async let sceneWrite = scenes.save(newScene)
        async let eqWrite = eq.rename(id: newEQ.id, name: "游戏 2")
        let other = try await sceneWrite
        let lastEQ = try await eqWrite
        let reopened = try await fixture.store().snapshot()
        XCTAssertEqual(reopened.library.scenes, [refreshed, other])
        XCTAssertEqual(reopened.library.schemes, [lastEQ])
    }

    func testDefaultFacadesShareTheUniqueWriterWithoutOpeningRealLibrary() {
        let first = LocalEqualizerStore()
        let second = LocalEqualizerStore()
        let scenes = SceneStore()
        XCTAssertTrue(first.writer === second.writer)
        XCTAssertTrue(first.writer === scenes.libraryStore.writer)
        // No snapshot/load/save here: constructing a facade performs no data I/O.
    }

    func testStaleLocalEditsAndImportPreviewCannotOverwriteCurrentLibrary() async throws {
        let fixture = try LibraryTestFixture()
        let eq = fixture.store()
        let original = try await eq.save(.newCurve(name: "原稿"))
        let preview = try await eq.snapshot()
        let renamed = try await eq.rename(id: original.id, name: "新稿", expectedRevision: original.revision)
        await expectLibraryError(.staleRevision) {
            _ = try await eq.update(id: original.id, curve: .newCurve(name: "旧稿"), expectedRevision: original.revision)
        }
        await expectLibraryError(.staleRevision) {
            _ = try await eq.bulkImport([original.snapshot], expectedLibraryRevision: preview.library.revision)
        }
        let after = try await eq.load()
        XCTAssertEqual(after, [renamed])
    }

    func testBulkImportIsOneAtomicPureContentSaveAndAllocatesNewIDs() async throws {
        let fixture = try LibraryTestFixture()
        let eq = fixture.store()
        let original = try await eq.save(.newCurve(name: "已有"))
        let scenes = SceneStore(libraryStore: eq)
        let scene = try await scenes.save(SceneDefinition(name: "听歌", eq: .customSnapshot(original.snapshot)))
        let before = try await eq.snapshot()
        let contents = [original.snapshot, SceneEQSnapshot(name: "新方案", gainsDb: Array(repeating: 1, count: 10))]
        let imports = try await eq.bulkImport(contents, expectedLibraryRevision: before.library.revision)
        XCTAssertEqual(imports.count, 2)
        XCTAssertFalse(imports.contains { $0.id == original.id })
        XCTAssertEqual(Set(imports.map(\.id)).count, 2)
        XCTAssertTrue(imports.allSatisfy { $0.revision == 1 && $0.draft?.id == 0 })
        let after = try await eq.snapshot()
        XCTAssertEqual(after.library.revision, before.library.revision + 1)
        XCTAssertEqual(after.library.scenes, [scene])
        let invalid = SceneEQSnapshot(name: "坏方案", gainsDb: [7])
        let bytes = try Data(contentsOf: fixture.primary)
        await expectLibraryError(.invalidCurve) {
            _ = try await eq.bulkImport([contents[0], invalid], expectedLibraryRevision: after.library.revision)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.primary), bytes)
    }

    func testNameByteBoundariesAndInvalidSceneSaveAreRejectedWithoutWriting() async throws {
        let fixture = try LibraryTestFixture()
        let eq = fixture.store()
        let saved = try await eq.save(.newCurve(name: String(repeating: "a", count: 212)))
        let before = try Data(contentsOf: fixture.primary)
        await expectLibraryError(.invalidCurve) { _ = try await eq.save(.newCurve(name: String(repeating: "a", count: 213))) }
        await expectLibraryError(.invalidCurve) { _ = try await eq.save(.newCurve(name: String(repeating: "中", count: 71))) }
        await expectLibraryError(.invalidStorage) { _ = try await SceneStore(libraryStore: eq).save(SceneDefinition(name: "全部保持")) }
        let values = try await eq.load()
        XCTAssertEqual(values, [saved])
        XCTAssertEqual(try Data(contentsOf: fixture.primary), before)
    }

    func testFullSceneModelRoundTripsWithoutActiveOrRunState() throws {
        let snapshot = SceneEQSnapshot(sourceSchemeID: UUID(), sourceRevision: 4, name: "听歌", gainsDb: Array(repeating: 2, count: 10))
        for noise in [SceneNoiseTarget.keep, .mode(.off), .mode(.transparency), .mode(.noiseCancellation), .ancLevel(.smart), .ancLevel(.max)] {
            for eq in [SceneEQTarget.keep, .preset(.bass), .customSnapshot(snapshot)] {
                let scene = SceneDefinition(name: "完整场景", icon: "gamecontroller", order: 2,
                                            isFavorite: true, revision: 3, noise: noise, eq: eq, gameMode: .enabled(true))
                let data = try JSONEncoder().encode(scene)
                XCTAssertEqual(try JSONDecoder().decode(SceneDefinition.self, from: data), scene)
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertEqual(Set(object.keys), Set(["id","name","icon","order","isFavorite","profile","revision","noise","eq","gameMode"]))
            }
        }
    }

    func testCreationUIWaitsForTerminalActivationAndRetainsCreatedCurveOnFailure() throws {
        let created = CustomEqualizer(name: "新曲线", frequencies: CustomEqualizer.bandFrequencies,
                                      gains: Array(repeating: 1, count: 10), prefix: [0,250,6,42])
        var receipt = CommandReceipt(requestID: UUID(), sessionID: UUID(), generation: 1, feature: .equalizer)
        receipt.stage = .sent
        receipt.createdCurve = created
        receipt.executionResult = .confirmed
        XCTAssertNil(EQEditorDesign.creationFeedback(receipt, curves: [created]),
                     "First-stage create confirmation must leave UI waiting")

        receipt.stage = .terminal
        receipt.result = .unconfirmed
        receipt.errorCode = .readbackTimeout
        let partial = try XCTUnwrap(EQEditorDesign.creationFeedback(receipt, curves: [created]))
        XCTAssertEqual(partial.curve, created)
        XCTAssertTrue(partial.message.contains("曲线已新增"))
        XCTAssertTrue(partial.message.contains("启用未确认"))
        XCTAssertFalse(partial.message.contains("已新增并启用"))

        receipt.result = .confirmed
        receipt.errorCode = nil
        let createOnly = try XCTUnwrap(EQEditorDesign.creationFeedback(receipt, curves: [created]))
        XCTAssertFalse(createOnly.message.contains("已新增并启用"), "Confirmed alone does not prove activation")

        receipt.activationConfirmed = true
        let selected = created.selecting(true)
        let completed = try XCTUnwrap(EQEditorDesign.creationFeedback(receipt, curves: [selected]))
        XCTAssertEqual(completed.curve, selected, "Use final readback, not first-stage unselected content")
        XCTAssertTrue(completed.message.contains("已新增并启用"))
    }

    func testDiscardChoosesLatestEarbudBaselineRatherThanSavedLocalContent() throws {
        let original = CustomEqualizer(name: "耳机方案", frequencies: CustomEqualizer.bandFrequencies,
                                       gains: Array(repeating: 0, count: 10), prefix: [1,250,6,7])
        let local = LocalEqualizerScheme(name: original.name, gainsDb: [1,0,0,0,0,0,0,0,0,0])
        let latest = try XCTUnwrap(original.replacingGains([0,2,0,0,0,0,0,0,0,0]))
        let chosen = try XCTUnwrap(EQEditorDesign.discardBaseline(currentID: original.id, curves: [latest]))
        XCTAssertEqual(chosen, latest)
        XCTAssertNotEqual(chosen.gains, local.gains)
        XCTAssertEqual(EQEditorDesign.discardBaseline(currentID: 99, curves: [latest]), latest)
        XCTAssertNil(EQEditorDesign.discardBaseline(currentID: original.id, curves: []))

    }
}

final class LocalEQDeletionTests: XCTestCase {
    func testBatchKeepsSameNameSurvivorAndSceneSnapshotInOneRevision() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        let first = try await store.save(.newCurve(name: "听歌"))
        let survivor = try await store.duplicate(id: first.id)
        let other = try await store.save(.newCurve(name: "通勤"))
        let scene = try await SceneStore(libraryStore: store).save(
            SceneDefinition(name: "地铁", eq: .customSnapshot(first.snapshot)))
        let before = try await store.snapshot()
        let plan = LocalEQDeletion(ids: [first.id, other.id], library: before.library)
        XCTAssertTrue(plan.message.contains(scene.name))
        try await store.delete(plan)
        let after = try await store.reload()
        XCTAssertEqual(after.library.revision, before.library.revision + 1)
        XCTAssertEqual(after.library.schemes, [survivor])
        XCTAssertEqual(after.library.scenes, [scene])
    }

    func testEmptyOrMissingIDCannotPartiallyDelete() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        let first = try await store.save(.newCurve(name: "听歌"))
        let before = try await store.snapshot()
        let invalidSelections: [Set<UUID>] = [[], [first.id, UUID()]]
        for ids in invalidSelections {
            await expectLibraryError(.notFound) {
                try await store.delete(LocalEQDeletion(ids: ids, library: before.library))
            }
        }
        let after = try await store.reload()
        XCTAssertEqual(after, before)
    }

    func testSceneAddedAfterConfirmationInvalidatesWholeBatch() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        let first = try await store.save(.newCurve(name: "听歌"))
        let other = try await store.duplicate(id: first.id)
        let before = try await store.snapshot()
        let plan = LocalEQDeletion(ids: [first.id, other.id], library: before.library)
        let external = fixture.store()
        _ = try await SceneStore(libraryStore: external).save(
            SceneDefinition(name: "新引用", eq: .customSnapshot(other.snapshot)))
        let expected = try await external.snapshot()
        await expectLibraryError(.staleRevision) { try await store.delete(plan) }
        let after = try await store.reload()
        XCTAssertEqual(after, expected)
    }

    func testRemovingSaveAssociationKeepsDraftAndRestoresDeparturePrompt() {
        var editor = EQDraftCoordinator()
        editor.startLocal(.newCurve(name: "通勤"), alreadySaved: true)
        let draft = editor.draft
        XCTAssertFalse(editor.needsDepartureDecision)
        editor.forgetLocalSave()
        XCTAssertEqual(editor.draft, draft)
        XCTAssertTrue(editor.needsDepartureDecision)
    }
}
