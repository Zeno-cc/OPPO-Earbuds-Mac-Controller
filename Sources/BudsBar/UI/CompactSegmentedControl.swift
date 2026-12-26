import BudsCore
import SwiftUI

enum CompactSegmentSize {
    case primary
    case secondary

    var height: CGFloat {
        switch self {
        case .primary: PanelDesignTokens.primaryControlHeight
        case .secondary: PanelDesignTokens.secondaryControlHeight
        }
    }

    var font: Font {
        switch self {
        case .primary: .system(size: 12, weight: .medium)
        case .secondary: .system(size: 11, weight: .medium)
        }
    }
}

struct CompactSegmentedControl<Value: Hashable>: View {
    let values: [Value]
    let selection: Value?
    let pendingValue: Value?
    let size: CompactSegmentSize
    let isEnabled: Bool
    let isBusy: Bool
    let accessibilityLabel: String
    let responseBuds: Buds?
    @State private var confirmation: SegmentConfirmation?
    @State private var previous: Value?
    @State private var trigger = 0
    @State private var reduced = false
    @State private var level: ANCLevel?
    @State private var started: ContinuousClock.Instant?
    @State private var origin: NoiseRipple?
    @State private var frozen: NoiseRipple?
    let label: (Value) -> String
    let action: (Value) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focusedValue: Value?

    init(
        values: [Value],
        selection: Value?,
        pendingValue: Value? = nil,
        size: CompactSegmentSize,
        isEnabled: Bool = true,
        isBusy: Bool = false,
        accessibilityLabel: String,
        responseBuds: Buds? = nil,
        label: @escaping (Value) -> String,
        action: @escaping (Value) -> Void
    ) {
        self.values = values
        self.selection = selection
        self.pendingValue = pendingValue
        self.size = size
        self.isEnabled = isEnabled
        self.isBusy = isBusy
        self.accessibilityLabel = accessibilityLabel
        self.responseBuds = responseBuds
        self.label = label
        self.action = action
    }

    var body: some View {
        HStack(spacing: PanelDesignTokens.spacing4) {
            ForEach(values, id: \.self) { value in
                segment(value)
            }
        }
        .background {
            ResponseTimeline(trigger: trigger, duration: duration) { time in
                selectionBackground(time)
            }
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
        .onChange(of: snapshot) { _, next in update(next) }
        .onChange(of: reduceMotion) { _, enabled in
            guard enabled, !reduced, confirmation?.consumed == true, elapsed < duration else { return }
            frozen = ripple(at: elapsed)
            started = .now
            reduced = true
            trigger &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { note in
            // Ignore nested help popovers.
            if (note.object as? NSPopover)?.behavior == .applicationDefined {
                reset()
            }
        }
        .onDisappear { reset() }
    }

    private var snapshot: SegmentSnapshot? {
        guard let buds = responseBuds, buds.isControlChannelOpen,
              let session = buds.responseSessionID else { return nil }
        let observed = buds.mode.map { OperationTarget.noise($0, buds.ancLevel) }
        return SegmentSnapshot(session: session, generation: buds.connectionGeneration,
                               operation: buds.operations[.noise], observed: observed)
    }

    private var duration: Double {
        guard confirmation?.consumed == true else { return 0 }
        return reduced ? 0.12 : 0.56
    }

    private var elapsed: Double {
        ResponseMotion.elapsed(since: started, duration: duration)
    }

    private func reset() {
        confirmation = nil
        previous = nil
        started = nil
        origin = nil
        frozen = nil
    }

    private func submit(_ value: Value) {
        let target: OperationTarget
        if let mode = value as? NoiseMode { target = .noise(mode, nil) }
        else if let level = value as? ANCLevel { target = .noise(.noiseCancellation, level) }
        else { action(value); return }
        let before = snapshot
        let current = ripple(at: elapsed)
        action(value)
        let after = snapshot
        reset()
        guard let selection, let gate = SegmentConfirmation(before: before, after: after, target: target)
        else { return }
        previous = selection
        origin = current
        confirmation = gate
        update(after)
    }

    private func update(_ next: SegmentSnapshot?) {
        guard var gate = confirmation else { return }
        switch gate.update(next) {
        case .cancel: reset()
        case .waiting, .hold: break
        case .play:
            confirmation = gate
            level = responseBuds?.ancLevel
            reduced = reduceMotion
            started = .now
            trigger &+= 1
        }
    }

    private func ripple(at time: Double) -> NoiseRipple? {
        guard time < duration, case .noise(let mode, _) = confirmation?.target else { return nil }
        if reduced {
            guard var wave = frozen else { return nil }
            wave.opacity *= 1 - ResponseMotion.ease(time / duration)
            return wave
        }
        return NoiseRipple.sample(mode, level, at: time, from: origin)
    }

    @ViewBuilder
    private func selectionBackground(_ time: Double) -> some View {
        if let selection, let index = values.firstIndex(of: selection) {
            GeometryReader { proxy in
                let gap = PanelDesignTokens.spacing4
                let stride = (proxy.size.width + gap) / CGFloat(values.count)
                let shape = RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius)
                let plate = shape
                    .fill(Color.accentColor.opacity(PanelDesignTokens.selectedFillOpacity))
                    .overlay {
                        shape.strokeBorder(Color.accentColor.opacity(PanelDesignTokens.selectedStrokeOpacity))
                    }
                    .frame(width: max(0, stride - gap), height: size.height)
                let fading = time < duration && reduced && frozen == nil
                let alpha = fading ? ResponseMotion.ease(time / 0.12) : 1
                if fading, let previous, let old = values.firstIndex(of: previous) {
                    plate.opacity(1 - alpha).offset(x: CGFloat(old) * stride)
                }
                plate.overlay {
                    if let wave = ripple(at: time) { wave.drawing.clipShape(shape) }
                }
                .opacity(alpha)
                .offset(x: CGFloat(index) * stride)
                .animation(responseBuds == nil ? MotionTokens.geometry(reduceMotion: reduceMotion) : nil,
                           value: index)
            }
            .transition(.identity)
        }
    }

    private func segment(_ value: Value) -> some View {
        let selected = selection == value
        let pending = pendingValue == value
        let focused = focusedValue == value

        return Button {
            guard !selected else { return }
            submit(value)
        } label: {
            ZStack(alignment: .trailing) {
                Text(label(value))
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
        .accessibilityLabel(label(value))
        .accessibilityValue(pending ? L10n.t("正在同步") : (selected ? L10n.t("已选中") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
