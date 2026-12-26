import AppKit
import BudsCore
import SwiftUI

struct AudioRouteView: View {
    @Bindable var coordinator: AudioRouteCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var changingEnabled = false
    let close: () -> Void

    private var status: String {
        Self.status(for: coordinator)
    }
    @MainActor
    static func status(for coordinator: AudioRouteCoordinator) -> String {
        guard coordinator.enabled else { return L10n.t("功能已关闭；开启后只展示和监听设备。") }
        if let error = coordinator.error, error != coordinator.receipt?.error { return error.message }
        return coordinator.receipt?.summary ?? coordinator.error?.message
            ?? L10n.t("选择输入和输出，确认耳机对应项后应用。")
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.t("Mac 音频")).font(.system(size: PanelDesignTokens.deviceNameSize, weight: .semibold))
                Spacer()
                Toggle(L10n.t("启用音频搭配"), isOn: Binding(get: { coordinator.enabled }, set: { enabled in
                    changingEnabled = true
                    Task { await coordinator.setEnabled(enabled); changingEnabled = false }
                }))
                .toggleStyle(.switch)
                .disabled(changingEnabled)
            }
            .padding(.horizontal, PanelDesignTokens.contentInset)
            .padding(.vertical, PanelDesignTokens.headerVerticalInset)
            PanelDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
                    VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
                        Text(L10n.t("系统默认设备（最近观测）")).font(PanelDesignTokens.sectionTitleFont)
                        current(.input)
                        current(.output)
                    }
                    PanelDivider()
                    VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
                        Text(L10n.t("选择搭配")).font(PanelDesignTokens.sectionTitleFont)
                        selector(.input)
                        selector(.output)
                        if let uid = coordinator.selectedOutputUID,
                           let device = coordinator.snapshot.device(uid) {
                            Text(L10n.pick(zh: "所选输出：\(device.name)", en: "Selected output: \(device.name)", ru: "Выбранный вывод: \(device.name)"))
                                .textSelection(.enabled)
                                .accessibilityLabel("所选输出，\(device.name)")
                            if coordinator.confirmedOutputUID == uid {
                                Label(L10n.t("已确认此 UID 对应你的耳机"), systemImage: "checkmark.circle")
                                    .foregroundStyle(.secondary)
                            } else {
                                Button(L10n.t("确认此输出是我的耳机")) { coordinator.confirmSelectedOutput() }
                                    .disabled(!coordinator.enabled || coordinator.isRunning || !device.isAvailable(for: .output))
                                    .help(L10n.t("请通过系统设备列表核对所选项；确认会保存这个 UID，不按名称猜测。"))
                            }
                        }
                        if coordinator.enabled, let issue = coordinator.selectionError {
                            Label(issue.message, systemImage: "info.circle")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let receipt = coordinator.receipt {
                        PanelDivider()
                        VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
                            Text(receipt.restoringRequestID == nil ? L10n.t("应用结果") : L10n.t("恢复结果")).font(PanelDesignTokens.sectionTitleFont)
                            field(receipt.input)
                            field(receipt.output)
                        }
                    }
                    PanelDivider()
                    Text(L10n.t("部分应用会固定自己的输入设备。应用搭配后，请在目标应用内核对音频设置。这里不改变系统提示音输出，也不停止会议或录音。"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.t("若结果未确认，请先核对系统音频设置，再决定是否重新应用。"))
                        .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PanelDesignTokens.contentInset)
                .padding(.vertical, PanelDesignTokens.spacing12)
            }
            PanelDivider()
            VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
                HStack(alignment: .top, spacing: PanelDesignTokens.rowSpacing) {
                    if coordinator.isRunning || changingEnabled { ProgressView().controlSize(.small) }
                    Text(status)
                        .foregroundStyle(coordinator.error == nil ? Color.primary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : MotionTokens.feedback, value: status)
                }
                HStack {
                    Button(L10n.t("关闭"), action: close).keyboardShortcut(.cancelAction)
                    Spacer()
                    if coordinator.isRunning {
                        Button(L10n.t("停止后续设置")) { coordinator.cancel() }
                    }
                    Button(L10n.t("恢复上次搭配")) { _ = coordinator.restore() }
                        .disabled(!coordinator.canRestore || changingEnabled)
                        .help(L10n.t("只恢复本次实际改过、当前仍是本次结果且原设备可用的字段。"))
                    Button(L10n.t("应用搭配")) { _ = coordinator.apply() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(coordinator.selectionError != nil || !coordinator.isMonitoring
                                  || coordinator.isRunning || changingEnabled)
                }
            }
            .padding(.horizontal, PanelDesignTokens.contentInset)
            .padding(.vertical, PanelDesignTokens.headerVerticalInset)
        }
        .background {
            if reduceTransparency { Color(nsColor: .windowBackgroundColor) }
            else { Rectangle().fill(.regularMaterial) }
        }
        .onChange(of: status) { previous, current in
            guard previous != current else { return }
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: current, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private func current(_ direction: AudioRouteDirection) -> some View {
        let uid = coordinator.snapshot.current(direction)
        let device = coordinator.snapshot.device(uid)
        return HStack(alignment: .top) {
            Text(L10n.pick(zh: "默认\(direction.title)", en: "Default \(direction.title)", ru: "\(direction.title)"))
                .foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
            Text(coordinator.enabled ? (device?.name ?? L10n.t("未知或不可用")) : L10n.t("未读取（功能关闭）"))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .help(device?.name ?? L10n.t("没有可用的系统观测"))
        }
    }
    private func selector(_ direction: AudioRouteDirection) -> some View {
        let selected = direction == .input ? coordinator.selectedInputUID : coordinator.selectedOutputUID
        let devices = coordinator.snapshot.devices.filter { $0.isAvailable(for: direction) }
        return VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
            Picker("\(direction.title)设备", selection: Binding<String?>(get: {
                direction == .input ? coordinator.selectedInputUID : coordinator.selectedOutputUID
            }, set: {
                if direction == .input { coordinator.selectInput($0) } else { coordinator.selectOutput($0) }
            })) {
                Text(L10n.t("请选择设备")).tag(Optional<String>.none)
                if let selected, !devices.contains(where: { $0.uid == selected }) {
                    Text(L10n.t("已保存的设备不可用，请重新选择")).tag(Optional(selected))
                }
                ForEach(devices) { device in
                    Text(device.name + (devices.filter { $0.name == device.name }.count > 1 ? " · \(device.uid)" : ""))
                        .tag(Optional(device.uid))
                        .help(device.name + "\n" + device.uid)
                        .accessibilityLabel(device.name + L10n.t("，设备标识 ") + device.uid)
                }
            }
            .disabled(!coordinator.enabled || !coordinator.isMonitoring || coordinator.isRunning)
            if direction == .input, let device = coordinator.snapshot.device(selected) {
                Text(device.name).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else if devices.isEmpty, coordinator.enabled {
                Text(L10n.pick(zh: "当前没有可用的\(direction.title)设备。", en: "No available \(direction.title) devices.", ru: "Нет доступных устройств (\(direction.title))."))
                    .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
            }
        }
    }
    private func field(_ value: AudioRouteFieldReceipt) -> some View {
        let detail: String = switch value.phase {
        case .planned: L10n.t("等待前一步")
        case .unchanged: L10n.t("无需修改")
        case .sending: L10n.t("正在发送设置")
        case .waiting: L10n.t("已发送，等待监听与读回")
        case .confirmed: L10n.t("已确认")
        case .unconfirmed: L10n.t("已发送但未确认")
        case .failed: L10n.t("设置失败")
        case .skipped: L10n.t("未修改")
        }
        return VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
            Text("\(value.direction.title)：\(detail)")
            if let issue = value.error {
                Text(issue.message).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
