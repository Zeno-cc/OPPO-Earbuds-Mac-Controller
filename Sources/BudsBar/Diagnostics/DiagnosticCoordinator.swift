import Foundation
import BudsCore
import Observation

@MainActor
protocol DiagnosticDestinationClient: AnyObject {
    func chooseDestination() async -> URL?
}

enum DiagnosticExportPhase: Equatable {
    case idle, preparing, preview, choosingDestination, saving, saved, cancelled, failed
    var isBusy: Bool { self == .preparing || self == .choosingDestination || self == .saving }
    var message: String {
        switch self {
        case .idle: return L10n.t("普通导出仅含脱敏诊断，不含原始追踪")
        case .preparing: return L10n.t("正在生成诊断预览")
        case .preview: return L10n.t("请核对下方 JSON；保存将使用完全相同的内容")
        case .choosingDestination: return L10n.t("请选择诊断文件去向")
        case .saving: return L10n.t("正在保存本地诊断文件")
        case .saved: return L10n.t("本地诊断文件已保存")
        case .cancelled: return L10n.t("已取消保存，未写入诊断文件")
        case .failed: return L10n.t("诊断文件未保存，请重试或重新选择去向")
        }
    }
}

/// Window close never cancels app-owned observations or the pending file operation.
@Observable @MainActor
final class DiagnosticCoordinator {
    let store: DiagnosticStore
    private(set) var phase = DiagnosticExportPhase.idle
    private(set) var preview: DiagnosticExportPreview?
    private let exporter: any DiagnosticExportClient
    private let destination: any DiagnosticDestinationClient

    init(store: DiagnosticStore, exporter: any DiagnosticExportClient = DiagnosticExporter(),
         destination: any DiagnosticDestinationClient) {
        self.store = store; self.exporter = exporter; self.destination = destination
    }

    func preparePreview() async {
        guard !phase.isBusy else { return }
        phase = .preparing
        preview = nil
        let snapshot = store.snapshot()
        do {
            let result = try await exporter.prepare(snapshot)
            try Task.checkCancellation()
            preview = result
            phase = .preview
        } catch is CancellationError { phase = .cancelled }
        catch { phase = .failed }
    }

    func dismissPreview() {
        guard !phase.isBusy else { return }
        preview = nil; phase = .idle
    }

    func savePreview() async {
        guard let preview, !phase.isBusy else { return }
        phase = .choosingDestination
        guard let url = await destination.chooseDestination() else { phase = .cancelled; return }
        guard !Task.isCancelled else { phase = .cancelled; return }
        phase = .saving
        do {
            try await exporter.save(preview, to: url)
            // Atomic write already completed: cancellation cannot turn a real saved file into "not written".
            phase = .saved
        } catch is CancellationError { phase = .cancelled }
        catch { phase = .failed }
    }
}
