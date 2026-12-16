import BudsCore
import Foundation

enum SceneResponseStyle: Equatable {
    case generic, sleep, game, music, commute, focus

    init(_ scene: SceneDefinition?) {
        guard let scene else { self = .generic; return }
        if scene.icon == "bed.double.fill" { self = .sleep }
        else if scene.gameMode == .enabled(true) { self = .game }
        else if scene.eq != .keep { self = .music }
        else {
            switch scene.noise {
            case .mode(.transparency), .ancLevel(.smart): self = .commute
            case .mode(.noiseCancellation), .ancLevel: self = .focus
            case .keep where scene.gameMode == .enabled(false) && scene.icon == "music.note": self = .music
            default: self = .generic
            }
        }
    }
}

extension SceneExecutionState {
    var showsCheck: Bool {
        phase == .completed && !steps.isEmpty && completedCount == steps.count
    }

    func sameRun(as other: Self) -> Bool {
        requestID == other.requestID && sceneID == other.sceneID && sceneRevision == other.sceneRevision
            && sessionID == other.sessionID && generation == other.generation
    }
}

/// Times are measured from the event stream, independently of SwiftUI render passes.
struct SceneResponse {
    private(set) var state: SceneExecutionState?
    private(set) var style: SceneResponseStyle = .generic
    private(set) var pulses: [Int: Double] = [:]
    private(set) var gather: Double?
    private(set) var fade: Double?
    private(set) var frozenAt: Double?
    private(set) var previous: SceneExecutionState?
    private(set) var reduced = false

    var end: Double {
        if let fade { return fade + 0.120 }
        if let gather { return gather + 0.220 }
        return pulses.values.max().map { $0 + 0.120 } ?? 0
    }

    mutating func baseline(_ run: SceneExecutionState?, style: SceneResponseStyle, reduced: Bool) {
        self = SceneResponse()
        state = run
        self.style = style
        self.reduced = reduced
    }

    mutating func setReduced(_ enabled: Bool, now: Double) {
        guard enabled != reduced else { return }
        reduced = enabled
        if enabled && fade == nil && end > now {
            previous = state
            fade = now
            frozenAt = now
        }
    }

    mutating func receive(_ run: SceneExecutionState, style: SceneResponseStyle, now: Double) {
        guard let old = state, old.sameRun(as: run) else {
            // Only admission starts a new identity. Late receipts cannot replace a retry.
            guard run.phase == .preflight && run.steps.isEmpty else { return }
            baseline(run, style: style, reduced: reduced)
            return
        }
        guard !old.phase.isTerminal, old != run else { return }
        state = run
        if run.cancelRequested || (run.phase.isTerminal && !run.showsCheck) {
            baseline(run, style: self.style, reduced: reduced)
            return
        }
        let fresh = run.steps.indices.filter {
            run.steps[$0].phase == .confirmed &&
                (!old.steps.indices.contains($0) || old.steps[$0].phase != .confirmed)
        }
        if !fresh.isEmpty || run.showsCheck {
            if frozenAt != nil {
                frozenAt = nil
                pulses.removeAll()
                gather = nil
            }
            if !reduced { fade = nil }
        }
        if reduced {
            if !fresh.isEmpty || (run.showsCheck && run.steps.contains { $0.phase == .confirmed }) {
                if fade == nil || now >= end {
                    previous = old
                    fade = now
                }
            }
            return
        }
        for index in fresh { pulses[index] = now }
        if run.showsCheck, let last = pulses.values.max() {
            gather = max(now, last + 0.120)
        }
    }

    func pulse(_ index: Int, at now: Double) -> Double {
        guard let start = pulses[index] else { return 0 }
        let age = now - start
        return age < 0.060 ? ResponseMotion.ease(age / 0.060)
            : 1 - ResponseMotion.smooth((age - 0.060) / 0.060)
    }
}

struct SceneGather {
    let progress: Double
    let peak: Double
    let check: Double

    init(age: Double) {
        progress = ResponseMotion.smooth(age / 0.140)
        peak = age < 0.070 ? ResponseMotion.smooth(age / 0.070)
            : 1 - ResponseMotion.smooth((age - 0.070) / 0.070)
        check = ResponseMotion.ease((age - 0.140) / 0.080)
    }

    func point(style: SceneResponseStyle, index: Int, origin: Double, center: Double)
        -> (x: Double, y: Double, opacity: Double) {
        let x = origin + (center - origin) * progress
        switch style {
        case .sleep: return (x, 3 + 2 * peak, 1 - 0.45 * peak)
        case .game where origin != center: return (x + (origin < center ? 3 : -3) * peak, 3, 1)
        case .music: return (x, 3 + (index.isMultiple(of: 2) ? -2 : 2) * peak, 1)
        case .focus: return (x + (center - x) * peak / 2, 3, 1)
        default: return (x, 3, 1)
        }
    }

    var arcSpread: Double { 3 * peak }
    var trailLength: Double { 4 * peak }
}
