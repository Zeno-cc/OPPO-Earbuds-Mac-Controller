import XCTest
@testable import BudsCore

final class ScenePlannerTests: XCTestCase {
    private let sessionID = UUID()

    private func observation(_ values: [ControlFeature: FeatureObservationValue] = [:],
                             observedAt: TimeInterval = 10, generation: UInt64 = 1,
                             evidenceSession: UUID? = nil, evidenceGeneration: UInt64? = nil) -> SessionObservation {
        var state = EarbudsState()
        state.connectionGeneration = generation
        return SessionObservation(sessionID: sessionID, connectionState: .ready, intent: .automatic,
            state: state, features: values.mapValues {
                FeatureObservation(value: $0, source: .report, sessionID: evidenceSession ?? sessionID,
                    generation: evidenceGeneration ?? generation, observedAt: observedAt)
            })
    }

    func testT1701AllKeepCannotBeSavedOrPlanned() {
        let scene = SceneDefinition(name: "保持")
        XCTAssertTrue(scene.isAllKeep)
        XCTAssertEqual(scene.validationError, .allKeep)
        XCTAssertThrowsError(try ScenePlanner.plan(scene, observation: observation(), now: 10)) {
            XCTAssertEqual($0 as? ScenePlanError, .invalidScene(.allKeep))
        }
    }

    func testVisibleNameLengthTrimAndSnapshotValidation() {
        var scene = SceneDefinition(name: "  专注  ", gameMode: .enabled(false))
        XCTAssertNil(scene.validationError)
        scene.name = String(repeating: "耳", count: 24)
        XCTAssertNil(scene.validationError)
        scene.name += "机"
        XCTAssertEqual(scene.validationError, .invalidName)
        scene.name = " \n "
        XCTAssertEqual(scene.validationError, .invalidName)
        scene.name = "专注"
        scene.eq = .customSnapshot(SceneEQSnapshot(name: "invalid", gainsDb: [0]))
        XCTAssertEqual(scene.validationError, .invalidEQSnapshot)
    }

    func testT1702DepthIsOneLevelActionAndPlainANCMakesNoLevelClaim() throws {
        let deep = SceneDefinition(name: "专注", noise: .ancLevel(.max))
        let plan = try ScenePlanner.plan(deep, observation: observation(), now: 10)
        XCTAssertEqual(plan.map(\.action), [.ancLevel(.max)])
        let simple = SceneDefinition(name: "降噪", noise: .mode(.noiseCancellation))
        let actual = observation([.noise: .noise(.noiseCancellation, .mild)])
        XCTAssertTrue(try XCTUnwrap(ScenePlanner.plan(simple, observation: actual, now: 10).first).unchanged)
        XCTAssertFalse(try XCTUnwrap(ScenePlanner.plan(deep, observation: actual, now: 10).first).unchanged)
    }

    func testT1703OneEQSlotAndKeepOmittedInEQNoiseGameOrder() throws {
        let curve = CustomEqualizer(name: "曲线", frequencies: CustomEqualizer.bandFrequencies,
            gains: Array(repeating: 0, count: 10), prefix: [0, 250, 6, 7])
        let snapshot = SceneEQSnapshot(name: curve.name, gainsDb: curve.gains)
        for eq in [SceneEQTarget.preset(.bass), .customSnapshot(snapshot)] {
            let scene = SceneDefinition(name: "组合", noise: .mode(.transparency), eq: eq, gameMode: .enabled(true))
            let plan = try ScenePlanner.plan(scene, observation: observation(), boundCurve: curve, now: 10)
            XCTAssertEqual(plan.map { $0.action.feature }, [.equalizer, .noise, .gameMode])
            XCTAssertEqual(plan.filter { $0.action.feature == .equalizer }.count, 1)
        }
        let game = SceneDefinition(name: "游戏", gameMode: .enabled(true))
        XCTAssertEqual(try ScenePlanner.plan(game, observation: observation(), now: 10).map(\.action), [.gameMode(true)])
    }

    func testFiveSecondInclusiveBoundaryAndWrongSessionNeverSkip() throws {
        let scene = SceneDefinition(name: "交流", noise: .mode(.transparency))
        let actual = observation([.noise: .noise(.transparency, nil)])
        XCTAssertTrue(try XCTUnwrap(ScenePlanner.plan(scene, observation: actual, now: 15).first).unchanged)
        XCTAssertFalse(try XCTUnwrap(ScenePlanner.plan(scene, observation: actual, now: 15.001).first).unchanged)
        XCTAssertFalse(try XCTUnwrap(ScenePlanner.plan(scene, observation: actual, now: 9).first).unchanged)
        for invalid in [
            observation([.noise: .noise(.transparency, nil)], evidenceSession: UUID()),
            observation([.noise: .noise(.transparency, nil)], evidenceGeneration: 2),
            observation()
        ] {
            XCTAssertFalse(try XCTUnwrap(ScenePlanner.plan(scene, observation: invalid, now: 10).first).unchanged)
        }
    }

    func testCustomEQSkipRequiresSelectedBoundIDAndUnchangedContent() throws {
        let curve = CustomEqualizer(name: "音乐", frequencies: CustomEqualizer.bandFrequencies,
            gains: Array(repeating: 0, count: 10), prefix: [0, 250, 6, 4])
        let scene = SceneDefinition(name: "听歌", eq: .customSnapshot(SceneEQSnapshot(name: curve.name, gainsDb: curve.gains)))
        for selected in [false, true] {
            let actual = observation([.equalizer: .customEqualizers([curve.selecting(selected)])])
            XCTAssertEqual(try XCTUnwrap(ScenePlanner.plan(scene, observation: actual, boundCurve: curve, now: 10).first).unchanged,
                           selected)
        }
        let otherID = CustomEqualizer(name: curve.name, frequencies: curve.frequencies, gains: curve.gains,
            prefix: [1, 250, 6, 8])
        XCTAssertFalse(try XCTUnwrap(ScenePlanner.plan(scene,
            observation: observation([.equalizer: .customEqualizers([otherID])]), boundCurve: curve, now: 10).first).unchanged)
        XCTAssertThrowsError(try ScenePlanner.plan(scene, observation: observation(), now: 10))
    }

    func testT1708MatchUsesNonKeepEvidenceAndExternalChangeDeviates() {
        let scene = SceneDefinition(name: "交流", noise: .mode(.transparency))
        XCTAssertEqual(ScenePlanner.match(scene, observation: observation()), .awaitingSync)
        XCTAssertEqual(ScenePlanner.match(scene, observation: observation([.noise: .noise(.transparency, nil)])), .matching)
        XCTAssertEqual(ScenePlanner.match(scene, observation: observation([.noise: .noise(.off, nil)])), .deviated)
        XCTAssertEqual(ScenePlanner.match(scene, observation: observation([.noise: .noise(.transparency, nil)],
            evidenceGeneration: 2)), .awaitingSync)
        XCTAssertEqual(ScenePlanner.match(scene, observation: nil), .awaitingSync)
    }

    func testReducerRetainsPartialAndSealsTerminalAgainstLateEvents() {
        let scene = SceneDefinition(name: "组合", noise: .ancLevel(.max), eq: .preset(.bass), gameMode: .enabled(false))
        var state = SceneExecutionState(scene: scene, source: "panel", sessionID: sessionID, generation: 1, acceptedAt: 10)
        XCTAssertEqual(state.deadline, 25)
        state.install([.init(action: .equalizer(.bass)), .init(action: .ancLevel(.max)), .init(action: .gameMode(false))])
        state.update(step: 0, phase: .confirmed, wasSent: true)
        state.update(step: 1, phase: .unconfirmed, wasSent: true, failure: .readbackTimeout)
        state.finish(failure: .readbackTimeout)
        XCTAssertEqual(state.phase, .partial)
        XCTAssertEqual(state.steps.map(\.phase), [.confirmed, .unconfirmed, .skipped])
        let terminal = state
        state.update(step: 1, phase: .confirmed)
        state.requestCancel()
        state.finish(cancelled: true)
        state.install([])
        XCTAssertEqual(state, terminal)
    }
}
