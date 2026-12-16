// Hallmark · pre-emit critique: P5 H5 E4 S5 R5 V5
// Hallmark · genre: modern-minimal · structure: fixed status + capped section stack
// Restraint: system typography, semantic colors, one root material, no nested card chrome.
import SwiftUI

enum PanelDesignTokens {
    static let width: CGFloat = 368
    static let maximumHeight: CGFloat = 540

    static let spacing4: CGFloat = 4
    static let spacing8: CGFloat = 8
    static let spacing12: CGFloat = 12
    static let spacing16: CGFloat = 16
    static let spacing20: CGFloat = 20
    static let spacing24: CGFloat = 24

    // Shared by the main popover and secondary windows. Keep native window sizing.
    // Use one semantic background, light dividers and accent color for selection.
    static let rowSpacing: CGFloat = 6
    static let bodySize: CGFloat = 13
    static let captionSize: CGFloat = 11
    static let bodyFont = Font.system(size: bodySize)
    static let captionFont = Font.system(size: captionSize)
    static let sectionTitleFont = Font.system(size: sectionTitleSize, weight: .semibold)
    static let sectionSpacing: CGFloat = 8
    static let sectionRadius: CGFloat = 11
    static let controlRadius: CGFloat = 8
    static let primaryControlHeight: CGFloat = 32
    static let secondaryControlHeight: CGFloat = 28
    static let dividerOpacity = 0.08
    static let hairlineOpacity = 0.08
    static let controlFillOpacity = 0.045
    static let selectedFillOpacity = 0.15
    static let selectedStrokeOpacity = 0.22
    static let headerVerticalInset: CGFloat = 6
    static let contentInset: CGFloat = 16
    static let sectionTitleSize: CGFloat = 14
    static let deviceNameSize: CGFloat = 16
    static let compactArtworkSize: CGFloat = 36
    static let compactArtworkSymbolSize: CGFloat = 18
    static let artworkFillOpacity = 0.035
    static let batteryBarWidth: CGFloat = 88
    static let batteryBarHeight: CGFloat = 3
    static let batteryTrackOpacity = 0.08
    static let batteryAccentOpacity = 0.70
    static let moreButtonHitSize: CGFloat = 40
    static let moreButtonVisualSize: CGFloat = 26
    static let moreButtonSymbolSize: CGFloat = 16
    static let inspectorWidth: CGFloat = 344
    static let inspectorMaximumHeight: CGFloat = 480
    static let inspectorGroupTitleSize = sectionTitleSize
    static let inspectorGroupSpacing = sectionSpacing
    static let inspectorRowSpacing = rowSpacing
    static let inspectorRowMinHeight = secondaryControlHeight
}

struct PanelDivider: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(contrast == .increased ? 0.28 : PanelDesignTokens.dividerOpacity))
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}
