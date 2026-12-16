import SwiftUI

struct ReunionPose: Equatable {
    var distance = 0.0
    var angle = 0.0
    var light = 0.0
    var opacity = 1.0

    static func sample(_ elapsed: Double, compact: Bool, reduced: Bool) -> Self {
        let t = max(0, elapsed)
        if reduced {
            return Self(opacity: ResponseMotion.ease(min(1, t / 0.12)))
        }
        let peak = compact ? 2.0 : 2.5
        if t < 0.2 {
            let p = ResponseMotion.ease(t / 0.2)
            return Self(distance: peak * p, angle: 3 * p, light: 0.18 * p)
        }
        if t < 0.36 {
            let p = ResponseMotion.smooth((t - 0.2) / 0.16)
            return Self(distance: peak - (peak + 0.5) * p, angle: 3 - 3.8 * p, light: 0.18 - 0.1 * p)
        }
        guard t < 0.52 else { return Self() }
        let remaining = 1 - ResponseMotion.ease((t - 0.36) / 0.16)
        return Self(distance: -0.5 * remaining, angle: -0.8 * remaining, light: 0.08 * remaining)
    }
}

struct ResponseInput: Equatable {
    var instance: UInt64
    var device: String?
    var generation: UInt64 = 0
    var visible: Bool
    var reconnect: Bool
    var reduced: Bool
    var items: [BatteryPresentation.Item]
}

struct PresentationResponse: Equatable {
    private var instance: UInt64?
    private var device: String?
    private var generation: UInt64 = 0
    private var reunion: Double?
    private var reducedReunion = false
    private var fadingLight = 0.0
    private var bars: [BatteryPresentation.Kind: BatteryResponse] = [:]

    var end: Double {
        max(reunion.map { $0 + (reducedReunion ? 0.12 : 0.52) } ?? 0,
            bars.values.map(\.end).max() ?? 0)
    }

    mutating func receive(_ input: ResponseInput, at now: Double) {
        let newPresentation = instance != input.instance
        if newPresentation || device != input.device || generation != input.generation || !input.visible {
            self = Self()
            guard input.visible else { return }
            instance = input.instance
            device = input.device
            generation = input.generation
            if newPresentation && input.reconnect {
                reunion = now
                reducedReunion = input.reduced
            }
        }
        if input.reduced && !reducedReunion, reunion != nil {
            fadingLight = pose(at: now, compact: false).light
            reducedReunion = true
            reunion = fadingLight > 0 ? now : nil
        }
        for kind in [BatteryPresentation.Kind.left, .right, .combined, .enclosure] {
            let reading = input.items.first { $0.kind == kind }?.reading
            bars[kind, default: BatteryResponse()].update(reading, at: now, reduced: input.reduced)
        }
    }

    func pose(at now: Double, compact: Bool) -> ReunionPose {
        guard let reunion else { return ReunionPose() }
        let sample = ReunionPose.sample(now - reunion, compact: compact, reduced: reducedReunion)
        if fadingLight > 0 {
            return ReunionPose(light: fadingLight * (1 - sample.opacity))
        }
        return sample
    }

    func battery(_ kind: BatteryPresentation.Kind, at now: Double) -> BatteryResponse.Frame? {
        bars[kind]?.sample(now)
    }
}

struct PresentationFrame {
    var response = PresentationResponse()
    var time = 0.0
}

extension EnvironmentValues {
    @Entry var presentationFrame = PresentationFrame()
}

// Keep one clock above both layout branches. New readings only reschedule the
// final redraw. Each kind keeps its own absolute monotonic origin.
struct PresentationClock: ViewModifier {
    let input: ResponseInput
    @State private var response = PresentationResponse()
    @State private var trigger = 0
    @State private var duration = 0.0

    func body(content: Content) -> some View {
        ResponseTimeline(trigger: trigger, duration: duration) { _ in
            content.environment(\.presentationFrame, PresentationFrame(
                response: response, time: ProcessInfo.processInfo.systemUptime))
        }
        .onChange(of: input, initial: true) {
            let now = ProcessInfo.processInfo.systemUptime
            var next = response
            next.receive(input, at: now)
            guard next != response else { return }
            response = next
            duration = max(0, next.end - now)
            if duration > 0 { trigger &+= 1 }
        }
        .onDisappear {
            response = PresentationResponse()
            duration = 0
        }
    }
}
