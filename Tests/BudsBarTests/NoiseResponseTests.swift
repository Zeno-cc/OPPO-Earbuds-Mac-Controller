import XCTest
@testable import BudsCore
@testable import BudsBar

final class NoiseResponseTests: XCTestCase {
    func testNoiseKeyframes() {
        let cases: [(ANCLevel?, Double, Double)] = [
            (.mild, 0.70, 1.4), (.moderate, 0.54, 0.9), (.max, 0.38, 0.3),
            (.smart, 0.58, 0.7), (nil, 0.60, 1)
        ]
        for (level, distance, amplitude) in cases {
            let peak = NoiseRipple.sample(.noiseCancellation, level, at: 0.18)
            XCTAssertEqual(peak.distance, 0.9, accuracy: 1e-8)
            XCTAssertEqual(peak.opacity, 0.24, accuracy: 1e-8)
            let end = NoiseRipple.sample(.noiseCancellation, level, at: 0.42)
            XCTAssertEqual(end.distance, distance, accuracy: 1e-8)
            XCTAssertEqual(end.amplitude, amplitude, accuracy: 1e-8)
        }
        XCTAssertEqual(NoiseRipple.sample(.noiseCancellation, .smart, at: 0.3).distance, 0.46, accuracy: 1e-8)
        let open = NoiseRipple.sample(.transparency, nil, at: 0.42)
        XCTAssertEqual(open.distance, 0.92, accuracy: 1e-8)
        XCTAssertEqual(open.amplitude, 3, accuracy: 1e-8)
        let off = NoiseRipple.sample(.off, nil, at: 0.42)
        XCTAssertEqual(off.length, 0.5, accuracy: 1e-8)
        XCTAssertEqual(off.opacity, 0.06, accuracy: 1e-8)
        XCTAssertEqual(NoiseRipple.sample(.off, nil, at: 0, from: open).amplitude, open.amplitude)
        for mode in NoiseMode.allCases {
            XCTAssertEqual(NoiseRipple.sample(mode, nil, at: 0.56).opacity, 0, accuracy: 1e-8)
        }
    }

    private let session = UUID()
    private func snapshot(_ phase: OperationPhase, _ value: OperationTarget?, id: UInt64 = 2,
                          sessionID: UUID? = nil, generation: UInt64 = 1,
                          target: OperationTarget = .noise(.noiseCancellation, .max)) -> SegmentSnapshot {
        let op = FeatureOperation(id: id, generation: generation, target: target,
                                  phase: phase, sentAt: nil, deadline: nil)
        return SegmentSnapshot(session: sessionID ?? session, generation: generation,
                               operation: op, observed: value)
    }

    func testSplitConfirmationAndLevelMatching() throws {
        let mild = OperationTarget.noise(.noiseCancellation, .mild)
        let max = OperationTarget.noise(.noiseCancellation, .max)
        let before = snapshot(.confirmed, mild, id: 1)
        var gate = try XCTUnwrap(SegmentConfirmation(before: before, after: snapshot(.queued, mild), target: max))
        XCTAssertEqual(gate.update(snapshot(.sent, mild)), .waiting)
        XCTAssertEqual(gate.update(snapshot(.confirmed, mild)), .waiting)
        XCTAssertEqual(gate.update(snapshot(.confirmed, .noise(.off, .max))), .waiting)
        XCTAssertEqual(gate.update(snapshot(.confirmed, max)), .play)
        XCTAssertEqual(gate.update(snapshot(.confirmed, max)), .hold)
        XCTAssertEqual(gate.update(snapshot(.confirmed, mild)), .cancel)
        XCTAssertNil(SegmentConfirmation(before: before, after: before, target: max))
        XCTAssertNil(SegmentConfirmation(before: before, after: snapshot(.queued, mild), target: mild))
    }

    func testModeIgnoresRememberedLevelAndRejectsStaleOrFailedOperations() throws {
        let old = OperationTarget.noise(.off, nil)
        let mode = OperationTarget.noise(.noiseCancellation, nil)
        var gate = try XCTUnwrap(SegmentConfirmation(before: snapshot(.confirmed, old, id: 1),
                                                     after: snapshot(.queued, old), target: mode))
        for phase in [OperationPhase.differentState, .timedOut, .sendFailed, .cancelled] {
            XCTAssertEqual(gate.update(snapshot(phase, mode)), .cancel)
        }
        XCTAssertEqual(gate.update(nil), .cancel)
        XCTAssertEqual(gate.update(snapshot(.confirmed, mode, sessionID: UUID())), .cancel)
        XCTAssertEqual(gate.update(snapshot(.confirmed, mode, generation: 2)), .cancel)
        XCTAssertEqual(gate.update(snapshot(.confirmed, mode, id: 3)), .cancel)
        XCTAssertEqual(gate.update(snapshot(.confirmed, mode)), .play)
        XCTAssertEqual(gate.update(snapshot(.confirmed, .noise(.noiseCancellation, .mild))), .hold)
    }

    func testPresetValueBeforeConfirmation() throws {
        let old = OperationTarget.equalizer(.original)
        let target = OperationTarget.equalizer(.bass)
        var gate = try XCTUnwrap(SegmentConfirmation(before: snapshot(.confirmed, old, id: 1),
            after: snapshot(.queued, old, target: target), target: target))
        XCTAssertEqual(gate.update(snapshot(.sent, target, target: target)), .waiting)
        XCTAssertEqual(gate.update(snapshot(.confirmed, target, target: target)), .play)
        XCTAssertEqual(gate.update(snapshot(.confirmed, target, target: target)), .hold)
    }
}
