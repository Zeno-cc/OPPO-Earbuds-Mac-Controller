import Foundation
import Testing
@testable import BudsBar

@Suite struct ReunionResponseTests {
    @Test func approvedEventsOnly() {
        var experience = ConnectionExperience()
        let origin = Date(timeIntervalSince1970: 100)
        func observe(_ connected: Bool, _ time: Double, device: String = "A",
                     manual: Bool = false) -> [ConnectionExperienceEffect] {
            experience.observe(.init(isConnected: connected, suppressUnexpectedDisconnect: manual,
                                     deviceIdentity: device), at: origin.addingTimeInterval(time))
        }
        #expect(observe(true, 0) == [.establishBaseline])
        #expect(observe(false, 1) == [.scheduleUnexpectedDisconnect(after: 0.65)])
        #expect(observe(true, 1.2) == [.cancelUnexpectedDisconnect, .present(.reconnected)])
        #expect(observe(true, 1.3).isEmpty)
        _ = observe(false, 2)
        #expect(!observe(true, 2.1).contains(.present(.reconnected)))
        _ = observe(false, 8)
        #expect(experience.confirmUnexpectedDisconnect(at: origin.addingTimeInterval(9))
                == .present(.unexpectedDisconnected))
        #expect(observe(true, 10) == [.present(.reconnected)])
        _ = observe(false, 11, manual: true)
        #expect(observe(true, 12) == [.present(.connected)])
        #expect(!observe(true, 13, device: "B").contains(.present(.reconnected)))
    }

    @Test func oneOriginAcrossLayoutsAndRefreshes() {
        var state = PresentationResponse()
        var input = ResponseInput(instance: 1, device: "A", visible: false,
                                  reconnect: true, reduced: false, items: [])
        state.receive(input, at: 0)
        #expect(state.end == 0)
        input.visible = true
        state.receive(input, at: 1)
        state.receive(input, at: 1.1)
        let peak = state.pose(at: 1.2, compact: false)
        #expect(abs(peak.distance - 2.5) < 0.00001)
        #expect(abs(peak.angle - 3) < 0.00001)
        #expect(abs(peak.light - 0.18) < 0.00001)
        #expect(abs(state.pose(at: 1.2, compact: true).distance - 2) < 0.00001)
        let outside = state.pose(at: 1.36, compact: true)
        #expect(abs(outside.distance + 0.5) < 0.00001)
        #expect(abs(outside.angle + 0.8) < 0.00001)
        #expect(abs(outside.light - 0.08) < 0.00001)
        #expect(state.pose(at: 1.52, compact: false) == ReunionPose())
        input.instance += 1
        state.receive(input, at: 2)
        #expect(state.pose(at: 2.1, compact: true).distance > 0)
        input.generation += 1
        state.receive(input, at: 2.11)
        #expect(state.pose(at: 2.2, compact: true) == ReunionPose())
        input.instance += 1
        input.reconnect = false
        state.receive(input, at: 3)
        #expect(state.pose(at: 3.2, compact: false) == ReunionPose())
    }

    @Test func reductionAndExit() {
        var state = PresentationResponse()
        var input = ResponseInput(instance: 1, device: nil, visible: true,
                                  reconnect: true, reduced: true, items: [])
        state.receive(input, at: 0)
        let fading = state.pose(at: 0.06, compact: false)
        #expect(fading.distance == 0 && fading.opacity > 0 && fading.opacity < 1)
        #expect(state.pose(at: 0.12, compact: false) == ReunionPose())
        input.reduced = false
        input.instance += 1
        state.receive(input, at: 1)
        input.reduced = true
        state.receive(input, at: 1.1)
        input.reduced = false
        state.receive(input, at: 1.15)
        #expect(state.pose(at: 1.2, compact: true).distance == 0)
        input.visible = false
        state.receive(input, at: 1.21)
        #expect(state.end == 0)
    }
}
