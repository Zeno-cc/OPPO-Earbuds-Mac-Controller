import SwiftUI

struct WhatsNewView: View {
    /// One width for every release panel, so the copy wraps predictably instead of being
    /// squeezed into a fixed window height.
    static let contentWidth: CGFloat = 400
    static let version = "1.8"
    static let title = "v\(version) 新功能"

    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing16) {
            HStack {
                EarbudsArtworkView(size: .hero)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Self.title)
                        .font(.title2.weight(.semibold))
                    Text("耳机场景，Mac 工作流")
                        .foregroundStyle(.secondary)
                }
            }

            feature("快捷指令", symbol: "command", detail: "应用已有场景、设置降噪或游戏模式、查看状态；设置等待真实结果。候选版系统发现与升级待验收。")
            feature("Mac 音频搭配", symbol: "speaker.wave.2", detail: "默认关闭；明确选择输入与输出后才应用。恢复跳过外部已改的字段，实际设备切换待验收。")
            feature("连接诊断", symbol: "stethoscope", detail: "分别查看蓝牙、控制通道和有效数据；先预览脱敏 JSON，再选择文件去向。")
            feature("场景与个人 EQ", symbol: "slider.horizontal.3", detail: "保留逐项确认、本地方案交换和草稿保护；部分完成会说明，重连不补发。")

            HStack {
                Spacer()
                Button("知道了", action: dismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: Self.contentWidth)
    }

    private func feature(_ title: String, symbol: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: PanelDesignTokens.spacing12) {
            Image(systemName: symbol)
                .frame(width: 22)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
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
