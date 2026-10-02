import SwiftUI

struct WhatsNewView: View {
    /// One width for every release panel, so the copy wraps predictably instead of being
    /// squeezed into a fixed window height.
    static let contentWidth: CGFloat = 400
    static let version = "1.7"
    static let title = "v\(version) 新功能"

    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing16) {
            HStack {
                EarbudsArtworkView(size: .hero)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Self.title)
                        .font(.title2.weight(.semibold))
                    Text("常用场景，个人 EQ")
                        .foregroundStyle(.secondary)
                }
            }

            feature("一键场景", symbol: "slider.horizontal.3", detail: "组合降噪、EQ 和游戏模式，每项可保持；收藏场景随手应用。")
            feature("逐项确认", symbol: "checkmark.circle", detail: "EQ、降噪、游戏模式按顺序确认；失败停下并保留已完成结果。")
            feature("个人 EQ 方案", symbol: "internaldrive", detail: "在 Mac 上管理方案，预览导入并导出分享；保存本地不会自动写入耳机。")
            feature("保留编辑草稿", symbol: "square.and.pencil", detail: "耳机曲线变化时先保留草稿，由你决定载入、另存或核对后提交。")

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
