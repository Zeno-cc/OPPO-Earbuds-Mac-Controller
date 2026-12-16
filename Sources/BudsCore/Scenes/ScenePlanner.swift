import Foundation

/// A binding belongs to one live device session, never to a persistent scene.
public struct RemoteEQBinding: Equatable {
    public let sessionID: UUID
    public let generation: UInt64
    public let curve: CustomEqualizer
    public let verifiedAt: TimeInterval

    public init(sessionID: UUID, generation: UInt64, curve: CustomEqualizer,
                verifiedAt: TimeInterval) {
        self.sessionID = sessionID
        self.generation = generation
        self.curve = curve
        self.verifiedAt = verifiedAt
    }

    public func resolve(snapshot: SceneEQSnapshot, observation: SessionObservation,
                        curves: [CustomEqualizer]) -> CustomEqualizer? {
        guard sessionID == observation.sessionID,
              generation == observation.state.connectionGeneration,
              let draft = snapshot.draft, curve.hasSameContent(as: draft),
              let current = curves.first(where: { $0.id == curve.id }),
              current.hasSameContent(as: curve) else { return nil }
        return current
    }
}

public enum SceneAction: Equatable, Sendable {
    case equalizer(EQPreset)
    case customEqualizer(CustomEqualizer)
    case noise(NoiseMode)
    case ancLevel(ANCLevel)
    case gameMode(Bool)

    public var feature: ControlFeature {
        switch self {
        case .equalizer, .customEqualizer: return .equalizer
        case .noise, .ancLevel: return .noise
        case .gameMode: return .gameMode
        }
    }

    public func matches(_ value: FeatureObservationValue) -> Bool {
        switch (self, value) {
        case (.equalizer(let target), .equalizer(let actual)): return target == actual
        case (.customEqualizer(let target), .customEqualizers(let curves)):
            return curves.contains { $0.id == target.id && $0.isSelected && $0.hasSameContent(as: target) }
        case (.noise(let target), .noise(let actual, _)): return target == actual
        case (.ancLevel(let target), .noise(.noiseCancellation, let actual)): return target == actual
        case (.gameMode(let target), .gameMode(let actual)): return target == actual
        default: return false
        }
    }
}

public struct ScenePlannedStep: Equatable {
    public let action: SceneAction
    public let unchanged: Bool
    public init(action: SceneAction, unchanged: Bool = false) {
        self.action = action
        self.unchanged = unchanged
    }
}

public enum ScenePlanError: Error, Equatable {
    case invalidScene(SceneValidationError), deviceNotReady, eqBindingStale
}

public enum SceneMatch: Equatable { case matching, deviated, awaitingSync }

public enum ScenePlanner {
    public static let freshness: TimeInterval = 5
    public static let overallTimeout: TimeInterval = 15

    /// Custom EQ must already have passed a full readback and binding validation.
    public static func plan(_ scene: SceneDefinition, observation: SessionObservation,
                            boundCurve: CustomEqualizer? = nil, now: TimeInterval) throws -> [ScenePlannedStep] {
        if let error = scene.validationError { throw ScenePlanError.invalidScene(error) }
        guard observation.connectionState == .ready else { throw ScenePlanError.deviceNotReady }
        let actions = try actions(scene, boundCurve: boundCurve)
        return actions.map { action in
            let evidence = observation.features[action.feature]
            let unchanged = evidence.map {
                isCurrent($0, observation: observation) && now >= $0.observedAt
                    && now - $0.observedAt <= freshness && action.matches($0.value)
            } ?? false
            return ScenePlannedStep(action: action, unchanged: unchanged)
        }
    }

    /// Live matching does not expire with the SET skip threshold, or persist an active tag.
    public static func match(_ scene: SceneDefinition, observation: SessionObservation?,
                             binding: RemoteEQBinding? = nil) -> SceneMatch {
        guard scene.validationError == nil, let observation,
              observation.connectionState == .ready else { return .awaitingSync }
        var missing = false
        for feature in [ControlFeature.equalizer, .noise, .gameMode] {
            let keep: Bool
            switch feature {
            case .equalizer: keep = scene.eq == .keep
            case .noise: keep = scene.noise == .keep
            case .gameMode: keep = scene.gameMode == .keep
            }
            if keep { continue }
            guard let evidence = observation.features[feature], isCurrent(evidence, observation: observation) else {
                missing = true
                continue
            }
            switch feature {
            case .equalizer:
                switch scene.eq {
                case .keep: break
                case .preset(let preset):
                    if !SceneAction.equalizer(preset).matches(evidence.value) { return .deviated }
                case .customSnapshot(let snapshot):
                    guard let draft = snapshot.draft else { return .deviated }
                    if case .customEqualizers(let curves) = evidence.value {
                        if let binding, binding.sessionID == observation.sessionID,
                           binding.generation == observation.state.connectionGeneration {
                            guard let current = binding.resolve(snapshot: snapshot, observation: observation, curves: curves),
                                  current.isSelected else { return .deviated }
                        } else if !curves.contains(where: { $0.isSelected && $0.hasSameContent(as: draft) }) {
                            return .deviated
                        }
                    } else { return .deviated }
                }
            case .noise:
                let action: SceneAction
                switch scene.noise {
                case .keep: continue
                case .mode(let mode): action = .noise(mode)
                case .ancLevel(let level): action = .ancLevel(level)
                }
                if !action.matches(evidence.value) { return .deviated }
            case .gameMode:
                if case .enabled(let enabled) = scene.gameMode,
                   !SceneAction.gameMode(enabled).matches(evidence.value) { return .deviated }
            }
        }
        return missing ? .awaitingSync : .matching
    }

    private static func isCurrent(_ value: FeatureObservation, observation: SessionObservation) -> Bool {
        value.sessionID == observation.sessionID && value.generation == observation.state.connectionGeneration
    }

    private static func actions(_ scene: SceneDefinition, boundCurve: CustomEqualizer?) throws -> [SceneAction] {
        var actions: [SceneAction] = []
        switch scene.eq {
        case .keep: break
        case .preset(let preset): actions.append(.equalizer(preset))
        case .customSnapshot(let snapshot):
            guard let boundCurve, let draft = snapshot.draft,
                  boundCurve.hasSameContent(as: draft) else { throw ScenePlanError.eqBindingStale }
            actions.append(.customEqualizer(boundCurve))
        }
        switch scene.noise {
        case .keep: break
        case .mode(let mode): actions.append(.noise(mode))
        case .ancLevel(let level): actions.append(.ancLevel(level))
        }
        if case .enabled(let enabled) = scene.gameMode { actions.append(.gameMode(enabled)) }
        return actions
    }
}
