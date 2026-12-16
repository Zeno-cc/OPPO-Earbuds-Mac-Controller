import SwiftUI

enum ResponseMotion {
    static func ease(_ t: Double) -> Double { cubic(t, 0.2, 0) }
    static func smooth(_ t: Double) -> Double { cubic(t, 0.4, 0.2) }
    static func accelerate(_ t: Double) -> Double { cubic(t, 0.4, 1) }

    static func elapsed(since start: ContinuousClock.Instant?, at now: ContinuousClock.Instant = .now,
                        duration: Double) -> Double {
        guard let start else { return duration }
        let delta = start.duration(to: now).components
        return min(duration, max(0, Double(delta.seconds) + Double(delta.attoseconds) / 1e18))
    }

    private static func cubic(_ t: Double, _ a: Double, _ b: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        var low = 0.0, high = 1.0
        for _ in 0..<32 {
            let u = (low + high) / 2
            let x = 3 * u * (1 - u) * (a * (1 - u) + b * u) + u * u * u
            if x < t { low = u } else { high = u }
        }
        let u = (low + high) / 2
        return u * u * (3 - 2 * u)
    }
}

struct ResponseTimeline<Content: View>: View {
    let trigger: Int
    let duration: TimeInterval
    @ViewBuilder let content: (Double) -> Content
    @State private var start: ContinuousClock.Instant?

    init(trigger: Int, duration: TimeInterval, @ViewBuilder content: @escaping (Double) -> Content) {
        self.trigger = trigger
        self.duration = duration
        self.content = content
    }

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { _ in
            let elapsed = ResponseMotion.elapsed(since: start, duration: duration)
            content(elapsed)
                .onChange(of: elapsed >= duration ? start : nil, initial: true) { _, finished in
                    // A dropped first frame may already be past the deadline.
                    if let finished, finished == start { start = nil }
                }
        }
        .onChange(of: trigger) { start = .now }
        .onDisappear { start = nil }
    }
}
