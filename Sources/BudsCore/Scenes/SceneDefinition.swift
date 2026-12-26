import Foundation

public enum SceneNoiseTarget: Codable, Equatable, Sendable {
    case keep
    case mode(NoiseMode)
    case ancLevel(ANCLevel)
}

public enum SceneEQTarget: Codable, Equatable, Sendable {
    case keep
    case preset(EQPreset)
    case customSnapshot(SceneEQSnapshot)
}

public enum SceneGameModeTarget: Codable, Equatable, Sendable {
    case keep
    case enabled(Bool)
}

/// Immutable content, never an earbud slot, selected flag or device address.
public struct SceneEQSnapshot: Codable, Equatable, Sendable {
    public let sourceSchemeID: UUID?
    public let sourceRevision: Int?
    public let name: String
    public let frequenciesHz: [UInt16]
    public let gainsDb: [Int8]

    public init(sourceSchemeID: UUID? = nil, sourceRevision: Int? = nil,
                name: String, frequenciesHz: [UInt16] = CustomEqualizer.bandFrequencies,
                gainsDb: [Int8]) {
        self.sourceSchemeID = sourceSchemeID
        self.sourceRevision = sourceRevision
        self.name = name
        self.frequenciesHz = frequenciesHz
        self.gainsDb = gainsDb
    }

    public var draft: CustomEqualizer? {
        guard frequenciesHz == CustomEqualizer.bandFrequencies,
              let curve = CustomEqualizer.newCurve(name: name).replacingGains(gainsDb),
              curve.payload(for: .create) != nil else { return nil }
        return curve
    }
}

/// User targets only. Running state and current matching are derived at runtime.
public struct SceneDefinition: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var icon: String
    public var order: Int
    public var isFavorite: Bool
    public var profile: BudsProtocol.Profile
    public var revision: Int
    public var noise: SceneNoiseTarget
    public var eq: SceneEQTarget
    public var gameMode: SceneGameModeTarget

    public var isAllKeep: Bool { noise == .keep && eq == .keep && gameMode == .keep }

    /// Shared execution/editor validation. Persistence still owns its commit validation.
    public var validationError: SceneValidationError? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...24).contains(trimmed.count) else { return .invalidName }
        guard revision > 0, !icon.isEmpty else { return .invalidMetadata }
        guard profile.supportsCustomEqualizer else { return .unsupportedProfile }
        guard !isAllKeep else { return .allKeep }
        if case .customSnapshot(let snapshot) = eq {
            guard snapshot.draft != nil,
                  snapshot.sourceRevision.map({ $0 > 0 }) ?? true,
                  snapshot.sourceSchemeID != nil || snapshot.sourceRevision == nil else {
                return .invalidEQSnapshot
            }
        }
        return nil
    }

    public init(id: UUID = UUID(), name: String, icon: String = "slider.horizontal.3",
                order: Int = 0, isFavorite: Bool = false,
                profile: BudsProtocol.Profile = .encoAir5Pro, revision: Int = 1,
                noise: SceneNoiseTarget = .keep, eq: SceneEQTarget = .keep,
                gameMode: SceneGameModeTarget = .keep) {
        self.id = id
        self.name = name
        self.icon = icon
        self.order = order
        self.isFavorite = isFavorite
        self.profile = profile
        self.revision = revision
        self.noise = noise
        self.eq = eq
        self.gameMode = gameMode
    }
}

public enum SceneValidationError: Error, Equatable {
    case invalidName, invalidMetadata, unsupportedProfile, allKeep, invalidEQSnapshot
}
