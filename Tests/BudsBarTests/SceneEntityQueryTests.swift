import XCTest
@testable import BudsCore
@testable import BudsBar

final class SceneEntityQueryTests: XCTestCase {
    @MainActor
    func testReadOnlyRecoveryCannotResurrectDeletedSceneUUIDOrWriteItsBackupTargets() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let removed = try await h.save(SceneDefinition(name: "专注", noise: .ancLevel(.max)))
        _ = try await h.save(SceneDefinition(name: "交流", noise: .mode(.transparency)))
        try await h.coordinator.delete(id: removed.id)
        let backup = try Data(contentsOf: h.fixture.backup)
        XCTAssertTrue(try LibraryMigration.decode(backup).scenes.contains { $0.id == removed.id },
                      "The last complete backup predates this supported deletion")
        let broken = Data("broken primary".utf8)
        try broken.write(to: h.fixture.primary)
        let recovery = try await h.store.libraryStore.reload()
        XCTAssertTrue(recovery.isReadOnly)
        XCTAssertEqual(recovery.recoverySource, .backup)
        let query = SceneEntityQuery(executor: h.executor)
        do { _ = try await query.suggestedEntities(); XCTFail("Recovery backup became executable suggestions") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "STORAGE_INVALID") }
        do { _ = try await query.entities(for: [removed.id]); XCTFail("Deleted UUID resurrected from backup") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "STORAGE_INVALID") }
        let apply = Task { try await h.executor.applyScene(id: removed.id) }
        await h.drain() // Old code reaches its real SET/confirmation timeout, not an unbounded wait.
        do { _ = try await apply.value; XCTFail("Backup scene ran") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "STORAGE_INVALID") }
        XCTAssertTrue(h.transport.writes.isEmpty)
        XCTAssertEqual(try Data(contentsOf: h.fixture.primary), broken)
        XCTAssertEqual(try Data(contentsOf: h.fixture.backup), backup)
    }

    @MainActor
    func testT1801UUIDQueryReturnsLatestRenameAndPreservesDuplicateNames() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let first = try await h.save(SceneDefinition(name: "专注", noise: .ancLevel(.max)))
        let second = try await h.save(SceneDefinition(name: "专注", gameMode: .enabled(true)))
        let query = SceneEntityQuery(executor: h.executor)
        let original = try await query.entities(for: [first.id])
        XCTAssertEqual(original.first?.name, "专注")
        var renamed = first; renamed.name = "我的专注"
        _ = try await h.coordinator.save(renamed, expectedRevision: first.revision)
        let refreshed = try await query.entities(for: [first.id, second.id])
        XCTAssertEqual(refreshed.map(\.id), [first.id, second.id])
        XCTAssertEqual(refreshed.map(\.name), ["我的专注", "专注"])
        let suggested = try await query.suggestedEntities()
        XCTAssertEqual(Set(suggested.map(\.id)), Set([first.id, second.id]))
        XCTAssertTrue(h.transport.writes.isEmpty)
    }

    @MainActor
    func testT1802DeletedUUIDNeverResolvesBySameNameAndMissingSceneCannotWrite() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let removed = try await h.save(SceneDefinition(name: "专注", noise: .ancLevel(.max)))
        let retained = try await h.save(SceneDefinition(name: "专注", noise: .mode(.transparency)))
        let query = SceneEntityQuery(executor: h.executor)
        try await h.coordinator.delete(id: removed.id)
        do { _ = try await query.entities(for: [removed.id]); XCTFail("Deleted ID substituted by name") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "SCENE_NOT_FOUND") }
        do { _ = try await h.executor.applyScene(id: removed.id); XCTFail("Deleted scene ran") }
        catch { XCTAssertEqual((error as? EarbudsIntentError)?.code, "SCENE_NOT_FOUND") }
        let remaining = try await query.suggestedEntities()
        XCTAssertEqual(remaining.map(\.id), [retained.id])
        XCTAssertTrue(h.transport.writes.isEmpty)
    }

    @MainActor
    func testApplyResolvesLatestStoredRevisionInsteadOfEntitySnapshot() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        let original = try await h.save(SceneDefinition(name: "专注", noise: .ancLevel(.max)))
        let entity = SceneEntity(original)
        var updated = original; updated.name = "交流"; updated.noise = .mode(.transparency)
        let saved = try await h.coordinator.save(updated, expectedRevision: original.revision)
        let sent = expectation(description: "Latest stored scene revision reached sent")
        let token = h.observeSceneSent(saved, fulfilling: sent)
        defer { h.coordinator.removeRunObserver(token) }
        let task = Task { try await h.executor.applyScene(id: entity.id) }
        defer { task.cancel() }
        await fulfillment(of: [sent], timeout: 2)
        XCTAssertEqual(h.coordinator.status?.sceneRevision, saved.revision)
        XCTAssertEqual(h.coordinator.status?.steps.first?.action, .noise(.transparency))
        _ = try XCTUnwrap(h.coordinator.status?.steps.first { $0.phase == .sent && $0.wasSent })
        h.transport.reportNoise(deep: false)
        let completed = try await task.value
        XCTAssertEqual(completed.phase, .completed)
        XCTAssertEqual(h.transport.writes.count, 1)
    }

    @MainActor
    func testRuntimeParameterUpdatesAreExplicitAndSuggestionsNeverCreateTemplates() async throws {
        let h = try IntentTestHarness(); defer { h.cleanUp() }
        var updates = 0
        let runtime = EarbudsIntentRuntime(updateParameters: { updates += 1 })
        runtime.sceneLibraryDidChange()
        XCTAssertEqual(updates, 0)
        runtime.configure(executor: h.executor)
        XCTAssertEqual(updates, 1)
        XCTAssertTrue(try runtime.requireExecutor() === h.executor)
        let query = SceneEntityQuery(executor: h.executor)
        let empty = try await query.suggestedEntities()
        XCTAssertTrue(empty.isEmpty)
        let saved = try await h.save(SceneDefinition(name: "交流", noise: .mode(.transparency)))
        runtime.sceneLibraryDidChange()
        XCTAssertEqual(updates, 2)
        let suggestions = try await query.suggestedEntities()
        XCTAssertEqual(suggestions.map(\.id), [saved.id])
        runtime.clear()
        XCTAssertThrowsError(try runtime.requireExecutor())
        XCTAssertTrue(h.transport.writes.isEmpty)
    }
}
