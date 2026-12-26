import BudsCore
import CoreFoundation
import Foundation

enum EQExchangeCodec {
    static let maximumBytes = 256 * 1024
    static let maximumSchemes = 100

    struct Scheme: Codable, Equatable {
        let id: UUID
        let name: String
        let frequenciesHz: [UInt16]
        let gainsDb: [Int8]
        var content: SceneEQSnapshot {
            SceneEQSnapshot(name: name, frequenciesHz: frequenciesHz, gainsDb: gainsDb)
        }
    }

    struct Document: Equatable {
        let schemes: [Scheme]
        let invalid: [String]
    }

    struct Preview: Equatable {
        let document: Document
        let libraryRevision: Int
        let additions: [LocalEqualizerScheme]
        let duplicateCount: Int
        let reassignedIDs: [UUID]
        var invalidCount: Int { document.invalid.count }
        var canImport: Bool { invalidCount == 0 && !additions.isEmpty }
    }

    enum ExchangeError: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            if case .invalid(let message) = self { return message }
            return nil
        }
    }

    enum Confirmation {
        case imported([LocalEqualizerScheme])
        case previewChanged(Preview)
    }

    static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && name.utf8.count <= 212
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    // JSONDecoder accepts integral floating-point tokens. Validate Foundation's
    // original number representation first, including explicit CFBoolean exclusion.
    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
        guard let value = Int(exactly: number.int64Value), number.compare(NSNumber(value: value)) == .orderedSame else { return nil }
        return value
    }

    static func decode(_ data: Data) throws -> Document {
        guard data.count <= maximumBytes else { throw ExchangeError.invalid(L10n.t("文件超过 256 KiB，未导入。")) }
        guard String(data: data, encoding: .utf8) != nil else { throw ExchangeError.invalid(L10n.t("文件必须使用 UTF-8 编码。")) }
        let object: Any
        do { object = try JSONSerialization.jsonObject(with: data) }
        catch { throw ExchangeError.invalid(L10n.t("JSON 无法读取，请修正文件后重试。")) }
        guard let root = object as? [String: Any], root["format"] as? String == "oppo-earbuds-eq",
              integer(root["schemaVersion"]) == 1, root["profile"] as? String == "encoAir5Pro" else {
            throw ExchangeError.invalid(L10n.t("不支持此格式、版本或耳机 Profile。"))
        }
        guard let entries = root["schemes"] as? [Any], entries.count <= maximumSchemes else {
            throw ExchangeError.invalid(L10n.t("schemes 必须是数组且最多 100 条，未导入。"))
        }
        var schemes: [Scheme] = []
        var invalid: [String] = []
        for (index, entry) in entries.enumerated() {
            guard let item = entry as? [String: Any], let textID = item["id"] as? String,
                  let id = UUID(uuidString: textID), let rawName = item["name"] as? String,
                  validName(rawName), let frequencies = item["frequenciesHz"] as? [Any],
                  frequencies.count == 10,
                  frequencies.map({ integer($0) }) == CustomEqualizer.bandFrequencies.map({ Optional(Int($0)) }),
                  let rawGains = item["gainsDb"] as? [Any], rawGains.count == 10 else {
                invalid.append("第 \(index + 1) 条：UUID、名称或十个固定频点无效。")
                continue
            }
            let gains = rawGains.compactMap { integer($0) }
            guard gains.count == 10, gains.allSatisfy({ (-6...6).contains($0) }) else {
                invalid.append("第 \(index + 1) 条：增益必须是十个 −6～+6 的整数，不能使用浮点或布尔值。")
                continue
            }
            // Trimming tests emptiness only. Preserve validated content so a local
            // name with surrounding spaces survives export/reimport and deduplicates.
            schemes.append(Scheme(id: id, name: rawName,
                                  frequenciesHz: CustomEqualizer.bandFrequencies, gainsDb: gains.map { Int8($0) }))
        }
        return Document(schemes: schemes, invalid: invalid)
    }

    static func preview(_ document: Document, library: EqualizerLibrary) -> Preview {
        var additions: [LocalEqualizerScheme] = []
        var duplicates = 0
        var reassigned: [UUID] = []
        for scheme in document.schemes {
            let existing = library.schemes + additions
            if existing.contains(where: { $0.name == scheme.name && $0.frequenciesHz == scheme.frequenciesHz && $0.gainsDb == scheme.gainsDb }) {
                duplicates += 1
                continue
            }
            let collision = existing.contains { $0.id == scheme.id }
            let id = collision ? UUID() : scheme.id
            if collision { reassigned.append(scheme.id) }
            additions.append(LocalEqualizerScheme(id: id, name: scheme.name,
                                                  frequenciesHz: scheme.frequenciesHz, gainsDb: scheme.gainsDb))
        }
        return Preview(document: document, libraryRevision: library.revision, additions: additions,
                       duplicateCount: duplicates, reassignedIDs: reassigned)
    }

    static func confirm(_ preview: Preview, store: LocalEqualizerStore) async throws -> Confirmation {
        guard preview.invalidCount == 0 else { throw ExchangeError.invalid(L10n.t("存在无效方案，整批未导入。")) }
        let latest = try await store.snapshot()
        guard !latest.isReadOnly else { throw LocalEqualizerStore.StoreError.readOnly(latest.readOnlyReason!) }
        guard latest.library.revision == preview.libraryRevision else {
            return .previewChanged(Self.preview(preview.document, library: latest.library))
        }
        do {
            return .imported(try await store.bulkImport(preview.additions, expectedLibraryRevision: preview.libraryRevision))
        } catch LocalEqualizerStore.StoreError.staleRevision {
            let changed = try await store.snapshot()
            return .previewChanged(Self.preview(preview.document, library: changed.library))
        }
    }

    static func encode(_ selected: [LocalEqualizerScheme]) throws -> Data {
        guard selected.count <= maximumSchemes, selected.allSatisfy({ validName($0.name) && $0.draft != nil }) else {
            throw ExchangeError.invalid(L10n.t("所选方案无效或超过 100 条，未导出。"))
        }
        struct Envelope: Encodable {
            let format = "oppo-earbuds-eq"
            let schemaVersion = 1
            let profile = "encoAir5Pro"
            let schemes: [Scheme]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Envelope(schemes: selected.map {
            Scheme(id: $0.id, name: $0.name, frequenciesHz: $0.frequenciesHz, gainsDb: $0.gainsDb)
        }))
        guard data.count <= maximumBytes else { throw ExchangeError.invalid(L10n.t("导出内容超过 256 KiB，请减少所选方案。")) }
        return data
    }
}

/// User-chosen files are read/written off the UI executor; no device APIs here.
actor EQExchangeFiles {
    static let shared = EQExchangeFiles()
    func read(_ url: URL) throws -> EQExchangeCodec.Document {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try EQExchangeCodec.decode(handle.read(upToCount: EQExchangeCodec.maximumBytes + 1) ?? Data())
    }
    func write(_ selected: [LocalEqualizerScheme], to url: URL) throws {
        try EQExchangeCodec.encode(selected).write(to: url, options: .atomic)
    }
}
