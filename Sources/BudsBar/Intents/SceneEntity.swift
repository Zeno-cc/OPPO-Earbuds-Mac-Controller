import AppIntents
import BudsCore
import Foundation

struct SceneEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "耳机场景"
    static let defaultQuery = SceneEntityQuery()
    let id: UUID
    @Property(title: "场景名称") var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(id: UUID, name: String) { self.id = id; self.name = name }
    init(_ definition: SceneDefinition) { self.init(id: definition.id, name: definition.name) }
}

struct SceneEntityQuery: EntityQuery {
    private let executor: EarbudsIntentExecutor?
    init() { executor = nil }
    /// Test injection still uses the real store/coordinator, not a mock entity map.
    init(executor: EarbudsIntentExecutor) { self.executor = executor }

    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [SceneEntity] {
        let executor = try currentExecutor()
        let definitions = try await executor.sceneDefinitions()
        return try identifiers.map { id in
            guard let definition = definitions.first(where: { $0.id == id }) else {
                throw EarbudsIntentError(code: "SCENE_NOT_FOUND", message: "此场景已删除，请在快捷指令中重新选择场景。")
            }
            return SceneEntity(definition)
        }
    }
    @MainActor
    func suggestedEntities() async throws -> [SceneEntity] {
        let executor = try currentExecutor()
        return try await executor.sceneDefinitions().map(SceneEntity.init)
    }
    @MainActor
    private func currentExecutor() throws -> EarbudsIntentExecutor {
        if let executor { return executor }
        return try EarbudsIntentRuntime.shared.requireExecutor()
    }
}
