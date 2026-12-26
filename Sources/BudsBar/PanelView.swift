import SwiftUI
import BudsCore

struct PanelView: View {
    @Bindable var buds: Buds
    let scenes: SceneCoordinator
    let panelBattery: PanelBatteryPresentation
    let manageScenes: () -> Void
    let applyScene: (SceneDefinition) -> Void

    var refreshOnAppear = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var headerHeight: CGFloat = 0
    @State private var errorHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DeviceHeaderView(buds: buds)
                .environment(panelBattery)
                .padding(.horizontal, PanelDesignTokens.contentInset)
                .padding(.vertical, PanelDesignTokens.headerVerticalInset)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    updateMeasuredHeight(headerHeight, to: height) { headerHeight = $0 }
                }

            if let error = buds.lastError {
                InlineErrorBanner(message: error, retry: retryCurrentState)
                    .padding(.horizontal, PanelDesignTokens.contentInset)
                    .padding(.bottom, PanelDesignTokens.sectionSpacing)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        updateMeasuredHeight(errorHeight, to: height) { errorHeight = $0 }
                    }
            }

            PanelDivider()

            contentViewport
            RepositoryFooter()
        }
        .frame(width: PanelDesignTokens.width)
        .frame(maxHeight: PanelDesignTokens.maximumHeight + RepositoryDestination.footerHeight, alignment: .top)
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .clipped()
        .onAppear {
            guard refreshOnAppear else { return }
            buds.refreshConnectionState()
            buds.refreshBattery()
            buds.refreshSoundFeatures(force: true)
            buds.refreshLaunchAtLoginState()
        }
    }

    private var contentViewport: some View {
        ScrollView(.vertical) {
            content
                .padding(.horizontal, PanelDesignTokens.contentInset)
                .padding(.vertical, PanelDesignTokens.sectionSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    updateMeasuredHeight(contentHeight, to: height) { contentHeight = $0 }
                }
        }
        .scrollIndicators(isContentOverflowing ? .automatic : .never)
        .scrollDisabled(!isContentOverflowing)
        .frame(height: viewportHeight)
        .clipped()
        .accessibilityLabel(L10n.t("耳机控制"))
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            SceneSection(buds: buds, coordinator: scenes, manage: manageScenes, apply: applyScene)
            PanelDivider()
            if buds.isConnected {
                let supportsSound = buds.supportsEqualizer || buds.supportsGameMode

                VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
                    if buds.supportsNoiseControl {
                        NoiseControlSection(buds: buds)
                    }

                    if buds.supportsNoiseControl && supportsSound {
                        PanelDivider()
                    }

                    if supportsSound {
                        SoundSection(buds: buds)
                    }

                    if buds.supportsX4Features {
                        PanelDivider()
                        X4FeaturesSection(buds: buds)
                    }

                    if !buds.supportsNoiseControl && !supportsSound {
                        unsupportedDeviceNote
                    }
                }
                .transition(contentTransition)
            } else {
                disconnectedNote
                    .transition(contentTransition)
            }
        }
    }

    private var unsupportedDeviceNote: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
            Label(L10n.t("此型号尚未适配控制功能"), systemImage: "info.circle")
                .font(.callout.weight(.medium))
            Text(L10n.t("当前仍会显示耳机能够上报的电量，但不会发送降噪等型号专用命令。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var disconnectedNote: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            Text(disconnectedMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(disconnectedMessage)
            Button {
                buds.onCustomEqualizerRequested?()
            } label: {
                Label(L10n.t("Mac 本地 EQ 方案"), systemImage: "internaldrive")
            }
            .buttonStyle(.borderless)
            .help(L10n.t("离线编辑和保存方案；连接 Air5 Pro 后再应用"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disconnectedMessage: String {
        if buds.requiresDeviceSelection {
            return L10n.t("检测到多副兼容耳机，请从上方列表选择要控制的设备。")
        }
        if buds.isPaired {
            return L10n.t("请将耳机从充电盒中取出，然后点击连接。")
        }
        return L10n.t("没有找到支持此协议的已配对耳机。请先在蓝牙设置中配对 OPPO 耳机。")
    }

    private var effectiveErrorHeight: CGFloat {
        buds.lastError == nil ? 0 : errorHeight
    }

    private var maximumViewportHeight: CGFloat {
        max(
            1,
            PanelDesignTokens.maximumHeight - headerHeight - effectiveErrorHeight - 1)
    }

    private var viewportHeight: CGFloat {
        min(max(contentHeight, 1), maximumViewportHeight)
    }

    private var isContentOverflowing: Bool {
        contentHeight > maximumViewportHeight + 0.5
    }

    private var contentTransition: AnyTransition {
        .opacity.animation(reduceMotion ? MotionTokens.feedback : .easeOut(duration: MotionTokens.standard))
    }

    private func updateMeasuredHeight(
        _ current: CGFloat, to newValue: CGFloat, assign: (CGFloat) -> Void
    ) {
        guard abs(current - newValue) > 0.5 else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            assign(newValue)
        }
    }

    private func retryCurrentState() {
        buds.refreshConnectionState()
        if buds.isConnected {
            buds.refreshBattery(force: true)
            buds.refreshSoundFeatures(force: true)
            if buds.supportsDeviceInformation {
                buds.refreshDeviceInformation()
            }
        } else if buds.isPaired {
            buds.connect()
        }
    }
}
