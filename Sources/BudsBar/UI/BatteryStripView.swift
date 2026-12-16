import BudsCore
import SwiftUI

struct BatteryStripView: View {
    @Bindable var buds: Buds
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let thresholds = BatteryNotificationPolicy()
    private static let barWidth: CGFloat = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            batteryContent
            let earState = EarStatePresentation(placement: buds.placement)
            if earState.left != nil || earState.right != nil {
                HStack {
                    Text(earState.left ?? "左耳 · 状态待确认")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentTransition(.opacity)
                        .animation(MotionTokens.feedback, value: earState.left)
                    Text(earState.right ?? "右耳 · 状态待确认")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .contentTransition(.opacity)
                        .animation(MotionTokens.feedback, value: earState.right)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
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
                    Text("盒 —")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("充电盒电量未知")
                        .help("充电盒电量未知")
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func batteryItem(_ item: BatteryPresentation.Item) -> some View {
        let level = item.reading.level
        let levelAnimation: Animation? = reduceMotion ? nil : .easeOut(duration: MotionTokens.battery)
        let isCharging = item.reading.isCharging == true
        let isStowed = item.placement == .inCase
        let accessibilityDescription = level.map {
            "\(item.accessibilityName)电量\($0)%\(isCharging ? "，正在充电" : "")"
                + (isStowed ? "，位于充电盒内" : "")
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
                        .transition(reduceMotion
                            ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? MotionTokens.feedback : MotionTokens.state(reduceMotion: false), value: isCharging)
            if let level {
                let lowColor: Color? = level <= Self.thresholds.criticalThreshold
                    ? .red : (level <= Self.thresholds.warningThreshold ? .orange : nil)
                Text("\(level)%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText(value: Double(level)))
                    .foregroundStyle(lowColor ?? (isStowed ? Color.secondary : Color.primary))
                    .animation(levelAnimation, value: level)
                    .transaction { if reduceMotion { $0.animation = nil } }
                Capsule()
                    .fill(Color.primary.opacity(PanelDesignTokens.batteryTrackOpacity))
                    .frame(
                        width: Self.barWidth,
                        height: PanelDesignTokens.batteryBarHeight)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(
                                isCharging
                                    ? Color.green
                                    : lowColor ?? Color.accentColor.opacity(PanelDesignTokens.batteryAccentOpacity))
                            .frame(
                                width: Self.barWidth * CGFloat(level) / 100,
                                height: PanelDesignTokens.batteryBarHeight)
                            .animation(levelAnimation, value: level)
                            .animation(MotionTokens.geometry(reduceMotion: reduceMotion), value: isCharging)
                            .transaction { if reduceMotion { $0.animation = nil } }
                    }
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
                Text("正在读取电量…")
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
                Button("重试") { buds.refreshBattery(force: true) }
                    .controlSize(.small)
            }
        case .ready, .unknown, .unsupported:
            EmptyView()
        }
    }

}
