import BudsCore
import Foundation

/// Narrow access to the same library owner, with no independent file/cache writer.
final class SceneStore: Sendable {
    let libraryStore: LocalEqualizerStore
    init(libraryStore: LocalEqualizerStore = LocalEqualizerStore()) { self.libraryStore = libraryStore }

    func load() async throws -> [SceneDefinition] {
        let value = try await libraryStore.snapshot()
        return value.library.scenes
    }
    @discardableResult
    func save(_ scene: SceneDefinition, expectedRevision: Int? = nil) async throws -> SceneDefinition {
        try await libraryStore.writer.saveScene(scene, expectedRevision: expectedRevision)
    }
    func delete(id: UUID) async throws { try await libraryStore.writer.deleteScene(id: id) }

    enum SourceStatus: Equatable { case independent, current, updateAvailable, deleted }
    static func sourceStatus(_ snapshot: SceneEQSnapshot, schemes: [LocalEqualizerScheme]) -> SourceStatus {
        guard let id = snapshot.sourceSchemeID else { return .independent }
        guard let scheme = schemes.first(where: { $0.id == id }) else { return .deleted }
        return scheme.revision == snapshot.sourceRevision && scheme.name == snapshot.name
            && scheme.frequenciesHz == snapshot.frequenciesHz && scheme.gainsDb == snapshot.gainsDb
            ? .current : .updateAvailable
    }

    func references(to schemeID: UUID) async throws -> [SceneDefinition] {
        let values = try await load()
        return values.filter {
            if case .customSnapshot(let snapshot) = $0.eq { return snapshot.sourceSchemeID == schemeID }
            return false
        }
    }

    @discardableResult
    func updateSnapshot(sceneID: UUID, expectedRevision: Int) async throws -> SceneDefinition {
        try await libraryStore.writer.updateSceneSnapshot(id: sceneID, expectedRevision: expectedRevision)
    }
}
