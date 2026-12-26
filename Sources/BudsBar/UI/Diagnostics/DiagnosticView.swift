import SwiftUI
import BudsCore
import AppKit

struct DiagnosticView: View {
    let coordinator: DiagnosticCoordinator
    let retryControl: (() -> Void)?
    let canRetryControl: () -> Bool
    let refreshInformation: (() -> Void)?
    let retryRequest: ((UUID) -> Void)?
    let canRetryRequest: (UUID) -> Bool
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(coordinator: DiagnosticCoordinator, retryControl: (() -> Void)? = nil,
         canRetryControl: @escaping () -> Bool = { true },
         refreshInformation: (() -> Void)? = nil, retryRequest: ((UUID) -> Void)? = nil,
         canRetryRequest: @escaping (UUID) -> Bool = { _ in false }, close: @escaping () -> Void = {}) {
        self.coordinator = coordinator; self.retryControl = retryControl
        self.canRetryControl = canRetryControl
        self.refreshInformation = refreshInformation; self.retryRequest = retryRequest
        self.canRetryRequest = canRetryRequest; self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
                Text(L10n.t("连接诊断")).font(.system(size: PanelDesignTokens.deviceNameSize, weight: .semibold))
                Text(L10n.t("蓝牙播放、耳机控制和有效数据分别显示；Mac 音频路由有独立结果。"))
                    .font(PanelDesignTokens.bodyFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, PanelDesignTokens.contentInset)
            .padding(.vertical, PanelDesignTokens.headerVerticalInset)
            PanelDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
                    if let preview = coordinator.preview { previewSection(preview) }
                    else { statusSections }
                }
                .padding(.horizontal, PanelDesignTokens.contentInset)
                .padding(.vertical, PanelDesignTokens.spacing12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            PanelDivider()
            footer
        }
        .background(.regularMaterial)
        .onExitCommand {
            if coordinator.preview != nil { coordinator.dismissPreview() } else { close() }
        }
        .onChange(of: coordinator.phase) { previous, current in
            guard previous != current, current != .choosingDestination else { return }
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: current.message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private var statusSections: some View {
        let status = coordinator.store.status
        return VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
            Group {
                Text(L10n.t("连接与数据")).font(PanelDesignTokens.sectionTitleFont)
                row(L10n.t("系统蓝牙"), status.systemBluetooth.label)
                row(L10n.t("厂商控制通道"), status.controlChannel.label)
                row(L10n.t("最近有效数据"), status.latestValidData.isUnknown ? L10n.t("未知") : evidence(status.latestValidData.source, status.latestValidData.asOf))
                Text(L10n.t("能播放声音不代表控制通道可用。历史观测不代表此刻实时状态。"))
                    .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                if let retryControl {
                    Button(L10n.t("重试控制连接"), action: retryControl)
                        .disabled(!canRetryControl() || status.controlChannel == .connecting)
                        .help(L10n.t("仅重试厂商控制通道，不默认断开蓝牙音频"))
                }
            }
            PanelDivider().padding(.vertical, PanelDesignTokens.spacing4)
            Text(L10n.t("最后观测到的电量")).font(PanelDesignTokens.sectionTitleFont)
            ForEach(status.battery, id: \.slot) { battery in
                VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
                    row(battery.slot.label, battery.percentage.value.map { "\($0)%" } ?? "未知")
                    Text(evidence(battery.percentage.source, battery.percentage.asOf)
                        + (battery.charging.value.map { $0 ? L10n.t(" · 充电中") : L10n.t(" · 未充电") } ?? L10n.t(" · 充电状态未知")))
                        .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
            PanelDivider().padding(.vertical, PanelDesignTokens.spacing4)
            Text(L10n.t("已知设备信息")).font(PanelDesignTokens.sectionTitleFont)
            row(L10n.t("型号"), status.model.value ?? L10n.t("未知"))
            Text(evidence(status.model.source, status.model.asOf)).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
            row(L10n.t("实际固件"), status.firmware.value ?? L10n.t("未知"))
            Text(evidence(status.firmware.source, status.firmware.asOf)).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
            row(L10n.t("刷新结果"), status.informationRefresh.label)
            if let refreshInformation {
                Button(L10n.t("刷新设备信息"), action: refreshInformation)
                    .disabled(status.informationRefresh == .loading || status.controlChannel != .ready)
            }
            PanelDivider().padding(.vertical, PanelDesignTokens.spacing4)
            Text(L10n.t("最近请求（耳机与音频结果分开）")).font(PanelDesignTokens.sectionTitleFont)
            if coordinator.store.recentRequests.isEmpty {
                Text(L10n.t("尚无请求记录")).foregroundStyle(.secondary)
            }
            ForEach(coordinator.store.recentRequests, id: \.id) { request in
                let event = request.event
                VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
                    row(event.feature.label + " · " + event.requestAlias, event.resultCode.label)
                    Text("阶段：\(event.stage.label) · 来源：\(event.source.label) · 发送：\(time(event.sentAt))")
                        .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary).textSelection(.enabled)
                    if let execution = event.executionResult {
                        Text("实际执行结果：\(execution.label)").font(PanelDesignTokens.captionFont)
                    }
                    if let done = event.completedCount, let total = event.totalCount {
                        Text("已完成 \(done)/\(total) 项").font(PanelDesignTokens.captionFont)
                    }
                    if let retryRequest, canRetryRequest(request.id) {
                        Button("手动重试\(event.feature.label)") { retryRequest(request.id) }
                            .help(L10n.t("明确重新提交一次；不会自动再发送设置"))
                    }
                }.accessibilityElement(children: .contain)
            }
            Text("最近保留 \(coordinator.store.eventCount) 条事件；已截取 \(coordinator.store.droppedEventCount) 条。原始追踪始终排除在普通导出之外。")
                .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func previewSection(_ preview: DiagnosticExportPreview) -> some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            Text(L10n.t("将保存的完整 JSON")).font(PanelDesignTokens.sectionTitleFont)
            Text("\(preview.data.count) 字节 · \(preview.eventCount) 条事件 · 截取 \(preview.droppedEventCount + preview.byteTruncatedEventCount) 条")
                .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
            Text(L10n.t("此预览已冻结。导出只保存下方内容；不含地址、路径、曲线名、原始追踪，也不会上传。"))
                .font(PanelDesignTokens.bodyFont).fixedSize(horizontal: false, vertical: true)
            Text(preview.json).font(.system(.caption, design: .monospaced))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(L10n.t("将保存的脱敏诊断 JSON"))
                .accessibilityValue(preview.json)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
            Text(coordinator.phase.message).font(PanelDesignTokens.bodyFont)
                .foregroundStyle(coordinator.phase == .failed ? Color.red : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .animation(MotionTokens.state(reduceMotion: reduceMotion), value: coordinator.phase)
            HStack {
                Button(L10n.t("关闭"), action: close).keyboardShortcut("w", modifiers: .command)
                Spacer()
                if coordinator.preview != nil {
                    Button(L10n.t("返回诊断")) { coordinator.dismissPreview() }
                        .disabled(coordinator.phase.isBusy).keyboardShortcut(.cancelAction)
                    Button(L10n.t("保存 JSON…")) { Task { await coordinator.savePreview() } }
                        .disabled(coordinator.phase.isBusy).keyboardShortcut("s", modifiers: .command)
                } else {
                    Button(L10n.t("导出诊断…")) { Task { await coordinator.preparePreview() } }
                        .disabled(coordinator.phase.isBusy).keyboardShortcut("e", modifiers: .command)
                }
            }
        }
        .padding(.horizontal, PanelDesignTokens.contentInset)
        .padding(.vertical, PanelDesignTokens.headerVerticalInset)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PanelDesignTokens.spacing12) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: PanelDesignTokens.spacing8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
            .help(title + "：" + value)
    }
    private func time(_ value: TimeInterval?) -> String {
        guard let value else { return L10n.t("未知") }
        return value < 0 ? String(format: L10n.t("诊断开始前 %.1f 秒"), -value)
            : String(format: L10n.t("诊断开始后 %.1f 秒"), value)
    }
    private func evidence(_ source: DiagnosticSource, _ asOf: TimeInterval?) -> String {
        "来源：\(source.label) · 最后观察：\(time(asOf))"
    }
}
