import SwiftUI

/// Plain controls keep their geometry and semantic Button behavior while pressed.
struct PanelPressButtonStyle: ButtonStyle {
    var showsHover = true
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && configuration.isPressed
        let highlight = pressed ? 0.11 : (isEnabled && hovered ? 0.055 : 0)
        return configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius)
                    .fill(Color.primary.opacity(highlight))
                    .animation(pressed ? nil : MotionTokens.feedback, value: highlight)
                    .allowsHitTesting(false)
            }
            .onHover { hovered = showsHover && $0 }
    }
}
