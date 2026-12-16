import SwiftUI

struct NoiseHelpPopover: View {
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("降噪说明")
        .accessibilityLabel("降噪说明")
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
                SectionHeader("降噪说明")

                helpItem("降噪", detail: "降低环境噪声。")
                helpItem("通透", detail: "让周围声音自然进入。")
                helpItem("关闭", detail: "关闭主动降噪与通透模式。")
            }
            .padding(PanelDesignTokens.contentInset)
            .frame(width: 260)
        }
    }

    private func helpItem(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PanelDesignTokens.spacing8) {
            Text(title)
                .font(PanelDesignTokens.bodyFont.weight(.medium))
                .fixedSize()
            Text(detail)
                .font(PanelDesignTokens.bodyFont)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
