import Foundation
import Testing
@testable import BudsCore
@testable import BudsBar

@MainActor
struct EQMotionTests {
    @Test func releaseUsesLastNonzeroDirectionOnlyOnce() {
        var input = EQGainGesture()
        input.change(5)
        #expect(input.finish() == nil)
        input.begin(0)
        input.change(0)
        #expect(input.finish() == nil)
        input.begin(0)
        for gain: Int8 in [1, 2, 3, 2, 2] { input.change(gain) }
        let release = input.finish()
        #expect(release == -1)
        #expect(input.finish() == nil)
        input.begin(-6)
        input.change(-5)
        #expect(input.finish() == 1)
    }

    @Test func fixedEndpointsAdjacentSegmentsAndBounds() {
        var motion = EQCurveMotion(band: 4, direction: 1)
        func sample(_ segment: Int, _ u: Double = 0.5, _ time: Double = 0.12, y: Double = 20) -> Double {
            motion.offset(segment: segment, u: u, y: y, height: 40, time: time)
        }
        #expect(sample(3, 0) == 0)
        #expect(sample(4, 1) == 0)
        #expect(sample(2) == 0)
        #expect(sample(5) == 0)
        #expect(sample(3) == -2)
        #expect(sample(4) == -2)
        #expect(abs(sample(4, 0.25) + sqrt(2.0)) < 0.00001)
        #expect(sample(3, 0.5, 0) == 0)
        #expect(sample(3, 0.5, 0.30) == 0)
        #expect(sample(3, y: 1.5) == -0.5)
        motion.band = 0
        #expect(sample(0) == -2)
        #expect(sample(1) == 0)
        motion.band = 9
        motion.direction = -1
        #expect(sample(8) == 2)
        #expect(sample(8, y: 38.5) == 0.5)
        motion.reduced = true
        #expect(sample(8) == 0)
    }

    @Test func retargetFromVisibleCurveAndYieldToInput() {
        let flat = [Int8](repeating: 0, count: 10)
        let up = [Int8](repeating: 6, count: 10)
        let down = [Int8](repeating: -6, count: 10)
        var motion = EQCurveMotion()
        motion.start(from: flat, to: up, reduced: false, now: 0)
        let visible = motion.values(up, at: 0.14)
        #expect(visible[0] > 0 && visible[0] < 6)
        motion.start(from: up, to: down, reduced: false, now: 0.14)
        #expect(motion.values(down, at: 0) == visible)
        #expect(motion.values(flat, at: 0.05) == flat.map(Double.init))
        #expect(motion.values(down, at: 0.28) == down.map(Double.init))
        motion.start(from: down, to: flat, reduced: true, now: 1)
        #expect(motion.duration == 0.12)
        #expect(motion.values(flat, at: 0.06) == flat.map(Double.init))
    }

    @Test func presetFadeNeverMovesAndCanReverse() {
        let fade = EQPresetFade(source: [.original: 1], target: .bass)
        let middle = fade.weights(at: 0.14)
        #expect(middle[.bass] == ResponseMotion.smooth(0.5))
        #expect(middle[.vocals] == nil)
        #expect(fade.weights(at: 0.28) == [.bass: 1])
        let reverse = EQPresetFade(source: middle, target: .original, reduced: true)
        #expect(reverse.weights(at: 0) == middle)
        #expect(reverse.weights(at: 0.12) == [.original: 1])
    }

    @Test func presetNeedsMatchingReadbackAndConfirmation() throws {
        let session = UUID()
        let target = OperationTarget.equalizer(.bass)
        let before = SegmentSnapshot(session: session, generation: 1, operation: nil, observed: .equalizer(.original))
        func sample(_ phase: OperationPhase, _ preset: EQPreset, id: UInt64 = 1) -> SegmentSnapshot {
            let op = FeatureOperation(id: id, generation: 1, target: target, phase: phase, sentAt: nil, deadline: nil)
            return SegmentSnapshot(session: session, generation: 1, operation: op, observed: .equalizer(preset))
        }
        let pending = sample(.sent, .original)
        var gate = try #require(SegmentConfirmation(before: before, after: pending, target: target))
        var earlyValue = gate
        var failed = gate
        var replaced = gate
        #expect(gate.update(sample(.confirmed, .original)) == .waiting)
        #expect(gate.update(sample(.confirmed, .bass)) == .play)
        #expect(gate.update(sample(.confirmed, .bass)) == .hold)
        #expect(earlyValue.update(sample(.sent, .bass)) == .waiting)
        #expect(earlyValue.update(sample(.confirmed, .bass)) == .play)
        #expect(failed.update(sample(.timedOut, .bass)) == .cancel)
        #expect(replaced.update(sample(.confirmed, .bass, id: 2)) == .cancel)
        #expect(SegmentConfirmation(before: pending, after: pending, target: target) == nil)
    }
}
