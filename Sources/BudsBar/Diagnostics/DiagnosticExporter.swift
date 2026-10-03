import Foundation

enum DiagnosticExportError: Error { case metadataTooLarge, encodingFailed, saveFailed }

struct DiagnosticExportPreview: Equatable, Sendable {
    let data: Data
    let json: String
    let eventCount: Int
    let droppedEventCount: Int
    let byteTruncatedEventCount: Int
    var truncated: Bool { droppedEventCount > 0 || byteTruncatedEventCount > 0 }
}

protocol DiagnosticExportClient: Sendable {
    func prepare(_ snapshot: DiagnosticSnapshot) async throws -> DiagnosticExportPreview
    func save(_ preview: DiagnosticExportPreview, to url: URL) async throws
}

/// No filesystem read or system-log collection. Only immutable structured snapshots enter this client.
struct DiagnosticExporter: DiagnosticExportClient {
    static let byteLimit = 2 * 1024 * 1024
    let maximumBytes: Int
    init(maximumBytes: Int = Self.byteLimit) { self.maximumBytes = min(maximumBytes, Self.byteLimit) }

    @concurrent
    func prepare(_ snapshot: DiagnosticSnapshot) async throws -> DiagnosticExportPreview {
        try Task.checkCancellation()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var snapshot = snapshot
        if snapshot.events.count > DiagnosticStore.eventLimit {
            let count = snapshot.events.count - DiagnosticStore.eventLimit
            snapshot.events.removeFirst(count)
            snapshot.droppedEventCount += count
        }
        while true {
            try Task.checkCancellation()
            let data: Data
            do { data = try encoder.encode(snapshot) }
            catch { throw DiagnosticExportError.encodingFailed }
            if data.count <= maximumBytes {
                guard let json = String(data: data, encoding: .utf8) else { throw DiagnosticExportError.encodingFailed }
                return DiagnosticExportPreview(data: data, json: json, eventCount: snapshot.events.count,
                    droppedEventCount: snapshot.droppedEventCount, byteTruncatedEventCount: snapshot.byteTruncatedEventCount)
            }
            guard !snapshot.events.isEmpty else { throw DiagnosticExportError.metadataTooLarge }
            // Discard oldest events deterministically; the final encoded UTF-8 byte count is authoritative.
            let drop = max(1, snapshot.events.count / 4)
            snapshot.events.removeFirst(drop)
            snapshot.byteTruncatedEventCount += drop
        }
    }

    @concurrent
    func save(_ preview: DiagnosticExportPreview, to url: URL) async throws {
        try Task.checkCancellation()
        do { try preview.data.write(to: url, options: .atomic) }
        catch { throw DiagnosticExportError.saveFailed } // Never propagate a destination path/error string.
    }
}
