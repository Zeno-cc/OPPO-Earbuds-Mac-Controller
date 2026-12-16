import AppKit
import SwiftUI

struct HUDDisplay {
    let id: CGDirectDisplayID
    let frame: CGRect
    let visible: CGRect
    let scale: CGFloat
    let inset: CGFloat
    let left: CGRect?
    let right: CGRect?

    static var screens: [Self] {
        NSScreen.screens.map { screen in
            Self(id: (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                 frame: screen.frame, visible: screen.visibleFrame, scale: screen.backingScaleFactor,
                 inset: screen.safeAreaInsets.top, left: screen.auxiliaryTopLeftArea,
                 right: screen.auxiliaryTopRightArea)
        }
    }

    static func select(_ screens: [Self], locked: CGDirectDisplayID?, pointer: CGPoint) -> Self? {
        screens.first { $0.id == locked } ?? screens.first { NSMouseInRect(pointer, $0.frame, false) }
            ?? screens.first
    }

    var cutout: CGRect? {
        guard let left, let right, inset > 0, inset < frame.height / 4,
              scale.isFinite, scale > 0 else { return nil }
        let tolerance = 1 / scale
        for area in [left, right] {
            guard area.width > 0, abs(area.maxY - frame.maxY) <= tolerance,
                  abs(area.height - inset) <= tolerance else { return nil }
        }
        let gap = right.minX - left.maxX
        guard abs(left.minX - frame.minX) <= tolerance,
              abs(right.maxX - frame.maxX) <= tolerance,
              gap > 0, gap < frame.width / 3, left.maxX < frame.midX, right.minX > frame.midX
        else { return nil }
        return CGRect(x: left.maxX, y: frame.maxY - inset, width: gap, height: inset)
    }

    func presentation(style: HUDStyle, size: CGSize, canvas: CGSize,
                      connectionEvent: ConnectionHUDEvent?) -> (HUDLayout, CGSize) {
        if let connectionEvent, style == .automatic, cutout != nil {
            return (layout(style: style, content: HUDPanelLayout.attachedCanvas),
                    HUDPanelLayout.attachedSize(for: connectionEvent))
        }
        return (layout(style: style, content: canvas), size)
    }

    func layout(style: HUDStyle, content: CGSize) -> HUDLayout {
        let classic = style == .classic
        let notch = style == .automatic ? cutout : nil
        let clearance = notch.map { ceil($0.height) + 2 } ?? 0
        let shoulder: CGFloat = notch == nil ? 0 : 12
        let width = max(content.width, (notch?.width ?? 0) + 44) + shoulder * 2
        let height = content.height + clearance
        let center = notch?.midX ?? frame.midX
        let top = notch != nil ? frame.maxY :
            min(visible.maxY, frame.maxY - (inset.isFinite ? max(0, inset) : 0)) - (classic ? 22 : 10)
        let x = classic ? visible.maxX - width - 24 : center - width / 2
        let pixelScale = scale.isFinite && scale > 0 ? scale : 1
        let origin = min(max(x, visible.minX), visible.maxX - width)
        return HUDLayout(frame: CGRect(x: (origin * pixelScale).rounded() / pixelScale,
                                       y: top - height, width: width, height: height),
                         clearance: clearance, shoulder: shoulder,
                         seedWidth: notch?.width ?? min(160, content.width), classic: classic)
    }
}

struct HUDLayout: Equatable {
    let frame: CGRect
    let clearance: CGFloat
    let shoulder: CGFloat
    let seedWidth: CGFloat
    let classic: Bool

    var attached: Bool { clearance > 0 }
    func expandedSize(for content: CGSize) -> CGSize {
        CGSize(width: max(content.width, seedWidth + (attached ? 44 : 0)) + shoulder * 2,
               height: content.height + clearance)
    }

    func bounds(size: CGSize) -> CGRect {
        CGRect(x: classic ? frame.width - size.width : (frame.width - size.width) / 2,
               y: 0, width: size.width, height: size.height)
    }
}

/// Local SwiftUI coordinates. The concave shoulders meet the screen edge horizontally.
struct HUDOutline: Shape {
    let shoulder: CGFloat

    func path(in rect: CGRect) -> Path {
        guard shoulder > 0 else {
            return RoundedRectangle(cornerRadius: min(28, rect.height / 2), style: .continuous)
                .path(in: rect)
        }
        let s = min(shoulder, rect.height / 3)
        let body = rect.insetBy(dx: s, dy: 0)
        let radius = min(28, body.width / 2, rect.height - s)
        let x = body.minX, y = rect.minY, right = body.maxX, bottom = rect.maxY
        var path = Path()
        path.move(to: CGPoint(x: x - s, y: y))
        path.addLine(to: CGPoint(x: right + s, y: y))
        path.addCurve(to: CGPoint(x: right, y: y + s),
                      control1: CGPoint(x: right + s * 0.32, y: y),
                      control2: CGPoint(x: right, y: y + s * 0.32))
        path.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.addCurve(to: CGPoint(x: right - radius, y: bottom),
                      control1: CGPoint(x: right, y: bottom - radius * 0.28),
                      control2: CGPoint(x: right - radius * 0.28, y: bottom))
        path.addLine(to: CGPoint(x: x + radius, y: bottom))
        path.addCurve(to: CGPoint(x: x, y: bottom - radius),
                      control1: CGPoint(x: x + radius * 0.28, y: bottom),
                      control2: CGPoint(x: x, y: bottom - radius * 0.28))
        path.addLine(to: CGPoint(x: x, y: y + s))
        path.addCurve(to: CGPoint(x: x - s, y: y),
                      control1: CGPoint(x: x, y: y + s * 0.32),
                      control2: CGPoint(x: x - s * 0.32, y: y))
        path.closeSubpath()
        return path
    }
}
