import SwiftUI

struct EarbudsArtworkView: View {
    enum Size {
        case compact
        case hero

        var dimension: CGFloat {
            self == .compact ? PanelDesignTokens.compactArtworkSize : 54
        }
        var symbolSize: CGFloat {
            self == .compact ? PanelDesignTokens.compactArtworkSymbolSize : 30
        }
    }

    let size: Size
    var attached = false
    @Environment(\.presentationFrame) private var presentation
    private var symbol: CGFloat { attached ? 12 : size.symbolSize }
    private var dimension: CGFloat { attached ? 25 : size.dimension }

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let increased = contrast == .increased
        let pose = presentation.response.pose(at: presentation.time, compact: attached)
        HStack(spacing: attached ? 6 : (size == .hero ? 8 : symbol * 0.10)) {
            earbud.rotationEffect(.degrees(pose.angle)).offset(x: pose.distance)
            earbud.scaleEffect(x: -1, y: 1)
                .rotationEffect(.degrees(-pose.angle)).offset(x: -pose.distance)
        }
        .opacity(pose.opacity)
        .frame(width: dimension, height: attached ? 20 : dimension)
        .background {
            if pose.light > 0 {
                if reduceTransparency || increased {
                    Circle().strokeBorder(Color.accentColor, lineWidth: 1).opacity(pose.light)
                } else {
                    Circle().fill(Color.accentColor).blur(radius: 4).opacity(pose.light)
                }
            }
        }
        .clipped()
        .background {
            if !attached {
                if reduceTransparency || increased {
                    Circle().fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    Circle().fill(.thinMaterial)
                    Circle().fill(Color.primary.opacity(PanelDesignTokens.artworkFillOpacity))
                }
            }
        }
        .overlay {
            if !attached {
                Circle().strokeBorder(
                    Color.primary.opacity(increased ? 1 : PanelDesignTokens.hairlineOpacity),
                    lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }

    private var earbud: some View {
        let unit = symbol / 20
        let detail = Color(nsColor: .windowBackgroundColor)
        return ZStack(alignment: .topLeading) {
            Capsule()
                .frame(width: 4 * unit, height: 16 * unit)
                .offset(x: unit, y: 4 * unit)
            Ellipse()
                .frame(width: 11 * unit, height: 10 * unit)
            Capsule()
                .frame(width: 5 * unit, height: 7 * unit)
                .offset(x: 8 * unit, y: 3 * unit)
            Capsule()
                .fill(detail)
                .frame(width: 5 * unit, height: 2 * unit)
                .offset(x: 2 * unit, y: 3 * unit)
            Circle()
                .fill(detail)
                .frame(width: 1.8 * unit, height: 1.8 * unit)
                .offset(x: 2.1 * unit, y: 16 * unit)
        }
        .foregroundStyle(Color.primary.gradient)
        .frame(width: 13 * unit, height: 20 * unit, alignment: .topLeading)
        .rotationEffect(.degrees(-8))
    }
}
