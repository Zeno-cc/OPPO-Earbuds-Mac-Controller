import BudsCore
import SwiftUI

struct SceneResponseStrip: View {
    let run: SceneExecutionState
    let response: SceneResponse
    @State private var stoppedAt = 0.0
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let end = response.state == run ? response.end : 0
        TimelineView(.animation(paused: stoppedAt >= end)) { _ in
            let now = ProcessInfo.processInfo.systemUptime
            Canvas { context, size in
                let center = size.width / 2
                if now < end, let fade = response.fade, let previous = response.previous {
                    let alpha = ResponseMotion.ease((now - fade) / 0.120)
                    context.opacity = 1 - alpha
                    draw(previous, in: context, center: center, now: response.frozenAt)
                    context.opacity = alpha
                    draw(run, in: context, center: center, now: nil)
                } else {
                    draw(run, in: context, center: center, now: now < end ? now : nil)
                }
            }
            .onChange(of: now >= end ? end : nil, initial: true) { _, done in
                if let done { stoppedAt = done }
            }
        }
        .frame(height: 6)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ state: SceneExecutionState, in context: GraphicsContext, center: Double, now: Double?) {
        let ink = GraphicsContext.Shading.color(solid || contrast == .increased ? .primary : .accentColor)
        let age = now.flatMap { time in response.gather.map { time - $0 } }
        if state.showsCheck && (age ?? 1) >= 0.140 {
            let path = line([(center - 3, 3), (center - 1, 5), (center + 3, 1)])
            let fraction = age.map { SceneGather(age: $0).check } ?? 1
            context.stroke(path.trimmedPath(from: 0, to: fraction), with: ink, lineWidth: 1.4)
            return
        }
        let frame = SceneGather(age: age ?? 0)
        let peak = frame.peak
        let style = age == nil ? SceneResponseStyle.generic : response.style
        if style == .focus {
            let r = 3 - 2 * ResponseMotion.smooth((age ?? 0) / 0.070)
            var ring = context
            if (age ?? 0) > 0.070 { ring.opacity *= peak }
            ring.stroke(circle(center, 3, r), with: ink, lineWidth: 0.8)
        } else if style == .sleep {
            var moon = Path()
            moon.move(to: CGPoint(x: center, y: 0.5))
            moon.addCurve(to: CGPoint(x: center + 2, y: 5),
                          control1: CGPoint(x: center - 4, y: 2), control2: CGPoint(x: center - 2, y: 6))
            moon.addQuadCurve(to: CGPoint(x: center, y: 0.5), control: CGPoint(x: center - 1, y: 4))
            var layer = context
            layer.opacity *= peak
            layer.fill(moon, with: ink)
        }

        for (index, step) in state.steps.enumerated() {
            let origin = 2 * center * Double(index + 1) / Double(state.steps.count + 1)
            let (x, y, opacity) = frame.point(style: style, index: index, origin: origin, center: center)
            var point = context
            point.opacity *= opacity
            switch style {
            case .game:
                let direction: Double = origin < center ? 1 : -1
                if origin == center {
                    for side in [-1.0, 1.0] {
                        let tip = x + side * 3 * peak
                        point.stroke(line([(tip, y), (tip + side * frame.trailLength, y)]), with: ink, lineWidth: 1)
                    }
                } else {
                    point.stroke(line([(x, y), (x - direction * frame.trailLength, y)]), with: ink, lineWidth: 1)
                }
            case .music:
                if state.steps.count == 1 {
                    var string = point
                    string.opacity *= peak
                    string.stroke(line([(x - 9, 3), (x, y), (x + 9, 3)]), with: ink, lineWidth: 1)
                }
            case .commute:
                for side in [-1.0, 1.0] {
                    var arc = Path()
                    let edge = x + side * (1 + frame.arcSpread)
                    arc.move(to: CGPoint(x: edge, y: 0.5))
                    arc.addQuadCurve(to: CGPoint(x: edge, y: 5.5), control: CGPoint(x: edge + side * 2, y: 3))
                    var trail = point
                    trail.opacity *= peak
                    trail.stroke(arc, with: ink, lineWidth: 1)
                }
            case .focus, .sleep, .generic: break
            }

            switch step.phase {
            case .confirmed, .unchanged:
                let pulse = now.map { response.pulse(index, at: $0) } ?? 0
                if !solid && contrast != .increased { point.opacity *= 0.78 + 0.22 * pulse }
                point.fill(circle(x, y, 2 + pulse), with: ink)
            case .planned, .queued, .sent:
                point.stroke(circle(x, y, 1.6), with: ink, lineWidth: 0.8)
                if step.phase != .planned { point.stroke(circle(x, y, 2.65), with: ink, lineWidth: 0.7) }
            case .unconfirmed:
                point.stroke(line([(x - 1.5, 2), (x - 1, 0.6), (x + 1, 0.6), (x + 1.5, 2),
                                   (x, 3.2), (x, 4)]), with: .color(.primary), lineWidth: 1)
                point.fill(circle(x, 5.3, 0.6), with: .color(.primary))
            case .failed:
                for d in [-2.0, 2.0] {
                    point.stroke(line([(x - d, 1), (x + d, 5)]), with: .color(.primary), lineWidth: 1)
                }
            case .skipped:
                point.stroke(line([(x - 2, y), (x + 2, y)]), with: .color(.secondary), lineWidth: 1)
            }
        }
    }

    private func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    private func line(_ points: [(Double, Double)]) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        return path
    }
}
