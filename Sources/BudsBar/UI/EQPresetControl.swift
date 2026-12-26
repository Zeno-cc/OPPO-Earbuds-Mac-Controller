import BudsCore
import SwiftUI

struct EQPresetFade {
    var source: [EQPreset: Double] = [:]
    var target: EQPreset?
    var reduced = false
    var started = 0.0
    var duration: Double { reduced ? 0.12 : 0.28 }

    func weights(at time: Double) -> [EQPreset: Double] {
        guard let target else { return [:] }
        if time >= duration { return [target: 1] }
        let t = reduced ? ResponseMotion.ease(time / duration) : ResponseMotion.smooth(time / duration)
        var result = source.mapValues { $0 * (1 - t) }
        result[target, default: 0] += t
        return result
    }
}

struct EQPresetControl: View {
    let buds: Buds
    let selection: EQPreset?
    let isBusy: Bool
    private let values = EQPreset.allCases
    private let size = CompactSegmentSize.secondary
    private let accessibilityLabel = L10n.t("均衡器预设")
    private var pendingValue: EQPreset? { buds.pendingEqualizer }
    private var isEnabled: Bool { buds.isControlChannelOpen }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focusedValue: EQPreset?
    @State private var gate: SegmentConfirmation?
    @State private var fade = EQPresetFade()
    @State private var trigger = 0
    @State private var origin: [EQPreset: Double] = [:]

    private var snapshot: SegmentSnapshot? {
        guard isEnabled, let session = buds.responseSessionID else { return nil }
        return SegmentSnapshot(session: session, generation: buds.connectionGeneration,
                               operation: buds.operations[.equalizer], observed: selection.map(OperationTarget.equalizer))
    }

    private func reset() {
        gate = nil
        origin = [:]
        fade = EQPresetFade()
    }

    private func action(_ value: EQPreset) {
        let before = snapshot
        let now = ProcessInfo.processInfo.systemUptime
        origin = fade.target != nil ? fade.weights(at: now - fade.started) : selection.map { [$0: 1.0] } ?? [:]
        buds.set(equalizer: value)
        gate = SegmentConfirmation(before: before, after: snapshot, target: .equalizer(value))
        update()
    }

    private func update() {
        guard var current = gate else { return }
        let result = current.update(snapshot)
        gate = current
        switch result {
        case .waiting, .hold: break
        case .cancel: reset()
        case .play:
            let now = ProcessInfo.processInfo.systemUptime
            let from = fade.target == nil ? origin : fade.weights(at: now - fade.started)
            fade = EQPresetFade(source: from, target: selection, reduced: reduceMotion, started: now)
            trigger += 1
        }
    }

    var body: some View {
        HStack(spacing: PanelDesignTokens.spacing4) {
            ForEach(values, id: \.self) { value in
                segment(value)
            }
        }
        .background {
            selectionBackground
                .opacity(isEnabled ? 1 : 0.48)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(3)
        .background(
            Color.primary.opacity(PanelDesignTokens.controlFillOpacity),
            in: .rect(cornerRadius: PanelDesignTokens.sectionRadius))
        .overlay {
            RoundedRectangle(cornerRadius: PanelDesignTokens.sectionRadius)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .overlay(alignment: .trailing) {
            // Custom EQ operations may be busy without a preset target.
            if isBusy && pendingValue == nil {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.trailing, 8)
                    .accessibilityLabel(L10n.t("正在同步"))
                    .transition(.opacity.animation(MotionTokens.feedback))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .onChange(of: snapshot) { update() }
        .onDisappear { reset() }
        .onChange(of: reduceMotion) {
            let now = ProcessInfo.processInfo.systemUptime
            guard reduceMotion, fade.target != nil, now - fade.started < fade.duration else { return }
            fade = EQPresetFade(source: fade.weights(at: now - fade.started), target: fade.target,
                                reduced: true, started: now)
            trigger += 1
        }
    }


    private var selectionBackground: some View {
        ResponseTimeline(trigger: trigger, duration: fade.duration) { elapsed in
            let weights = fade.target != nil && fade.target == selection
                ? fade.weights(at: elapsed)
                : (gate != nil && gate?.consumed == false ? origin : selection.map { [$0: 1.0] } ?? [:])
            HStack(spacing: PanelDesignTokens.spacing4) {
                ForEach(values, id: \.self) { preset in
                    let shape = RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius)
                    shape.fill(Color.accentColor.opacity(PanelDesignTokens.selectedFillOpacity))
                        .overlay { shape.strokeBorder(Color.accentColor.opacity(PanelDesignTokens.selectedStrokeOpacity)) }
                        .frame(maxWidth: .infinity)
                        .frame(height: size.height)
                        .opacity(weights[preset] ?? 0)
                }
            }
            .clipped()
        }
    }

    private func segment(_ value: EQPreset) -> some View {
        let selected = selection == value
        let pending = pendingValue == value
        let focused = focusedValue == value

        return Button {
            guard !selected else { return }
            action(value)
        } label: {
            ZStack(alignment: .trailing) {
                Text(value.label)
                    .font(selected ? size.font.weight(.semibold) : size.font)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity)

                if pending {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(
                            selected
                                ? .primary
                                : .accentColor)
                        .padding(.trailing, 5)
                        .transition(.opacity.animation(MotionTokens.feedback))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: size.height)
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius)
                        .stroke(
                            selected
                                ? Color.primary.opacity(0.85)
                                : Color.accentColor.opacity(0.85),
                            lineWidth: contrast == .increased ? 2.5 : 2)
                        .padding(1)
                }
            }
            .contentShape(.rect(cornerRadius: PanelDesignTokens.sectionRadius))
        }
        .buttonStyle(PanelPressButtonStyle())
        .focused($focusedValue, equals: value)
        .disabled(!isEnabled || isBusy || pendingValue != nil)
        .opacity(isEnabled ? 1 : 0.48)
        .accessibilityLabel(value.label)
        .accessibilityValue(pending ? L10n.t("正在同步") : (selected ? L10n.t("已选中") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
