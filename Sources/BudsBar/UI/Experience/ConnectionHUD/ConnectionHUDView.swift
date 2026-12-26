// Hallmark · pre-emit critique: P5 H5 E4 S5 R5 V4
// Hallmark · component: Connection HUD · genre: modern-minimal · tone: soft technical
// States: hidden · compact · expanding · expanded · collapsing · dismissing
import SwiftUI
import BudsCore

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
        .modifier(PresentationClock(input: responseInput))
    }

    private var responseInput: ResponseInput {
        let active: Bool
        switch model.presentationState {
        case .compact, .expanding, .expanded:
            active = surface.layout != nil && surface.pose.reveal > 0 && surface.pose.alpha > 0
        default:
            active = false
        }
        return ResponseInput(instance: model.responseInstance, device: nil,
                             generation: model.snapshot?.generation ?? 0,
                             visible: active && model.event != .unexpectedDisconnected,
                             reconnect: model.event == .reconnected, reduced: reduceMotion,
                             items: model.presentationState.showsBattery ? model.snapshot?.battery.items ?? [] : [])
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
                .hidden()
                .overlay { EarbudsArtworkView(size: .compact, attached: true) }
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
        let details = model.presentationState.keepsSecondaryLayout && model.event != .unexpectedDisconnected
            ? model.snapshot : nil
        let items = details?.battery.items.filter { $0.reading.level != nil } ?? []
        let summary = details.flatMap { modeSummary($0) }
        let readings = items.compactMap { item in
            item.reading.level.map { "\(item.accessibilityName)电量 \($0)%" }
        }

        return HStack(spacing: 14) {
            EarbudsArtworkView(size: .hero)
                .frame(width: 54, height: 54)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(model.snapshot?.deviceName ?? Buds.fallbackName)
                        .font(.system(size: 15, weight: .medium))
                        .minimumScaleFactor(0.86)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 4) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(statusColor)
                            .symbolEffect(.pulse, value: reduceMotion ? 0 : model.connectedPulseTrigger)
                        Text(eventTitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                            .animation(MotionTokens.feedback, value: model.event)
                    }
                    .fixedSize()
                }

                if !items.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(items) { item in
                            if let level = item.reading.level {
                                HStack(spacing: 4) {
                                    Text(item.label)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                    BatteryLiquid(item: item, level: level)
                                        .frame(height: 5)
                                        .background(Color.primary.opacity(0.12))
                                        .clipShape(Capsule())
                                        .accessibilityHidden(true)
                                    Text("\(level)%")
                                        .font(.system(size: 12))
                                        .monospacedDigit()
                                        .foregroundStyle(level <= BatteryLiquid.policy.criticalThreshold ? Color.red : Color.primary)
                                        .fixedSize()
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .opacity(model.presentationState.showsBattery ? 1 : 0)
                    .offset(y: batteryOffset)
                }

                if let summary {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform")
                            .font(.system(size: 11))
                            .accessibilityHidden(true)
                        Text(summary)
                            .contentTransition(.opacity)
                            .animation(MotionTokens.feedback, value: summary)
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .opacity(model.presentationState.showsMode ? 1 : 0)
                    .offset(y: modeOffset)
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue((readings + [summary].compactMap { $0 }).joined(separator: "，"))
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
                            .foregroundStyle(level <= BatteryLiquid.policy.criticalThreshold ? Color.red : Color.primary)
                            .overlay(alignment: .bottom) {
                                BatteryLiquid(item: item, level: level).frame(height: 2)
                            }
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
        case .connected: L10n.t("已连接")
        case .reconnected: L10n.t("已重新连接")
        case .unexpectedDisconnected: L10n.t("连接已断开")
        }
    }

    private var accessibilitySummary: String {
        "\(model.snapshot?.deviceName ?? Buds.fallbackName)，\(eventTitle)"
    }

    private var secondaryAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: MotionTokens.fast)
    }
}
