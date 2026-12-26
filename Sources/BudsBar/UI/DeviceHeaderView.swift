import BudsCore
import SwiftUI

struct DeviceHeaderView: View {
    @Bindable var buds: Buds
    @State private var isMorePresented = false
    @State private var isMoreHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
            HStack(spacing: PanelDesignTokens.spacing8) {
                EarbudsArtworkView(size: .compact)

                VStack(alignment: .leading, spacing: 2) {
                    deviceName
                    HStack(spacing: PanelDesignTokens.spacing8) {
                        connectionStatus

                        if buds.isBusy {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel(connectionSummary)
                        }

                        if !buds.isConnected {
                            Button(L10n.t("连接")) { buds.connect() }
                                .buttonStyle(.glassProminent)
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(
                                    buds.isBusy || !buds.isPaired || buds.requiresDeviceSelection)
                                .accessibilityLabel(L10n.t("连接耳机"))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                moreButton
            }

            Group {
                if buds.isConnected {
                    BatteryStripView(buds: buds)
                        .transition(.opacity.animation(MotionTokens.feedback))
                }
            }
        }
    }

    @ViewBuilder
    private var deviceName: some View {
        if buds.availableDevices.count > 1 && !buds.isDeviceSelectionLocked {
            Menu {
                ForEach(buds.availableDevices) { device in
                    Button {
                        buds.selectDevice(address: device.id)
                    } label: {
                        if device.id == buds.selectedDeviceAddress {
                            Label(device.name, systemImage: "checkmark")
                        } else {
                            Text(device.name)
                        }
                    }
                }
            } label: {
                deviceNameLabel(withChevron: true)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .disabled(buds.isBusy)
            .layoutPriority(1)
            .accessibilityLabel("选择耳机，当前为\(buds.name)")
        } else {
            deviceNameLabel(withChevron: false)
                .layoutPriority(1)
                .accessibilityLabel("设备名称，\(buds.name)")
        }
    }

    private func deviceNameLabel(withChevron: Bool) -> some View {
        HStack(spacing: PanelDesignTokens.spacing4) {
            Text(buds.name)
                .font(.system(size: PanelDesignTokens.deviceNameSize, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(buds.name)
            if withChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var connectionStatus: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connectionColor)
                .frame(width: 6, height: 6)
            Text(connectionSummary)
                .lineLimit(1)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(connectionColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(connectionColor.opacity(0.12), in: .capsule)
        .contentTransition(.opacity)
        .animation(MotionTokens.feedback, value: connectionSummary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("连接状态，\(connectionSummary)")
    }

    private var connectionColor: Color {
        if buds.isBusy { return .orange }
        if buds.isConnected { return .green }
        return .secondary
    }

    private var connectionSummary: String {
        if buds.requiresDeviceSelection { return L10n.t("请选择设备") }
        if buds.isConnected && !buds.isBusy { return L10n.t("已连接") }
        guard buds.isPaired else { return L10n.t("未配对") }
        if buds.isBusy { return buds.isSwitchedOff ? L10n.t("正在断开") : L10n.t("正在连接") }
        return L10n.t("未连接")
    }

    private var moreButton: some View {
        let highlighted = isMoreHovered || isMorePresented

        return Button {
            isMorePresented.toggle()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: PanelDesignTokens.moreButtonSymbolSize, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(
                    width: PanelDesignTokens.moreButtonVisualSize,
                    height: PanelDesignTokens.moreButtonVisualSize)
                .background {
                    Capsule()
                        .fill(.thinMaterial)
                        .opacity(highlighted ? 1 : 0)
                        .overlay {
                            Capsule()
                                .stroke(
                                    Color.primary.opacity(PanelDesignTokens.hairlineOpacity),
                                    lineWidth: 1)
                                .opacity(highlighted ? 1 : 0)
                        }
                }
        }
        .buttonStyle(PanelPressButtonStyle(showsHover: false))
        .frame(width: PanelDesignTokens.moreButtonHitSize, height: PanelDesignTokens.moreButtonHitSize)
        .contentShape(.rect)
        .onHover { isMoreHovered = $0 }
        .animation(MotionTokens.feedback, value: highlighted)
        .accessibilityLabel(L10n.t("详情"))
        .help(L10n.t("详情"))
        .popover(
            isPresented: $isMorePresented,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .top
        ) {
            MoreOptionsView(buds: buds)
        }
    }
}

private struct MoreOptionsView: View {
    @AppStorage(HUDStyle.defaultsKey) private var hudStyle: HUDStyle = .automatic
    @Bindable var buds: Buds

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: PanelDesignTokens.inspectorGroupSpacing) {
                if buds.supportsDeviceInformation {
                    inspectorGroup(L10n.t("设备")) {
                        deviceInformation
                        DeviceInformationRefreshButton(
                            state: buds.deviceInformationRefresh,
                            isConnected: buds.isConnected,
                            refresh: { _ = buds.refreshDeviceInformation() })
                    }
                }

                inspectorGroup(L10n.t("连接")) {
                    if buds.isConnected {
                        Button {
                            buds.disconnect()
                        } label: {
                            Label(L10n.t("断开连接"), systemImage: "power")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(.red)
                    } else {
                        Button {
                            buds.connect()
                        } label: {
                            Label(L10n.t("连接耳机"), systemImage: "link")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(Color.accentColor)
                        .disabled(
                            buds.isBusy || !buds.isPaired || buds.requiresDeviceSelection)
                    }
                }

                inspectorGroup(L10n.t("Mac 工作流")) {
                    Button { buds.onMacAudioRequested?() } label: {
                        Label(L10n.t("Mac 音频"), systemImage: "speaker.wave.2")
                    }
                    .buttonStyle(.borderless)
                    Button { buds.onDiagnosticsRequested?() } label: {
                        Label(L10n.t("连接诊断"), systemImage: "stethoscope")
                    }
                    .buttonStyle(.borderless)
                }

                inspectorGroup(L10n.t("偏好")) {
                    HStack {
                        Text(L10n.pick(zh: L10n.t("语言"), en: "Language", ru: "Язык"))
                            .font(.callout)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { LocalizationStore.shared.language },
                            set: { LocalizationStore.shared.language = $0 }))
                        {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .frame(maxWidth: 120)
                    }
                    settingRow(L10n.t("显示 Dock 图标"), isOn: Binding(
                        get: { buds.dockIconEnabled },
                        set: { buds.setDockIconEnabled($0) }))
                        .help(L10n.t("关闭后仍可从菜单栏打开设置"))
                    settingRow(L10n.t("开机自动启动"), isOn: Binding(
                        get: { buds.launchesAtLogin },
                        set: { buds.setLaunchAtLogin($0) }))
                    settingRow(L10n.t("低电量通知"), isOn: Binding(
                        get: { buds.lowBatteryNotificationsEnabled },
                        set: { buds.setLowBatteryNotifications($0) }))
                }

                inspectorGroup(L10n.t("连接体验")) {
                    Picker(L10n.t("提示样式"), selection: Binding(
                        get: { hudStyle },
                        set: { HUDStyle.current = $0 }
                    )) {
                        ForEach(HUDStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .help(L10n.t("自动模式在刘海屏贴顶显示，在其他屏幕顶部悬浮。"))
                    settingRow(L10n.t("连接状态浮窗"), isOn: Binding(
                        get: { buds.connectHUDEnabled },
                        set: { buds.setConnectHUDEnabled($0) }))
                    settingRow(L10n.t("重新连接浮窗"), isOn: Binding(
                        get: { buds.reconnectHUDEnabled },
                        set: { buds.setReconnectHUDEnabled($0) }))
                    settingRow(L10n.t("意外断开浮窗"), isOn: Binding(
                        get: { buds.unexpectedDisconnectHUDEnabled },
                        set: { buds.setUnexpectedDisconnectHUDEnabled($0) }))
                }

                inspectorGroup(L10n.t("菜单栏")) {
                    settingRow(L10n.t("显示 L / R / C 电量"), isOn: Binding(
                        get: { buds.menuBarBatteryEnabled },
                        set: { buds.setMenuBarBatteryEnabled($0) }))
                        .help(L10n.t("耳机电量固定显示左右耳与充电盒；未读到的槽位显示 “—”，不会用合并电量推断。"))
                }

                inspectorGroup(L10n.t("快速控制")) {
                    HotKeyRecorderRow(buds: buds)
                    Text(L10n.t("Option + 点击菜单栏图标始终可用；右键可打开完整菜单。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
                    HStack {
                        SectionHeader(L10n.t("关于"))
                        Spacer()
                        SoftwareUpdateButton()
                    }
                    HStack {
                        Button(WhatsNewView.title) { buds.showWhatsNew() }
                            .buttonStyle(.borderless)
                        Spacer()
                        Button(L10n.t("退出")) { NSApplication.shared.terminate(nil) }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                    }
                    .font(PanelDesignTokens.bodyFont)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(PanelDesignTokens.contentInset)
        }
        .frame(width: PanelDesignTokens.inspectorWidth)
        .frame(maxHeight: PanelDesignTokens.inspectorMaximumHeight)
        .scrollIndicators(.automatic)
        .presentationBackground(.thinMaterial)
    }

    private func inspectorGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
            SectionHeader(title)
            VStack(alignment: .leading, spacing: PanelDesignTokens.inspectorRowSpacing) {
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var deviceInformation: some View {
        switch buds.deviceInformationFeature {
        case .ready(let information):
            LabeledContent(L10n.t("型号"), value: information.modelIdentifier.value)
                .font(PanelDesignTokens.bodyFont)
            LabeledContent(L10n.t("固件"), value: information.firmwareVersion.value)
                .font(PanelDesignTokens.bodyFont)
        case .loading:
            Label(L10n.t("正在读取设备信息…"), systemImage: "arrow.triangle.2.circlepath")
                .font(PanelDesignTokens.bodyFont)
                .foregroundStyle(.secondary)
        case .failed(let message):
            // The refresh row already shows this query's failure, including without cache.
            if case .failed = buds.deviceInformationRefresh {
                EmptyView()
            } else {
                Text(message)
                    .font(PanelDesignTokens.bodyFont)
                    .foregroundStyle(.secondary)
            }
        case .unknown:
            Text(L10n.t("设备信息尚未读取"))
                .font(PanelDesignTokens.bodyFont)
                .foregroundStyle(.secondary)
        case .unsupported:
            EmptyView()
        }
    }

    private func settingRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: PanelDesignTokens.spacing12) {
            Text(title)
                .font(PanelDesignTokens.bodyFont)
            Spacer(minLength: PanelDesignTokens.spacing8)
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel(title)
        }
        .frame(minHeight: PanelDesignTokens.inspectorRowMinHeight)
    }
}
