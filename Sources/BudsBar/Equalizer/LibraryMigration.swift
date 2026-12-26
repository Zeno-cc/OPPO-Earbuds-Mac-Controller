import BudsCore
import Foundation

/// Injection points follow actual durable write stages.
enum LibraryWriteStage: CaseIterable {
    case legacyValidated, temporaryWritten, temporaryVerified, backupPreserved
    case committed, rereadVerified, migrationMarked
}

enum LibraryMigration {
    private struct LegacyScheme: Decodable {
        let id: UUID
        let name: String
        let gains: [Int8]
    }

    static func convert(_ object: Any?) throws -> EqualizerLibrary {
        guard let object else { return EqualizerLibrary() }
        guard let data = object as? Data else { throw LocalEqualizerStore.StoreError.invalidStorage }
        let legacy: [LegacyScheme]
        do { legacy = try JSONDecoder().decode([LegacyScheme].self, from: data) }
        catch { throw LocalEqualizerStore.StoreError.invalidStorage }
        let schemes = legacy.map { LocalEqualizerScheme(id: $0.id, name: $0.name, gainsDb: $0.gains) }
        let library = EqualizerLibrary(schemes: schemes)
        try validate(library)
        return library
    }

    static func decode(_ data: Data) throws -> EqualizerLibrary {
        struct Header: Decodable { let schemaVersion: Int }
        let header = try JSONDecoder().decode(Header.self, from: data)
        if header.schemaVersion > 1 { throw LocalEqualizerStore.StoreError.futureSchema(header.schemaVersion) }
        guard header.schemaVersion == 1 else { throw LocalEqualizerStore.StoreError.invalidStorage }
        let library = try JSONDecoder().decode(EqualizerLibrary.self, from: data)
        try validate(library)
        return library
    }

    static func validate(_ library: EqualizerLibrary) throws {
        guard library.schemaVersion == 1, library.revision > 0,
              Set(library.schemes.map(\.id)).count == library.schemes.count,
              Set(library.scenes.map(\.id)).count == library.scenes.count,
              library.schemes.allSatisfy({ $0.revision > 0 && $0.draft != nil }),
              library.scenes.allSatisfy(validScene) else { throw LocalEqualizerStore.StoreError.invalidStorage }
    }

    private static func validScene(_ scene: SceneDefinition) -> Bool {
        let name = scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...24).contains(name.count), scene.name == name, !scene.icon.isEmpty,
              scene.revision > 0, scene.profile == .encoAir5Pro,
              scene.noise != .keep || scene.eq != .keep || scene.gameMode != .keep else { return false }
        if case .customSnapshot(let eq) = scene.eq {
            guard eq.draft != nil else { return false }
            if let revision = eq.sourceRevision, revision <= 0 { return false }
            if eq.sourceSchemeID == nil && eq.sourceRevision != nil { return false }
        }
        return true
    }
}

/// File I/O runs on this actor's executor. Mutations always use its latest whole library.
actor LibraryWriter {
    private let defaults: UserDefaults
    private let directory: URL
    private let fault: (@Sendable (LibraryWriteStage) throws -> Void)?
    private let files = FileManager.default
    private var current: LibrarySnapshot?
    private var libraryURL: URL { directory.appendingPathComponent("library.json") }
    private var backupURL: URL { directory.appendingPathComponent("library.backup.json") }

    init(suiteName: String? = nil, directory: URL, fault: (@Sendable (LibraryWriteStage) throws -> Void)? = nil) {
        if let suiteName {
            guard let suite = UserDefaults(suiteName: suiteName) else {
                preconditionFailure("Cannot open isolated library defaults suite")
            }
            self.defaults = suite
        } else {
            self.defaults = .standard
        }
        self.directory = directory
        self.fault = fault
    }

    func snapshot() throws -> LibrarySnapshot {
        if let current { return current }
        return try reload()
    }

    func reload() throws -> LibrarySnapshot {
        current = nil
        if files.fileExists(atPath: libraryURL.path) {
            do {
                let library = try LibraryMigration.decode(Data(contentsOf: libraryURL))
                // A committed new library wins if interruption preceded the marker.
                defaults.set(true, forKey: LocalEqualizerStore.migrationKey)
                return adopt(library)
            } catch { return recover(reason: error.localizedDescription) }
        }
        if files.fileExists(atPath: backupURL.path) || defaults.bool(forKey: LocalEqualizerStore.migrationKey) {
            return recover(reason: L10n.t("主库缺失；已保留恢复数据，未用旧版方案覆盖新版库。"))
        }
        do {
            let library = try LibraryMigration.convert(defaults.object(forKey: LocalEqualizerStore.storageKey))
            try fault?(.legacyValidated)
            try commit(library)
            defaults.set(true, forKey: LocalEqualizerStore.migrationKey)
            try fault?(.migrationMarked)
            return adopt(library)
        } catch {
            return recover(reason: error.localizedDescription)
        }
    }

    private func adopt(_ library: EqualizerLibrary, reason: String? = nil,
                       source: LibraryRecoverySource? = nil) -> LibrarySnapshot {
        let snapshot = LibrarySnapshot(library: library, readOnlyReason: reason, recoverySource: source)
        current = snapshot
        return snapshot
    }

    private func recover(reason: String) -> LibrarySnapshot {
        let message = "\(reason) 已进入只读恢复；可导出原文件，未重置本地库。"
        if let data = try? Data(contentsOf: backupURL), let library = try? LibraryMigration.decode(data) {
            return adopt(library, reason: message + L10n.t(" 当前显示最后可读备份。"), source: .backup)
        }
        if let data = try? Data(contentsOf: libraryURL), let library = try? LibraryMigration.decode(data) {
            return adopt(library, reason: message, source: .library)
        }
        if let legacy = defaults.object(forKey: LocalEqualizerStore.storageKey),
           let library = try? LibraryMigration.convert(legacy) {
            return adopt(library, reason: message + L10n.t(" 当前显示保留的旧版方案。"), source: .legacy)
        }
        return adopt(EqualizerLibrary(), reason: message)
    }

    func recoveryData(source: LibraryRecoverySource) throws -> Data {
        switch source {
        case .library: return try Data(contentsOf: libraryURL)
        case .backup: return try Data(contentsOf: backupURL)
        case .legacy:
            guard let data = defaults.data(forKey: LocalEqualizerStore.storageKey) else {
                throw LocalEqualizerStore.StoreError.invalidStorage
            }
            return data
        }
    }

    func exportRecovery(source: LibraryRecoverySource, to url: URL) throws {
        // A recovery export must never be used to replace the protected primary/backup.
        guard url.standardizedFileURL != libraryURL.standardizedFileURL,
              url.standardizedFileURL != backupURL.standardizedFileURL else {
            throw LocalEqualizerStore.StoreError.readOnly(L10n.t("请选择本地库之外的导出位置。"))
        }
        try recoveryData(source: source).write(to: url, options: .atomic)
    }

    private func writable() throws -> EqualizerLibrary {
        let snapshot = try snapshot()
        if let reason = snapshot.readOnlyReason { throw LocalEqualizerStore.StoreError.readOnly(reason) }
        return snapshot.library
    }

    private func persist(_ library: EqualizerLibrary) throws {
        try LibraryMigration.validate(library)
        do { try commit(library) }
        catch {
            _ = recover(reason: error.localizedDescription)
            throw LocalEqualizerStore.StoreError.writeFailed(error.localizedDescription)
        }
        _ = adopt(library)
    }

    private func commit(_ library: EqualizerLibrary) throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent("library.\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: temporary) }
        let data = try JSONEncoder().encode(library)
        try data.write(to: temporary, options: .atomic)
        try fault?(.temporaryWritten)
        guard try LibraryMigration.decode(Data(contentsOf: temporary)) == library else {
            throw LocalEqualizerStore.StoreError.invalidStorage
        }
        try fault?(.temporaryVerified)
        if files.fileExists(atPath: libraryURL.path) {
            // Validate the old primary BEFORE replacing the last readable backup.
            let previous = try Data(contentsOf: libraryURL)
            let previousLibrary = try LibraryMigration.decode(previous)
            try previous.write(to: backupURL, options: .atomic)
            guard try LibraryMigration.decode(Data(contentsOf: backupURL)) == previousLibrary else {
                throw LocalEqualizerStore.StoreError.invalidStorage
            }
            try fault?(.backupPreserved)
            _ = try files.replaceItemAt(libraryURL, withItemAt: temporary)
        } else {
            try data.write(to: libraryURL, options: .atomic)
        }
        try fault?(.committed)
        guard try LibraryMigration.decode(Data(contentsOf: libraryURL)) == library else {
            throw LocalEqualizerStore.StoreError.invalidStorage
        }
        try fault?(.rereadVerified)
    }

    func append(schemes: [LocalEqualizerScheme], expectedLibraryRevision: Int?) throws {
        var library = try writable()
        if let revision = expectedLibraryRevision, library.revision != revision {
            throw LocalEqualizerStore.StoreError.staleRevision
        }
        guard schemes.allSatisfy({ $0.draft != nil && $0.revision == 1 }) else {
            throw LocalEqualizerStore.StoreError.invalidCurve
        }
        guard !schemes.isEmpty else { return }
        library.schemes += schemes
        library.revision += 1
        try persist(library)
    }

    func updateScheme(id: UUID, name: String, gains: [Int8], frequencies: [UInt16],
                      expectedRevision: Int?) throws -> LocalEqualizerScheme {
        var library = try writable()
        guard let index = library.schemes.firstIndex(where: { $0.id == id }) else {
            throw LocalEqualizerStore.StoreError.notFound
        }
        let previous = library.schemes[index]
        if let revision = expectedRevision, revision != previous.revision {
            throw LocalEqualizerStore.StoreError.staleRevision
        }
        let scheme = LocalEqualizerScheme(id: id, name: name, frequenciesHz: frequencies,
                                         gainsDb: gains, revision: previous.revision + 1)
        guard scheme.draft != nil else { throw LocalEqualizerStore.StoreError.invalidCurve }
        library.schemes[index] = scheme
        library.revision += 1
        try persist(library)
        return scheme
    }

    func renameScheme(id: UUID, name: String, expectedRevision: Int?) throws -> LocalEqualizerScheme {
        let library = try writable()
        guard let previous = library.schemes.first(where: { $0.id == id }) else {
            throw LocalEqualizerStore.StoreError.notFound
        }
        return try updateScheme(id: id, name: name, gains: previous.gainsDb,
                                frequencies: previous.frequenciesHz, expectedRevision: expectedRevision)
    }

    func duplicateScheme(id: UUID, name: String?) throws -> LocalEqualizerScheme {
        let library = try writable()
        guard let previous = library.schemes.first(where: { $0.id == id }) else {
            throw LocalEqualizerStore.StoreError.notFound
        }
        let copy = LocalEqualizerScheme(name: name ?? previous.name,
                                       frequenciesHz: previous.frequenciesHz, gainsDb: previous.gainsDb)
        try append(schemes: [copy], expectedLibraryRevision: nil)
        return copy
    }

    func deleteScheme(id: UUID) throws {
        try deleteSchemes(ids: [id], expected: nil)
    }

    func deleteSchemes(ids: Set<UUID>, expected: EqualizerLibrary?) throws {
        if expected != nil { _ = try reload() }
        var library = try writable()
        if let expected, expected != library { throw LocalEqualizerStore.StoreError.staleRevision }
        guard !ids.isEmpty, ids.isSubset(of: Set(library.schemes.map(\.id))) else {
            throw LocalEqualizerStore.StoreError.notFound
        }
        library.schemes.removeAll { ids.contains($0.id) }
        library.revision += 1
        try persist(library)
    }

    func saveScene(_ value: SceneDefinition, expectedRevision: Int?) throws -> SceneDefinition {
        var library = try writable()
        var scene = value
        scene.name = scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = library.scenes.firstIndex(where: { $0.id == scene.id }) {
            let previous = library.scenes[index]
            guard expectedRevision == previous.revision else { throw LocalEqualizerStore.StoreError.staleRevision }
            scene.revision = previous.revision + 1
            library.scenes[index] = scene
        } else {
            guard expectedRevision == nil else { throw LocalEqualizerStore.StoreError.notFound }
            scene.revision = 1
            library.scenes.append(scene)
        }
        library.revision += 1
        try persist(library)
        return scene
    }

    func deleteScene(id: UUID) throws {
        var library = try writable()
        guard library.scenes.contains(where: { $0.id == id }) else { throw LocalEqualizerStore.StoreError.notFound }
        library.scenes.removeAll { $0.id == id }
        library.revision += 1
        try persist(library)
    }

    func updateSceneSnapshot(id: UUID, expectedRevision: Int) throws -> SceneDefinition {
        let library = try writable()
        guard var scene = library.scenes.first(where: { $0.id == id }),
              case .customSnapshot(let snapshot) = scene.eq,
              let sourceID = snapshot.sourceSchemeID,
              let scheme = library.schemes.first(where: { $0.id == sourceID }) else {
            throw LocalEqualizerStore.StoreError.notFound
        }
        scene.eq = .customSnapshot(scheme.snapshot)
        return try saveScene(scene, expectedRevision: expectedRevision)
    }
}
