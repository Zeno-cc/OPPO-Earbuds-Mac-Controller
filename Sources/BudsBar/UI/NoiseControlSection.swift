import BudsCore
import SwiftUI

struct NoiseControlSection: View {
    @Bindable var buds: Buds
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
            HStack {
                SectionHeader("降噪")
                Spacer()
                NoiseHelpPopover()
            }

            CompactSegmentedControl(
                values: NoiseMode.allCases,
                selection: buds.mode,
                pendingValue: buds.pendingMode,
                size: .primary,
                isEnabled: canSwitchModes,
                isBusy: isNoisePending,
                accessibilityLabel: "降噪模式",
                responseBuds: buds,
                label: { $0.label },
                action: { buds.set(mode: $0) })

            if buds.mode == .noiseCancellation {
                CompactSegmentedControl(
                    values: ANCLevel.allCases,
                    selection: buds.ancLevel,
                    pendingValue: buds.pendingANCLevel,
                    size: .secondary,
                    isEnabled: canSwitchModes,
                    isBusy: isNoisePending,
                    accessibilityLabel: "降噪强度",
                    responseBuds: buds,
                    label: { $0.label },
                    action: { buds.set(ancLevel: $0) })
                .help(buds.ancLevel?.detail ?? "降噪强度未知")
                .accessibilityHint(buds.ancLevel?.detail ?? "降噪强度未知")
                .transition(.opacity.animation(reduceMotion
                    ? MotionTokens.feedback : .easeOut(duration: MotionTokens.standard)))
                if buds.ancLevel == nil {
                    Text("降噪强度未知").font(.caption).foregroundStyle(.secondary)
                }
            }

            if let note = modeSwitchingNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = buds.operations[.noise]?.phase.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var canSwitchModes: Bool {
        buds.isControlChannelOpen && buds.supportsNoiseControl
    }

    private var isNoisePending: Bool {
        buds.pendingMode != nil || buds.pendingANCLevel != nil
            || buds.operations[.noise]?.phase.isPending == true
    }

    private var modeSwitchingNote: String? {
        if !buds.supportsNoiseControl { return "此耳机型号尚未适配降噪控制" }
        return buds.isControlChannelOpen ? nil : "正在等待控制通道…"
    }
}
