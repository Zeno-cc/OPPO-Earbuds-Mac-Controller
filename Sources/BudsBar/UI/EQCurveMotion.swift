import BudsCore
import SwiftUI

struct EQGainGesture {
    private var last: Int8?
    private var direction: Int?

    mutating func begin(_ value: Int8) {
        last = value
        direction = nil
    }

    mutating func change(_ value: Int8) {
        guard let last, last != value else { return }
        direction = value > last ? 1 : -1
        self.last = value
    }

    mutating func finish() -> Int? {
        defer { self = Self() }
        return direction
    }
}

struct EQCurveMotion {
    var trigger = 0
    var target: [Int8] = []
    var source: [Double] = []
    var band: Int?
    var direction = 0
    var reduced = false
    var started = 0.0
    var duration: Double { reduced ? 0.12 : (band == nil ? 0.28 : 0.30) }

    func values(_ gains: [Int8], at time: Double) -> [Double] {
        let end = gains.map(Double.init)
        guard gains == target, source.count == end.count, !reduced, time < duration else { return end }
        let t = ResponseMotion.smooth(max(0, time) / duration)
        return zip(source, end).map { $0 + ($1 - $0) * t }
    }

    mutating func start(from old: [Int8], to new: [Int8], band: Int? = nil,
                        direction: Int = 0, reduced: Bool, now: Double = ProcessInfo.processInfo.systemUptime) {
        let current = values(old, at: now - started)
        self = Self(trigger: trigger + 1, target: new,
                    source: band == nil && old.count == CustomEqualizer.bandFrequencies.count ? current : [],
                    band: band, direction: direction, reduced: reduced, started: now)
    }

    func offset(segment: Int, u: Double, y: Double, height: Double, time: Double) -> Double {
        guard !reduced, let band, segment == band || segment + 1 == band,
              time >= 0, time < 0.30, u > 0, u < 1 else { return 0 }
        let amount = time < 0.12 ? ResponseMotion.ease(time / 0.12)
            : 1 - ResponseMotion.smooth((time - 0.12) / 0.18)
        let delta = -Double(direction) * 2 * amount * sin(.pi * u)
        return min(max(0, height - y - 1), max(min(0, 1 - y), delta))
    }
}

struct EQCurvePreview: View {
    let gains: [Int8]
    let motion: EQCurveMotion

    var body: some View {
        ResponseTimeline(trigger: motion.trigger, duration: motion.duration) { elapsed in
            Canvas { context, size in
                var axis = Path()
                axis.move(to: CGPoint(x: 0, y: size.height / 2))
                axis.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(axis, with: .color(.secondary.opacity(0.3)),
                               style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                let time = gains == motion.target ? elapsed : motion.duration
                let values = motion.values(gains, at: time)
                guard values.count > 1 else { return }
                func draw(_ points: [Double], opacity: Double) {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: size.height * (0.5 - points[0] / 14)))
                    for i in 0..<(points.count - 1) {
                        let steps = motion.band != nil && time < motion.duration && !motion.reduced ? 24 : 1
                        for step in 1...steps {
                            let u = Double(step) / Double(steps)
                            let gain = points[i] * (1 - u) + points[i + 1] * u
                            let y = size.height * (0.5 - gain / 14)
                            let dy = motion.offset(segment: i, u: u, y: y, height: size.height, time: time)
                            path.addLine(to: CGPoint(x: size.width * (Double(i) + u) / Double(points.count - 1), y: y + dy))
                        }
                    }
                    context.stroke(path, with: .color(Color.accentColor.opacity(opacity)),
                                   style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if motion.reduced && time < motion.duration {
                    let t = ResponseMotion.ease(time / motion.duration)
                    let switching = motion.source.count == values.count
                    if switching { draw(motion.source, opacity: 1 - t) }
                    draw(values, opacity: switching ? t : 0.75 + 0.25 * t)
                } else {
                    draw(values, opacity: 1)
                }
            }
        }
        .clipped()
        .padding(.leading, 42).padding(.trailing, 18)
        .allowsHitTesting(false)
    }
}
