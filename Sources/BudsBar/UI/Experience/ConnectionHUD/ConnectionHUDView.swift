// Hallmark · pre-emit critique: P5 H5 E4 S5 R5 V4
// Hallmark · component: Connection HUD · genre: modern-minimal · tone: soft technical
// States: hidden · compact · expanding · expanded · collapsing · dismissing
import SwiftUI

struct ConnectionHUDView: View {
    @ObservedObject var model: ConnectionHUDViewModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || model.reduceMotion }
    @ObservedObject var surface: HUDRenderState

    var body: some View {
        HUDCanvas(surface: surface) {
            content
                .animation(secondaryAnimation, value: model.presentationState.showsBattery)
                .animation(secondaryAnimation, value: model.presentationState.showsMode)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilitySummary)
                .transaction {
                    if reduceMotion {
                        $0.animation = nil
                        $0.disablesAnimations = true
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if surface.layout?.attached == true {
            attachedContent
        } else {
            standardContent
        }
    }

    private var attachedContent: some View {
        HStack(spacing: 8) {
            Image(systemName: "airpodspro")
                .font(.system(size: 21, weight: .medium))
                .frame(width: 25)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.snapshot?.deviceName ?? Buds.fallbackName)
                        .font(.system(size: 13, weight: .semibold))
                        .minimumScaleFactor(0.8)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(eventTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(model.event == .unexpectedDisconnected ? Color.red : Color.green)
                        .fixedSize()
                }
                if model.event != .unexpectedDisconnected, let snapshot = model.snapshot,
                   !snapshot.battery.items.isEmpty {
                    batteryRow(snapshot, compact: true)
                        .opacity(model.presentationState.showsBattery ? 1 : 0)
                        .offset(y: batteryOffset)
                }
            }
            .lineLimit(1)
        }
        .padding(.horizontal, 13)
    }

    private var standardContent: some View {
        HStack(spacing: 14) {
            EarbudsArtworkView(size: .hero)
                .frame(
                    width: 54,
                    height: 54)

            VStack(alignment: .leading, spacing: 4) {
                Text(model.snapshot?.deviceName ?? Buds.fallbackName)
                    .font(.system(
                        size: 19,
                        weight: .semibold,
                        design: .default))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                connectionStatus

                if model.presentationState.keepsSecondaryLayout {
                    secondaryContent
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var connectionStatus: some View {
        HStack(spacing: 5) {
            Image(systemName: "circle.fill")
                .font(.system(size: 6, weight: .semibold))
                .foregroundStyle(statusColor)
                .symbolEffect(.pulse, value: reduceMotion ? 0 : model.connectedPulseTrigger)
            Text(eventTitle)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
                .animation(MotionTokens.feedback, value: model.event)
        }
    }

    @ViewBuilder
    private var secondaryContent: some View {
        if let snapshot = model.snapshot {
            VStack(alignment: .leading, spacing: 3) {
                if !snapshot.battery.items.isEmpty {
                    batteryRow(snapshot)
                        .opacity(model.presentationState.showsBattery ? 1 : 0)
                        .offset(y: batteryOffset)
                }

                if let summary = modeSummary(snapshot) {
                    Text(summary)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .opacity(model.presentationState.showsMode ? 1 : 0)
                        .offset(y: modeOffset)
                        .contentTransition(.opacity)
                        .animation(MotionTokens.feedback, value: summary)
                }
            }
            .padding(.top, 2)
        }
    }

    private func batteryRow(_ snapshot: HUDSnapshot, compact: Bool = false) -> some View {
        HStack(spacing: compact ? 12 : 14) {
            ForEach(snapshot.battery.items) { item in
                if let level = item.reading.level {
                    HStack(alignment: .firstTextBaseline, spacing: compact ? 1 : 3) {
                        Text(item.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(compact ? HierarchicalShapeStyle.secondary : .tertiary)
                        Text("\(level)%")
                            .font(.system(size: compact ? 12 : 14, weight: .semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.accessibilityName)电量 \(level)%")
                }
            }
        }
    }

    private func modeSummary(_ snapshot: HUDSnapshot) -> String? {
        let parts = [snapshot.noiseControlText, snapshot.equalizerText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var batteryOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        if model.presentationState == .collapsing(.content) { return -2 }
        return model.presentationState.showsBattery ? 0 : 4
    }

    private var modeOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        return model.presentationState.showsMode ? 0 : 3
    }

    private var statusColor: Color {
        model.event == .unexpectedDisconnected ? .red.opacity(0.64) : .green
    }

    private var eventTitle: String {
        switch model.event {
        case .connected: "已连接"
        case .reconnected: "已重新连接"
        case .unexpectedDisconnected: "连接已断开"
        }
    }

    private var accessibilitySummary: String {
        "\(model.snapshot?.deviceName ?? Buds.fallbackName)，\(eventTitle)"
    }

    private var secondaryAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: MotionTokens.fast)
    }
}
