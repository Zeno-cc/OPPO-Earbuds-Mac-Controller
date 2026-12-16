import BudsCore
import XCTest
@testable import BudsBar

final class LibraryMigrationTests: XCTestCase {
    private enum Interrupted: Error { case injected }

    func testActualLegacyArrayMigratesOnceWithContentAndIdentityIntact() async throws {
        let fixture = try LibraryTestFixture()
        let id = try fixture.seedLegacy()
        let oldData = fixture.defaults.data(forKey: LocalEqualizerStore.storageKey)
        let first = try await fixture.store().snapshot()
        XCTAssertFalse(first.isReadOnly)
        XCTAssertEqual(first.library.schemaVersion, 1)
        XCTAssertEqual(first.library.schemes.count, 1)
        XCTAssertEqual(first.library.schemes[0].id, id)
        XCTAssertEqual(first.library.schemes[0].name, "旧方案")
        XCTAssertEqual(first.library.schemes[0].revision, 1)
        XCTAssertEqual(first.library.schemes[0].frequenciesHz, CustomEqualizer.bandFrequencies)
        XCTAssertEqual(first.library.schemes[0].gainsDb, [-6,-4,-2,0,2,4,6,1,0,-1])
        XCTAssertEqual(fixture.defaults.data(forKey: LocalEqualizerStore.storageKey), oldData)
        XCTAssertTrue(fixture.defaults.bool(forKey: LocalEqualizerStore.migrationKey))
        let data = try Data(contentsOf: fixture.primary)
        for _ in 0..<3 {
            let next = try await fixture.store().snapshot()
            XCTAssertEqual(next.library, first.library)
            XCTAssertEqual(try Data(contentsOf: fixture.primary), data)
        }
        // Simulate 1.6 changing the old key after rollback. New library still wins.
        _ = try fixture.seedLegacy(name: "旧版后来修改")
        let upgraded = try await fixture.store().snapshot()
        XCTAssertEqual(upgraded.library, first.library)
    }

    func testEveryMigrationWriteStageCanRestartWithoutDuplicateRecords() async throws {
        // No primary exists during migration, so backupPreserved belongs to later writes.
        let stages: [LibraryWriteStage] = [.legacyValidated, .temporaryWritten, .temporaryVerified,
                                          .committed, .rereadVerified, .migrationMarked]
        for stage in stages {
            let fixture = try LibraryTestFixture()
            let id = try fixture.seedLegacy()
            let original = fixture.defaults.data(forKey: LocalEqualizerStore.storageKey)
            let interrupted = fixture.store { if $0 == stage { throw Interrupted.injected } }
            let failed = try await interrupted.snapshot()
            XCTAssertTrue(failed.isReadOnly, "stage \(stage)")
            await expectLibraryError { _ = try await interrupted.save(.newCurve(name: "不能在失败后追加")) }
            XCTAssertEqual(fixture.defaults.data(forKey: LocalEqualizerStore.storageKey), original)
            if FileManager.default.fileExists(atPath: fixture.primary.path) {
                XCTAssertEqual(try LibraryMigration.decode(Data(contentsOf: fixture.primary)).schemes.map(\.id), [id])
            } else {
                XCTAssertEqual(try LibraryMigration.convert(original).schemes.map(\.id), [id])
            }
            for _ in 0..<2 {
                let reopened = try await fixture.store().snapshot()
                XCTAssertFalse(reopened.isReadOnly)
                XCTAssertEqual(reopened.library.schemes.map(\.id), [id])
                XCTAssertEqual(fixture.defaults.data(forKey: LocalEqualizerStore.storageKey), original)
            }
        }
    }

    func testEachExistingLibraryWriteStageKeepsCompleteOldOrNewLibraryAndReadableBackup() async throws {
        let stages: [LibraryWriteStage] = [.temporaryWritten, .temporaryVerified, .backupPreserved, .committed, .rereadVerified]
        for stage in stages {
            let fixture = try LibraryTestFixture()
            _ = try fixture.seedLegacy()
            let normal = fixture.store()
            let before = try await normal.snapshot()
            let oldData = fixture.defaults.data(forKey: LocalEqualizerStore.storageKey)
            let interrupted = fixture.store { if $0 == stage { throw Interrupted.injected } }
            _ = try await interrupted.snapshot()
            await expectLibraryError { _ = try await interrupted.save(.newCurve(name: "新增")) }
            let readonly = try await interrupted.snapshot()
            XCTAssertTrue(readonly.isReadOnly)
            let primary = try LibraryMigration.decode(Data(contentsOf: fixture.primary))
            let committed = stage == .committed || stage == .rereadVerified
            XCTAssertEqual(primary.schemes.count, committed ? 2 : 1, "stage \(stage)")
            if FileManager.default.fileExists(atPath: fixture.backup.path) {
                XCTAssertEqual(try LibraryMigration.decode(Data(contentsOf: fixture.backup)), before.library)
            }
            let reopened = try await fixture.store().snapshot()
            XCTAssertFalse(reopened.isReadOnly)
            XCTAssertEqual(reopened.library, primary)
            XCTAssertEqual(fixture.defaults.data(forKey: LocalEqualizerStore.storageKey), oldData)
        }
    }

    func testInterruptedBulkImportNeverLeavesHalfABatch() async throws {
        for stage in [LibraryWriteStage.temporaryWritten, .temporaryVerified, .backupPreserved, .committed, .rereadVerified] {
            let fixture = try LibraryTestFixture()
            _ = try fixture.seedLegacy()
            let normal = fixture.store()
            let before = try await normal.snapshot()
            let interrupted = fixture.store { if $0 == stage { throw Interrupted.injected } }
            let contents = (0..<4).map { SceneEQSnapshot(name: "导入 \($0)", gainsDb: Array(repeating: Int8($0), count: 10)) }
            await expectLibraryError { _ = try await interrupted.bulkImport(contents, expectedLibraryRevision: before.library.revision) }
            let restarted = try await fixture.store().snapshot()
            let committed = stage == .committed || stage == .rereadVerified
            XCTAssertEqual(restarted.library.schemes.count, committed ? 5 : 1)
            XCTAssertEqual(Set(restarted.library.schemes.map(\.id)).count, restarted.library.schemes.count)
        }
    }

    func testInvalidLegacyDataEntersReadOnlyWithoutCreatingOrResettingLibrary() async throws {
        let id = UUID().uuidString
        let gains = "[0,0,0,0,0,0,0,0,0,0]"
        let valid = "{\"id\":\"\(id)\",\"name\":\"A\",\"gains\":\(gains)}"
        let invalid: [Any] = [
            "wrong type", Data("not json".utf8),
            Data("[{\"id\":\"bad uuid\",\"name\":\"A\",\"gains\":\(gains)}]".utf8),
            Data("[{\"id\":\"\(id)\",\"name\":\"A\",\"gains\":[0]}]".utf8),
            Data("[{\"id\":\"\(id)\",\"name\":\"A\",\"gains\":[7,0,0,0,0,0,0,0,0,0]}]".utf8),
            Data("[{\"id\":\"\(id)\",\"name\":\" \",\"gains\":\(gains)}]".utf8),
            Data("[\(valid),\(valid)]".utf8)
        ]
        for object in invalid {
            let fixture = try LibraryTestFixture()
            fixture.defaults.set(object, forKey: LocalEqualizerStore.storageKey)
            let store = fixture.store()
            let snapshot = try await store.snapshot()
            XCTAssertTrue(snapshot.isReadOnly)
            await expectLibraryError { _ = try await store.save(.newCurve(name: "不能覆盖")) }
            await expectLibraryError { try await store.delete(id: UUID()) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.primary.path))
            XCTAssertFalse(fixture.defaults.bool(forKey: LocalEqualizerStore.migrationKey))
            if let data = object as? Data {
                XCTAssertEqual(fixture.defaults.data(forKey: LocalEqualizerStore.storageKey), data)
            } else { XCTAssertEqual(fixture.defaults.string(forKey: LocalEqualizerStore.storageKey), "wrong type") }
        }
    }

    func testBrokenPrimaryUsesBackupReadOnlyAndExportsWithoutResettingData() async throws {
        let fixture = try LibraryTestFixture()
        let normal = fixture.store()
        let retained = try await normal.save(.newCurve(name: "备份中保留"))
        _ = try await normal.save(.newCurve(name: "主库新增"))
        let backup = try Data(contentsOf: fixture.backup)
        let broken = Data("broken library".utf8)
        try broken.write(to: fixture.primary)
        let reopened = fixture.store()
        let recovery = try await reopened.snapshot()
        XCTAssertTrue(recovery.isReadOnly)
        XCTAssertEqual(recovery.recoverySource, .backup)
        XCTAssertEqual(recovery.library.schemes, [retained])
        await expectLibraryError { _ = try await reopened.save(.newCurve(name: "不能重置")) }
        await expectLibraryError { try await reopened.exportRecovery(source: .backup, to: fixture.primary) }
        let exported = fixture.directory.appendingPathComponent("recovered.json")
        try await reopened.exportRecovery(source: .backup, to: exported)
        XCTAssertEqual(try Data(contentsOf: exported), backup)
        XCTAssertEqual(try Data(contentsOf: fixture.primary), broken)
        XCTAssertEqual(try Data(contentsOf: fixture.backup), backup)
    }

    func testFutureSchemaIsReadOnlyAndDoesNotUseLegacyToOverwritePrimary() async throws {
        let fixture = try LibraryTestFixture()
        _ = try fixture.seedLegacy()
        let future = Data("{\"schemaVersion\":2,\"schemes\":[\"future-format\"]}".utf8)
        try future.write(to: fixture.primary)
        let store = fixture.store()
        let recovery = try await store.snapshot()
        XCTAssertTrue(recovery.isReadOnly)
        XCTAssertTrue(recovery.readOnlyReason?.contains("版本 2") == true)
        await expectLibraryError { _ = try await store.save(.newCurve(name: "不能降级")) }
        XCTAssertEqual(try Data(contentsOf: fixture.primary), future)
        XCTAssertFalse(fixture.defaults.bool(forKey: LocalEqualizerStore.migrationKey))
        let raw = try await store.recoveryData(source: .library)
        XCTAssertEqual(raw, future)
    }

    func testInvalidSchema1RecordsRemainUntouchedAndReadOnly() async throws {
        let scheme = LocalEqualizerScheme(name: "方案", gainsDb: Array(repeating: 0, count: 10))
        let invalidSnapshot = SceneEQSnapshot(name: "错误频点", frequenciesHz: [100], gainsDb: Array(repeating: 0, count: 10))
        let invalidLibraries = [
            EqualizerLibrary(schemes: [scheme, scheme]),
            EqualizerLibrary(schemes: [LocalEqualizerScheme(name: "零版本", gainsDb: scheme.gains, revision: 0)]),
            EqualizerLibrary(scenes: [SceneDefinition(name: "无目标")]),
            EqualizerLibrary(scenes: [SceneDefinition(name: "错误快照", eq: .customSnapshot(invalidSnapshot))])
        ]
        for library in invalidLibraries {
            let fixture = try LibraryTestFixture()
            let bytes = try JSONEncoder().encode(library)
            try bytes.write(to: fixture.primary)
            let store = fixture.store()
            let readonly = try await store.snapshot()
            XCTAssertTrue(readonly.isReadOnly)
            await expectLibraryError { _ = try await store.save(.newCurve(name: "不能覆盖")) }
            XCTAssertEqual(try Data(contentsOf: fixture.primary), bytes)
        }
    }

    func testMissingMigratedPrimaryDoesNotReimportStaleLegacy() async throws {
        let fixture = try LibraryTestFixture()
        _ = try fixture.seedLegacy()
        _ = try await fixture.store().snapshot()
        try FileManager.default.removeItem(at: fixture.primary)
        _ = try fixture.seedLegacy(name: "回退后旧数据")
        let recovery = try await fixture.store().snapshot()
        XCTAssertTrue(recovery.isReadOnly)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.primary.path))
    }

    func testTemporaryValidationAndCommittedRereadDetectRealContentFailures() async throws {
        for stage in [LibraryWriteStage.temporaryWritten, .committed] {
            let fixture = try LibraryTestFixture()
            let initial = fixture.store()
            let saved = try await initial.save(.newCurve(name: "保留"))
            let before = try Data(contentsOf: fixture.primary)
            let faulty = fixture.store { [directory = fixture.directory, primary = fixture.primary] point in
                guard point == stage else { return }
                let url: URL
                if stage == .temporaryWritten {
                    url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory,
                        includingPropertiesForKeys: nil).first { $0.pathExtension == "tmp" })
                } else { url = primary }
                try Data("corrupted during write".utf8).write(to: url)
            }
            await expectLibraryError { _ = try await faulty.save(.newCurve(name: "不会伪报成功")) }
            if stage == .temporaryWritten {
                XCTAssertEqual(try Data(contentsOf: fixture.primary), before)
            } else {
                let restored = try await fixture.store().snapshot()
                XCTAssertTrue(restored.isReadOnly)
                XCTAssertEqual(restored.library.schemes, [saved])
                XCTAssertEqual(try Data(contentsOf: fixture.backup), before)
            }
        }
    }

    func testRealDirectoryWriteFailureKeepsLegacyAndRefusesWrites() async throws {
        let fixture = try LibraryTestFixture()
        _ = try fixture.seedLegacy()
        let original = fixture.defaults.data(forKey: LocalEqualizerStore.storageKey)
        let blocked = fixture.directory.appendingPathComponent("file-instead-of-directory")
        try Data("occupied".utf8).write(to: blocked)
        let store = LocalEqualizerStore(suiteName: fixture.suite, directory: blocked)
        let recovery = try await store.snapshot()
        XCTAssertTrue(recovery.isReadOnly)
        XCTAssertEqual(recovery.recoverySource, .legacy)
        await expectLibraryError { _ = try await store.save(.newCurve(name: "不能写")) }
        XCTAssertEqual(fixture.defaults.data(forKey: LocalEqualizerStore.storageKey), original)
        XCTAssertFalse(fixture.defaults.bool(forKey: LocalEqualizerStore.migrationKey))
    }
}
