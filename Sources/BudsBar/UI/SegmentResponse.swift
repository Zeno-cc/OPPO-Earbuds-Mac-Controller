import BudsCore
import SwiftUI

struct SegmentSnapshot: Equatable {
    let session: UUID
    let generation: UInt64
    let operation: FeatureOperation?
    let observed: OperationTarget?
}

/// Arm only around a panel button's synchronous submission. Scene writes,
/// initial snapshots and background reports cannot arm this gate.
struct SegmentConfirmation {
    let session: UUID
    let operation: FeatureOperation
    let target: OperationTarget
    private(set) var consumed = false

    init?(before: SegmentSnapshot?, after: SegmentSnapshot?, target: OperationTarget) {
        guard let before, let after, before.session == after.session,
              before.generation == after.generation, let previous = before.observed,
              !Self.matches(target, previous), let op = after.operation,
              op.generation == after.generation, op.id != before.operation?.id,
              Self.matches(target, op.target) else { return nil }
        if case .noise(_, .some) = target {
            guard case .noise(.noiseCancellation, .some) = previous else { return nil }
        }
        session = after.session
        operation = op
        self.target = target
    }

    // A mode SET can carry a remembered level. Only explicit level clicks require it.
    static func matches(_ target: OperationTarget, _ observed: OperationTarget?) -> Bool {
        if case .noise(let mode, nil) = target, case .noise(let actual, _) = observed {
            return mode == actual
        }
        return target == observed
    }

    enum Result { case waiting, play, hold, cancel }

    mutating func update(_ snapshot: SegmentSnapshot?) -> Result {
        guard let snapshot, snapshot.session == session, snapshot.generation == operation.generation,
              let op = snapshot.operation, op.generation == operation.generation,
              op.id == operation.id, op.requestID == operation.requestID,
              op.target == operation.target else { return .cancel }
        if op.phase.isPending { return consumed ? .cancel : .waiting }
        guard op.phase == .confirmed else { return .cancel }
        guard Self.matches(target, snapshot.observed) else { return consumed ? .cancel : .waiting }
        guard !consumed else { return .hold }
        consumed = true
        return .play
    }
}

struct NoiseRipple {
    var distance: Double
    var amplitude: Double
    var opacity: Double
    var length: Double = 1

    static func sample(_ mode: NoiseMode, _ level: ANCLevel?, at seconds: Double,
                       from origin: NoiseRipple? = nil) -> Self {
        let enter = ResponseMotion.ease(seconds / 0.18)
        let move = ResponseMotion.smooth((seconds - 0.18) / 0.24)
        let fade = 1 - ResponseMotion.ease((seconds - 0.42) / 0.14)
        let initial = origin ?? Self(distance: mode == .transparency ? 0.36 : 0.9,
                                     amplitude: 2, opacity: 0)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * enter }
        switch mode {
        case .off:
            return Self(distance: initial.distance + (0.95 - initial.distance) * move,
                        amplitude: mix(initial.amplitude, 0),
                        opacity: (mix(initial.opacity, 0.18) - 0.12 * move) * fade,
                        length: mix(initial.length, 1) - 0.5 * move)
        case .transparency:
            return Self(distance: mix(initial.distance, 0.5) + 0.42 * move,
                        amplitude: (mix(initial.amplitude, 2) + move) * fade,
                        opacity: mix(initial.opacity, 0.24) * fade, length: mix(initial.length, 1))
        case .noiseCancellation:
            let end: (Double, Double) = switch level {
            case .mild: (0.70, 1.4)
            case .moderate: (0.54, 0.9)
            case .max: (0.38, 0.3)
            case .smart: (0.58, 0.7)
            case nil: (0.60, 1)
            }
            var distance = mix(initial.distance, 0.9)
            if level == .smart {
                distance -= 0.44 * ResponseMotion.smooth((seconds - 0.18) / 0.12)
                distance += 0.12 * ResponseMotion.smooth((seconds - 0.30) / 0.12)
            } else {
                distance += (end.0 - 0.9) * move
            }
            return Self(distance: distance,
                        amplitude: (mix(initial.amplitude, 2) + (end.1 - 2) * move) * fade,
                        opacity: mix(initial.opacity, 0.24) * fade, length: mix(initial.length, 1))
        }
    }

    var drawing: some View {
        Canvas { context, size in
            let half = size.width / 2
            let width = min(10, half * 0.2) * length
            for side in [-1.0, 1.0] {
                let x = half + side * min(half * distance, half - width / 2)
                var path = Path()
                path.move(to: CGPoint(x: x - width / 2, y: size.height / 2))
                path.addQuadCurve(to: CGPoint(x: x + width / 2, y: size.height / 2),
                                  control: CGPoint(x: x, y: size.height / 2 - amplitude * 2))
                context.stroke(path, with: .color(.primary.opacity(opacity)), lineWidth: 1)
            }
        }
    }
}
