import BudsCore
import Foundation

struct LocalEqualizerScheme: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let frequenciesHz: [UInt16]
    let gainsDb: [Int8]
    let revision: Int

    init(id: UUID = UUID(), name: String, frequenciesHz: [UInt16] = CustomEqualizer.bandFrequencies,
         gainsDb: [Int8], revision: Int = 1) {
        self.id = id
        self.name = name
        self.frequenciesHz = frequenciesHz
        self.gainsDb = gainsDb
        self.revision = revision
    }

    var gains: [Int8] { gainsDb }
    var snapshot: SceneEQSnapshot {
        SceneEQSnapshot(sourceSchemeID: id, sourceRevision: revision, name: name,
                        frequenciesHz: frequenciesHz, gainsDb: gainsDb)
    }

    var draft: CustomEqualizer? {
        snapshot.draft
    }
}

struct EqualizerLibrary: Codable, Equatable {
    var schemaVersion = 1
    var revision = 1
    var schemes: [LocalEqualizerScheme] = []
    var scenes: [SceneDefinition] = []
}

struct LibrarySnapshot: Equatable {
    let library: EqualizerLibrary
    let readOnlyReason: String?
    let recoverySource: LibraryRecoverySource?
    var isReadOnly: Bool { readOnlyReason != nil }
}

enum LibraryRecoverySource: String { case library, backup, legacy }

/// Every default facade shares this actor, including SceneStore.
final class LocalEqualizerStore {
    static let storageKey = "localEqualizerSchemes"
    static let migrationKey = "localEqualizerLibrarySchema1Migrated"
    private static let sharedWriter = LibraryWriter(defaults: .standard, directory:
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.aniketbudhwani.budsbar", isDirectory: true))
    let writer: LibraryWriter

    enum StoreError: LocalizedError, Equatable {
        case invalidCurve, invalidStorage, futureSchema(Int), readOnly(String)
        case notFound, staleRevision, writeFailed(String)
        var errorDescription: String? {
            switch self {
            case .invalidCurve: return "方案无效：名称不能为空且最多 212 字节，十段增益须在 ±6 dB 内。"
            case .invalidStorage: return "本地库无法读取；原数据已保留，请导出恢复副本。"
            case .futureSchema(let version): return "本地库版本 \(version) 需要较新版应用；已进入只读恢复，未降级或覆盖。"
            case .readOnly(let reason): return reason
            case .notFound: return "方案或场景已删除，请重新载入。"
            case .staleRevision: return "本地库已变化，请重新载入或重新预览后保存。"
            case .writeFailed(let reason): return "本地保存未确认：\(reason)。数据已保留，请重读本地库。"
            }
        }
    }

    init() { writer = Self.sharedWriter }

    /// Tests/custom stores must supply BOTH isolated defaults and a directory.
    init(defaults: UserDefaults, directory: URL, fault: ((LibraryWriteStage) throws -> Void)? = nil) {
        writer = LibraryWriter(defaults: defaults, directory: directory, fault: fault)
    }

    func snapshot() async throws -> LibrarySnapshot { try await writer.snapshot() }
    func reload() async throws -> LibrarySnapshot { try await writer.reload() }
    func load() async throws -> [LocalEqualizerScheme] {
        let value = try await snapshot()
        return value.library.schemes
    }
    func recoveryData(source: LibraryRecoverySource) async throws -> Data {
        try await writer.recoveryData(source: source)
    }
    func exportRecovery(source: LibraryRecoverySource, to url: URL) async throws {
        try await writer.exportRecovery(source: source, to: url)
    }

    @discardableResult
    func save(_ curve: CustomEqualizer) async throws -> LocalEqualizerScheme {
        let scheme = LocalEqualizerScheme(name: curve.name, frequenciesHz: curve.frequencies, gainsDb: curve.gains)
        guard scheme.draft != nil else { throw StoreError.invalidCurve }
        try await writer.append(schemes: [scheme], expectedLibraryRevision: nil)
        return scheme
    }

    @discardableResult
    func update(id: UUID, curve: CustomEqualizer, expectedRevision: Int? = nil) async throws -> LocalEqualizerScheme {
        try await writer.updateScheme(id: id, name: curve.name, gains: curve.gains,
                                      frequencies: curve.frequencies, expectedRevision: expectedRevision)
    }

    @discardableResult
    func rename(id: UUID, name: String, expectedRevision: Int? = nil) async throws -> LocalEqualizerScheme {
        try await writer.renameScheme(id: id, name: name, expectedRevision: expectedRevision)
    }

    @discardableResult
    func duplicate(id: UUID, name: String? = nil) async throws -> LocalEqualizerScheme {
        try await writer.duplicateScheme(id: id, name: name)
    }

    func delete(id: UUID) async throws { try await writer.deleteScheme(id: id) }

    /// P17-04 submits pure content once against its preview's library revision.
    /// UUIDs are allocated here; imported IDs never overwrite existing records.
    @discardableResult
    func bulkImport(_ contents: [SceneEQSnapshot], expectedLibraryRevision: Int) async throws -> [LocalEqualizerScheme] {
        let schemes = contents.map {
            LocalEqualizerScheme(name: $0.name, frequenciesHz: $0.frequenciesHz, gainsDb: $0.gainsDb)
        }
        try await writer.append(schemes: schemes, expectedLibraryRevision: expectedLibraryRevision)
        return schemes
    }

    /// Commit the exact IDs shown by the exchange preview, in one writer transaction.
    @discardableResult
    func bulkImport(_ schemes: [LocalEqualizerScheme], expectedLibraryRevision: Int) async throws -> [LocalEqualizerScheme] {
        guard schemes.allSatisfy({ EQExchangeCodec.validName($0.name) && $0.draft != nil && $0.revision == 1 }) else {
            throw StoreError.invalidCurve
        }
        try await writer.append(schemes: schemes, expectedLibraryRevision: expectedLibraryRevision)
        return schemes
    }
}
