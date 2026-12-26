import BudsCore
import SwiftUI

@MainActor @Observable
final class PanelBatteryPresentation {
    private(set) var instance: UInt64 = 0
    private(set) var visible = false

    func didShow() {
        guard !visible else { return }
        instance &+= 1
        visible = true
    }

    func didClose() { visible = false }
}

struct BatteryStripView: View {
    @Environment(PanelBatteryPresentation.self) private var panel
    @Bindable var buds: Buds
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let thresholds = BatteryLiquid.policy
    private static let barWidth: CGFloat = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            batteryContent
            let earState = EarStatePresentation(placement: buds.placement)
            if earState.left != nil || earState.right != nil {
                HStack {
                    Text(earState.left ?? L10n.t("左耳 · 状态待确认"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentTransition(.opacity)
                        .animation(MotionTokens.feedback, value: earState.left)
                    Text(earState.right ?? L10n.t("右耳 · 状态待确认"))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .contentTransition(.opacity)
                        .animation(MotionTokens.feedback, value: earState.right)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .modifier(PresentationClock(input: ResponseInput(
            instance: panel.instance, device: buds.selectedDeviceAddress,
            generation: buds.connectionGeneration,
            visible: panel.visible && buds.isConnected, reconnect: false, reduced: reduceMotion,
            items: buds.batteryPresentation.items)))
    }

    @ViewBuilder
    private var batteryContent: some View {
        let items = buds.batteryPresentation.items
        if items.isEmpty {
            batteryStatus
        } else {
            HStack(spacing: PanelDesignTokens.spacing8) {
                ForEach(items) { item in
                    batteryItem(item)
                }
                if !items.contains(where: { $0.kind == .enclosure }) {
                    Text(L10n.t("盒 —"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(L10n.t("充电盒电量未知"))
                        .help(L10n.t("充电盒电量未知"))
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func batteryItem(_ item: BatteryPresentation.Item) -> some View {
        let level = item.reading.level
        let isCharging = item.reading.isCharging == true
        let isStowed = item.placement == .inCase
        let accessibilityDescription = level.map {
            "\(item.accessibilityName)电量\($0)%\(isCharging ? L10n.t("，正在充电") : "")"
                + (isStowed ? L10n.t("，位于充电盒内") : "")
        } ?? "\(item.accessibilityName)电量未知"

        return HStack(spacing: PanelDesignTokens.spacing4) {
            HStack(spacing: PanelDesignTokens.spacing4) {
                Text(item.label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.green)
                }
            }
            if let level {
                let lowColor: Color? = level <= Self.thresholds.criticalThreshold
                    ? .red : (level <= Self.thresholds.warningThreshold ? .orange : nil)
                Text("\(level)%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(lowColor ?? (isStowed ? Color.secondary : Color.primary))
                    .transaction { $0.animation = nil }
                Capsule()
                    .fill(Color.primary.opacity(PanelDesignTokens.batteryTrackOpacity))
                    .frame(width: Self.barWidth, height: PanelDesignTokens.batteryBarHeight)
                    .overlay { BatteryLiquid(item: item, level: level, panelGlow: true) }
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lineLimit(1)
        .minimumScaleFactor(0.78)
        .help(item.accessibilityName)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }

    @ViewBuilder
    private var batteryStatus: some View {
        switch buds.batteryFeature {
        case .loading:
            HStack(spacing: PanelDesignTokens.spacing8) {
                ProgressView().controlSize(.small)
                Text(L10n.t("正在读取电量…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        case .failed(let message):
            HStack(spacing: PanelDesignTokens.spacing8) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(message)
                Spacer(minLength: PanelDesignTokens.spacing8)
                Button(L10n.t("重试")) { buds.refreshBattery(force: true) }
                    .controlSize(.small)
            }
        case .ready, .unknown, .unsupported:
            EmptyView()
        }
    }

}
