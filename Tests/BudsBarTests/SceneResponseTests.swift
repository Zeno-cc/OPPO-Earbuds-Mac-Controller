import Foundation
import BudsCore
import Testing
@testable import BudsBar

@MainActor @Suite struct SceneResponseTests {
    private func request() -> SceneExecutionState {
        let scene = SceneDefinition(name: "测试", noise: .ancLevel(.max), eq: .preset(.bass), gameMode: .enabled(true))
        return SceneExecutionState(scene: scene, source: "panel", sessionID: UUID(), generation: 2, acceptedAt: 0)
    }

    @Test(arguments: [0.030, 0.800])
    func independentConfirmations(gap: Double) {
        var run = request()
        var motion = SceneResponse()
        motion.receive(run, style: .game, now: 0)
        run.install([.init(action: .equalizer(.bass), unchanged: true),
                     .init(action: .ancLevel(.max)), .init(action: .gameMode(true))])
        for phase in [SceneStepPhase.queued, .sent, .confirmed] {
            run.update(step: 1, phase: phase)
            motion.receive(run, style: .sleep, now: 1)
        }
        run.update(step: 2, phase: .confirmed)
        motion.receive(run, style: .sleep, now: 1 + gap)
        #expect(motion.gather == nil)
        run.finish()
        motion.receive(run, style: .sleep, now: 1 + gap)
        motion.receive(run, style: .sleep, now: 5)
        #expect(motion.style == .game)
        #expect(motion.pulses == [1: 1, 2: 1 + gap])
        #expect(abs(motion.pulse(1, at: 1.060) - 1) < 1e-8)
        #expect(motion.pulse(1, at: 1.121) == 0)
        #expect(motion.gather == 1 + gap + 0.120)
        #expect(abs(motion.end - (1.340 + gap)) < 1e-8)
        motion.baseline(run, style: .generic, reduced: false)
        #expect(motion.end == 0)
        #expect(run.showsCheck)
    }

    @Test func staticOutcomes() {
        var motion = SceneResponse()
        var run = request()
        motion.receive(run, style: .game, now: 0)
        run.finish(failure: .invalidScene)
        motion.receive(run, style: .game, now: 1)
        #expect(!run.showsCheck && motion.end == 0)
        #expect(!ScenePresentation.status(run).contains("0/0"))
        run = request()
        motion.receive(run, style: .game, now: 2)
        run.install([.init(action: .gameMode(true), unchanged: true)])
        run.finish()
        motion.receive(run, style: .game, now: 3)
        #expect(run.showsCheck && motion.end == 0)
    }

    @Test(arguments: [SceneStepPhase.queued, .sent, .unconfirmed])
    func stopAndRetry(phase: SceneStepPhase) {
        var run = request()
        var motion = SceneResponse()
        motion.receive(run, style: .game, now: 0)
        run.install([.init(action: .ancLevel(.max)), .init(action: .gameMode(true))])
        run.update(step: 0, phase: .confirmed)
        motion.receive(run, style: .game, now: 1)
        run.update(step: 1, phase: phase, wasSent: phase != .queued)
        if phase == .unconfirmed {
            run.finish(failure: .readbackTimeout)
            #expect(run.phase == .partial)
        } else {
            run.requestCancel()
            motion.receive(run, style: .game, now: 1.01)
            #expect(motion.end == 0)
            if phase == .sent { run.update(step: 1, phase: .unconfirmed) }
            run.finish(cancelled: true)
        }
        motion.receive(run, style: .game, now: 1.02)
        #expect(run.completedCount == 1 && !run.showsCheck && motion.end == 0)
        let retry = request()
        motion.receive(retry, style: .music, now: 2)
        motion.receive(run, style: .game, now: 3)
        #expect(motion.state == retry && motion.style == .music)
    }

    @Test func accessibilitySwitchFreezesGeometry() {
        var run = request()
        var motion = SceneResponse()
        motion.receive(run, style: .game, now: 0)
        run.install([.init(action: .gameMode(true))])
        run.update(step: 0, phase: .confirmed)
        run.finish()
        motion.receive(run, style: .game, now: 1)
        motion.setReduced(true, now: 1.15)
        motion.setReduced(false, now: 1.16)
        #expect(motion.frozenAt == 1.15)
        #expect(motion.end == 1.15 + 0.120)
    }
}
