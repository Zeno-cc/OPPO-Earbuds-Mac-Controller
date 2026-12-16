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
                    .accessibilityLabel("正在同步")
                    .transition(.opacity.animation(MotionTokens.feedback))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private var selectionBackground: some View {
        // Keep one indicator alive across confirmed changes so an interruption
        // retargets its current position. Pending commands never move it.
        if let selection, let index = values.firstIndex(of: selection) {
            GeometryReader { proxy in
                let gap = PanelDesignTokens.spacing4
                let stride = (proxy.size.width + gap) / CGFloat(values.count)
                let shape = RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius)
                shape
                    .fill(Color.accentColor.opacity(PanelDesignTokens.selectedFillOpacity))
                    .overlay {
                        shape.strokeBorder(Color.accentColor.opacity(PanelDesignTokens.selectedStrokeOpacity))
                    }
                    .frame(width: max(0, stride - gap), height: size.height)
                    .offset(x: CGFloat(index) * stride)
                    .animation(MotionTokens.geometry(reduceMotion: reduceMotion), value: index)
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
            action(value)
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
        .accessibilityValue(pending ? "正在同步" : (selected ? "已选中" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
