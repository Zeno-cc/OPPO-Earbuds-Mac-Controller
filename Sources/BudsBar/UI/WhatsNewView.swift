import SwiftUI
import BudsCore

struct WhatsNewView: View {
    /// One width for every release panel, so the copy wraps predictably instead of being
    /// squeezed into a fixed window height.
    static let contentWidth: CGFloat = 400
    static let version = "1.8.0"
    static var title: String {
        L10n.pick(zh: "v\(version) 新功能", en: "What's New in v\(version)", ru: "Что нового в v\(version)")
    }

    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing12) {
            HStack(spacing: PanelDesignTokens.spacing12) {
                EarbudsArtworkView(size: .compact)
                VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
                    Text(Self.title)
                        .font(.system(size: PanelDesignTokens.deviceNameSize, weight: .semibold))
                    Text(L10n.t("声音有回应"))
                        .foregroundStyle(.secondary)
                }
            }

            feature(L10n.t("降噪与通透"), symbol: "waveform", detail: L10n.t("耳机确认切换后，降噪波纹向内收，通透波纹向外展开。"))
            feature(L10n.t("重连与电量"), symbol: "earbuds", detail: L10n.t("重新连上时，双耳图标轻轻靠拢。电量条随读数填充，充电时闪过一道亮光。"))
            feature(L10n.t("调整 EQ"), symbol: "slider.horizontal.3", detail: L10n.t("拖动滑块，曲线跟着变化。松手时，曲线像琴弦一样轻颤。"))
            feature(L10n.t("场景进度"), symbol: "checkmark.circle", detail: L10n.t("逐项查看执行结果。全部满足后才显示勾号。选择床形图标可指定睡眠动效。"))

            PanelDivider()
            HStack {
                Spacer()
                Button(L10n.t("知道了"), action: dismiss)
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
