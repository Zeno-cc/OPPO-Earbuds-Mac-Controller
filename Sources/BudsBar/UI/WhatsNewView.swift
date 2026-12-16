import SwiftUI

struct WhatsNewView: View {
    /// One width for every release panel, so the copy wraps predictably instead of being
    /// squeezed into a fixed window height.
    static let contentWidth: CGFloat = 400
    static let version = "1.7.0"
    static let title = "v\(version) 新功能"

    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing12) {
            HStack(spacing: PanelDesignTokens.spacing12) {
                EarbudsArtworkView(size: .compact)
                VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
                    Text(Self.title)
                        .font(.system(size: PanelDesignTokens.deviceNameSize, weight: .semibold))
                    Text("耳机场景，Mac 工作流")
                        .foregroundStyle(.secondary)
                }
            }

            feature("快捷指令", symbol: "command", detail: "公开版不支持快捷指令。可在菜单栏应用场景、切换降噪和游戏模式。使用有效 Apple 开发证书自行签名后，可尝试使用快捷指令。")
            feature("Mac 音频搭配", symbol: "speaker.wave.2", detail: "按需绑定 Mac 的输入和输出设备。恢复时保留你手动更改的选择。")
            feature("连接诊断", symbol: "stethoscope", detail: "分别查看蓝牙、控制通道和有效数据；先预览脱敏 JSON，再选择文件去向。")
            feature("场景与个人 EQ", symbol: "slider.horizontal.3", detail: "保存常用设置为场景，逐项查看应用结果。个人 EQ 支持导入、导出和草稿保护。")

            PanelDivider()
            HStack {
                Spacer()
                Button("知道了", action: dismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, PanelDesignTokens.contentInset)
        .padding(.vertical, PanelDesignTokens.spacing12)
        .frame(width: Self.contentWidth)
    }

    private func feature(_ title: String, symbol: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: PanelDesignTokens.spacing12) {
            Image(systemName: symbol)
                .frame(width: 22)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PanelDesignTokens.sectionTitleFont)
                Text(detail)
                    .font(PanelDesignTokens.bodyFont)
                    .foregroundStyle(.secondary)
                    // Wrap onto as many lines as the copy needs; a fixed panel height must
                    // never truncate a release note into an ellipsis.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
