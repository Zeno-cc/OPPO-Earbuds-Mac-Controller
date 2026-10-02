import Foundation
import XCTest
@testable import BudsCore
@testable import BudsBar

final class EQExchangeTests: XCTestCase {
    private func entry(id: UUID = UUID(), name: String = "听歌", gain: Int = 0) -> [String: Any] {
        ["id": id.uuidString, "name": name, "frequenciesHz": CustomEqualizer.bandFrequencies.map(Int.init),
         "gainsDb": Array(repeating: gain, count: 10)]
    }
    private func data(_ entries: [[String: Any]], header: [String: Any] = [:]) throws -> Data {
        var root: [String: Any] = ["format": "oppo-earbuds-eq", "schemaVersion": 1,
                                  "profile": "encoAir5Pro", "schemes": entries]
        root.merge(header) { _, new in new }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    func testT1713RejectsIntegralFloatExponentBooleanAndOutOfRangeTokens() throws {
        // Literal tokens matter: JSONDecoder alone incorrectly accepts 0.0 and 1e0.
        for token in ["0.0", "1e0", "0.5", "true", "7", "-7", "\"0\"", "null"] {
            let json = """
            {"format":"oppo-earbuds-eq","schemaVersion":1,"profile":"encoAir5Pro","schemes":[
            {"id":"11111111-1111-4111-8111-111111111111","name":"Test",
            "frequenciesHz":[31,62,125,250,500,1000,2000,4000,8000,16000],
            "gainsDb":[\(token),0,0,0,0,0,0,0,0,0]}]}
            """
            let decoded = try EQExchangeCodec.decode(Data(json.utf8))
            XCTAssertEqual(decoded.invalid.count, 1, token)
            XCTAssertTrue(decoded.schemes.isEmpty, token)
        }
        let valid = try EQExchangeCodec.decode(data([entry(gain: -6), entry(gain: 6)]))
        XCTAssertTrue(valid.invalid.isEmpty)
        XCTAssertEqual(valid.schemes.map(\.gainsDb), [Array(repeating: -6, count: 10), Array(repeating: 6, count: 10)])
    }

    func testT1713WrongFrequenciesCountsAndBadUUIDAreInvalid() throws {
        var wrong = entry(); wrong["frequenciesHz"] = [32,62,125,250,500,1000,2000,4000,8000,16000]
        var fraction = entry(); fraction["frequenciesHz"] = [31.0,62,125,250,500,1000,2000,4000,8000,16000]
        // Force the .0 representation, since JSONSerialization can normalize NSNumber(31.0).
        var short = entry(); short["gainsDb"] = [0]
        var badID = entry(); badID["id"] = "not-a-uuid"
        let decoded = try EQExchangeCodec.decode(data([wrong, short, badID]))
        XCTAssertEqual(decoded.invalid.count, 3)
        let frequenciesJSON = String(decoding: try data([fraction]), as: UTF8.self)
            .replacingOccurrences(of: "[31,62", with: "[31.0,62")
        XCTAssertEqual(try EQExchangeCodec.decode(Data(frequenciesJSON.utf8)).invalid.count, 1)
    }

    func testT1714UTF8ByteBoundariesWhitespaceAndControlCharacters() throws {
        let names = [String(repeating: "a", count: 212), String(repeating: "a", count: 213),
                     String(repeating: "中", count: 70) + "ab", String(repeating: "中", count: 71),
                     "", "   ", "A\nB", "A\u{0000}B", "  听歌  "]
        let decoded = try EQExchangeCodec.decode(data(names.map { entry(name: $0) }))
        XCTAssertEqual(decoded.invalid.count, 6)
        XCTAssertEqual(decoded.schemes.map(\.name), [names[0], names[2], names[8]])
        XCTAssertEqual(decoded.schemes[1].name.utf8.count, 212)
    }

    func testRequiredHeadersRejectUnknownVersionsProfilesAndFormatsOptionalFieldsIgnored() throws {
        let headers: [[String: Any]] = [["schemaVersion": 2], ["schemaVersion": true],
                                      ["schemaVersion": "1"], ["profile": "t500Pro"], ["format": "unknown"]]
        for header in headers {
            XCTAssertThrowsError(try EQExchangeCodec.decode(data([entry()], header: header)))
        }
        var optional = entry()
        optional["deviceAddress"] = "fixture-address"
        optional["path"] = "/fixture/unused"
        optional["rawCommand"] = [24, 4]
        let decoded = try EQExchangeCodec.decode(data([optional], header: ["futureOptional": ["anything": true]]))
        XCTAssertEqual(decoded.schemes.count, 1)
        XCTAssertTrue(decoded.invalid.isEmpty)
        XCTAssertThrowsError(try EQExchangeCodec.decode(Data("{".utf8)))
        XCTAssertThrowsError(try EQExchangeCodec.decode(Data([0xff, 0xfe, 0x7b, 0])))
        let floatSchema = String(decoding: try data([entry()]), as: UTF8.self)
            .replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":1.0")
        XCTAssertThrowsError(try EQExchangeCodec.decode(Data(floatSchema.utf8)))
    }

    func test100And101SchemesAndExact256KiBBoundary() throws {
        let hundred = try data((0..<100).map { entry(name: "方案 \($0)") })
        XCTAssertEqual(try EQExchangeCodec.decode(hundred).schemes.count, 100)
        XCTAssertThrowsError(try EQExchangeCodec.decode(data((0..<101).map { entry(name: "方案 \($0)") })))
        let compact = try data([entry()], header: ["padding": ""])
        let json = String(decoding: compact, as: UTF8.self)
        let padded = json.replacingOccurrences(of: "\"padding\":\"\"", with:
            "\"padding\":\"" + String(repeating: "x", count: EQExchangeCodec.maximumBytes - compact.count) + "\"")
        let exact = Data(padded.utf8)
        XCTAssertEqual(exact.count, 256 * 1024)
        XCTAssertEqual(try EQExchangeCodec.decode(exact).schemes.count, 1)
        XCTAssertThrowsError(try EQExchangeCodec.decode(exact + Data([0x20])))
    }

    func testT1715SameIDNewContentGetsPreviewedUUIDDuplicatesDirectlyDeduplicate() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        let original = try await store.save(.newCurve(name: "已有"))
        let snapshot = try await store.snapshot()
        let before = try Data(contentsOf: fixture.primary)
        let document = try EQExchangeCodec.decode(data([
            entry(id: original.id, name: "不同内容", gain: 2),
            entry(id: UUID(), name: "已有"), entry(id: original.id, name: "不同内容", gain: 2)]))
        let preview = EQExchangeCodec.preview(document, library: snapshot.library)
        XCTAssertEqual(preview.duplicateCount, 2)
        XCTAssertEqual(preview.reassignedIDs, [original.id])
        let added = try XCTUnwrap(preview.additions.first)
        XCTAssertNotEqual(added.id, original.id)
        XCTAssertEqual(try Data(contentsOf: fixture.primary), before, "Preview/cancel do not mutate storage")
        guard case .imported(let imported) = try await EQExchangeCodec.confirm(preview, store: store) else {
            return XCTFail("Expected one atomic import")
        }
        XCTAssertEqual(imported, preview.additions, "The confirmed UUID must match the preview")
        let after = try await store.snapshot()
        XCTAssertEqual(after.library.schemes, [original, added])
        XCTAssertEqual(after.library.revision, snapshot.library.revision + 1)
    }

    func testIDCollisionWithinFileGetsNewUUIDAndNonCollidingIDIsPortable() throws {
        let id = UUID()
        let document = try EQExchangeCodec.decode(data([entry(id: id, name: "A"), entry(id: id, name: "B")]))
        let preview = EQExchangeCodec.preview(document, library: EqualizerLibrary())
        XCTAssertEqual(preview.additions[0].id, id)
        XCTAssertNotEqual(preview.additions[1].id, id)
        XCTAssertEqual(preview.reassignedIDs, [id])
    }

    func testAnyInvalidEntryMakesEntireBatchZeroWrites() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        _ = try await store.save(.newCurve(name: "已有"))
        let before = try await store.snapshot()
        let bytes = try Data(contentsOf: fixture.primary)
        let document = try EQExchangeCodec.decode(data([entry(name: "有效"), entry(name: "无效", gain: 7)]))
        let preview = EQExchangeCodec.preview(document, library: before.library)
        XCTAssertEqual(preview.additions.count, 1)
        XCTAssertEqual(preview.invalidCount, 1)
        XCTAssertFalse(preview.canImport)
        do { _ = try await EQExchangeCodec.confirm(preview, store: store); XCTFail("Invalid batch accepted") }
        catch { XCTAssertTrue(error is EQExchangeCodec.ExchangeError) }
        let after = try await store.snapshot()
        XCTAssertEqual(after.library, before.library)
        XCTAssertEqual(try Data(contentsOf: fixture.primary), bytes)
    }

    func testStalePreviewRecomputesAndRequiresSecondConfirmation() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        _ = try await store.save(.newCurve(name: "原有"))
        let before = try await store.snapshot()
        let document = try EQExchangeCodec.decode(data([entry(name: "A"), entry(name: "B")]))
        let old = EQExchangeCodec.preview(document, library: before.library)
        let concurrent = try await store.save(.newCurve(name: "A"))
        let bytes = try Data(contentsOf: fixture.primary)
        guard case .previewChanged(let latest) = try await EQExchangeCodec.confirm(old, store: store) else {
            return XCTFail("Stale preview must not commit")
        }
        XCTAssertEqual(try Data(contentsOf: fixture.primary), bytes)
        XCTAssertEqual(latest.duplicateCount, 1)
        XCTAssertEqual(latest.additions.map(\.name), ["B"])
        guard case .imported(let imported) = try await EQExchangeCodec.confirm(latest, store: store) else {
            return XCTFail("Recomputed preview should commit once")
        }
        let after = try await store.snapshot()
        XCTAssertEqual(after.library.schemes, before.library.schemes + [concurrent] + imported)
        XCTAssertEqual(after.library.revision, latest.libraryRevision + 1)
    }

    func testAtomicBatchFailureLeavesNoHalfImportAndCancelNeverCommits() async throws {
        let fixture = try LibraryTestFixture()
        let initial = fixture.store()
        _ = try await initial.save(.newCurve(name: "原有"))
        let before = try await initial.snapshot()
        let bytes = try Data(contentsOf: fixture.primary)
        let failing = fixture.store { if $0 == .temporaryVerified { throw CocoaError(.fileWriteUnknown) } }
        let preview = EQExchangeCodec.preview(try EQExchangeCodec.decode(data([entry(name: "A"), entry(name: "B")])), library: before.library)
        XCTAssertEqual(try Data(contentsOf: fixture.primary), bytes)
        do { _ = try await EQExchangeCodec.confirm(preview, store: failing); XCTFail("Injected failure ignored") }
        catch {}
        let reopened = try await fixture.store().snapshot()
        XCTAssertEqual(reopened.library, before.library)
        XCTAssertEqual(try Data(contentsOf: fixture.primary), bytes)
    }

    func testExportOnlySelectedContentAndFileRoundTrip() async throws {
        let fixture = try LibraryTestFixture()
        let store = fixture.store()
        let chosen = try await store.save(.newCurve(name: "  所选  "))
        _ = try await store.save(.newCurve(name: "未选"))
        let file = fixture.directory.appendingPathComponent("Selected.air5eq.json")
        try await EQExchangeFiles.shared.write([chosen], to: file)
        let document = try await EQExchangeFiles.shared.read(file)
        XCTAssertEqual(document.schemes.map(\.id), [chosen.id])
        XCTAssertEqual(document.schemes.map(\.name), [chosen.name])
        let library = try await store.snapshot()
        let reimport = EQExchangeCodec.preview(document, library: library.library)
        XCTAssertEqual(reimport.duplicateCount, 1)
        XCTAssertTrue(reimport.additions.isEmpty, "Export/reimport must preserve exact content rather than create a renamed duplicate")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(Set(root.keys), Set(["format", "schemaVersion", "profile", "schemes"]))
        let entries = try XCTUnwrap(root["schemes"] as? [[String: Any]])
        XCTAssertEqual(Set(entries[0].keys), Set(["id", "name", "frequenciesHz", "gainsDb"]))
        XCTAssertFalse(entries[0].keys.contains("revision"))
        let oversized = fixture.directory.appendingPathComponent("large.air5eq.json")
        try Data(repeating: 0x20, count: EQExchangeCodec.maximumBytes + 2).write(to: oversized)
        do { _ = try await EQExchangeFiles.shared.read(oversized); XCTFail("Oversize file accepted") }
        catch { XCTAssertTrue(error is EQExchangeCodec.ExchangeError) }
    }
}
