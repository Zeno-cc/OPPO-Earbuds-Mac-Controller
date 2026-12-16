import BudsCore
import Testing
@testable import BudsBar

@MainActor @Suite struct BatteryResponseTests {
    @Test func reusedPanelWaitsForShowAndReplaysOnce() throws {
        let panel = PanelBatteryPresentation()
        var state = PresentationResponse()
        func receive(_ time: Double, level: Int = 70) -> BatteryResponse.Frame? {
            let items = BatteryPresentation(vendor: BatteryState(left: .init(level: level)),
                                            system: BatteryState(), placement: EarbudsPlacementState()).items
            state.receive(ResponseInput(instance: panel.instance, device: "A", generation: 7,
                                        visible: panel.visible, reconnect: false, reduced: false,
                                        items: items), at: time)
            return state.battery(.left, at: time)
        }
        #expect(receive(0) == nil)
        for start in [1.0, 3.0] {
            panel.didShow()
            #expect(receive(start)?.fraction == 0)
            panel.didShow()
            let moving = try #require(receive(start + 0.15))
            #expect(moving.fraction > 0 && moving.fraction < 0.7)
            #expect(moving.glow == 1)
            let settling = try #require(receive(start + 0.38))
            #expect(settling.fraction == 0.7)
            #expect(settling.glow > 0 && settling.glow < 1)
            #expect(receive(start + 0.45)?.glow == 0)
            #expect(receive(start + 0.5, level: 80)?.fraction == 0.7)
            #expect(receive(start + 0.6, level: 80)?.glow == 0)
            #expect(receive(start + 0.8, level: 80)?.fraction == 0.8)
            panel.didClose()
            #expect(receive(start + 1) == nil)
        }
    }

    @Test func projectionAndWidths() {
        #expect(BatteryLiquid.policy.criticalThreshold == 10)
        #expect(BatteryLiquid.policy.warningThreshold == 20)
        for level in [nil, -1, 0, 10, 11, 20, 21, 50, 99, 100, 101] as [Int?] {
            let reading = BatteryReading(level: level, isCharging: true)
            let projection = BatteryPresentation(vendor: BatteryState(left: reading),
                                                 system: BatteryState(), placement: EarbudsPlacementState())
            var bar = BatteryResponse()
            bar.update(reading, at: 0, reduced: false)
            guard let level, (0...100).contains(level) else {
                #expect(projection.items.isEmpty)
                #expect(bar.end == 0)
                continue
            }
            #expect(projection.items.map(\.kind) == [.left])
            #expect(bar.sample(0).fraction == 0)
            #expect(abs(bar.sample(0.36).fraction * 30 - Double(level) * 0.3) < 0.00001)
            #expect(bar.sample(0.36).roundness > 0.99)
            #expect(bar.sample(0.44).roundness == 0)
            #expect(bar.sample(0.3).sweepAlpha == 0)
            #expect(bar.sample(0.56).sweepAlpha == (level == 0 || level == 100 ? 0 : 0.22))
            #expect(bar.sample(0.7).sweepAlpha == 0)
            #expect(bar.sample(0.44).edge == (level == 100 ? 0.2 : 0))
        }
    }

    @Test func interruptionAndEffects() {
        var bar = BatteryResponse()
        func update(_ level: Int, _ charging: Bool, _ time: Double) {
            bar.update(.init(level: level, isCharging: charging), at: time, reduced: false)
        }
        update(50, true, 0)
        let width = bar.sample(0.1).fraction
        update(80, false, 0.1)
        #expect(bar.sample(0.1).fraction == width)
        #expect(bar.sample(0.33).fraction == 0.8)
        #expect(bar.sample(0.56).sweepAlpha == 0)
        update(80, true, 1)
        update(80, true, 1.1)
        #expect(bar.sample(1.12).sweepAlpha == 0.22)
        #expect(bar.sample(1.25).sweepAlpha == 0)
        update(81, false, 2)
        update(81, true, 2.1)
        update(81, false, 2.2)
        #expect(bar.sample(2.21).sweepAlpha == 0)
        update(100, true, 3)
        #expect(bar.sample(3.21).edge == 0)
        #expect(bar.sample(3.23).edge > 0)
        #expect(bar.sample(3.23).sweepAlpha == 0)
        update(100, true, 3.4)
        #expect(bar.sample(3.41).edge == 0)
        update(99, false, 4)
        update(100, false, 5)
        #expect(bar.sample(5.23).edge > 0)
    }

    @Test func splitLossAndReopening() {
        let half = BatteryReading(level: 50)
        func items(_ battery: BatteryState) -> [BatteryPresentation.Item] {
            BatteryPresentation(vendor: battery, system: BatteryState(), placement: EarbudsPlacementState()).items
        }
        var state = PresentationResponse()
        var input = ResponseInput(instance: 1, device: "A", visible: true,
                                  reconnect: true, reduced: false, items: [])
        state.receive(input, at: 0)
        input.items = items(.init(combined: half))
        state.receive(input, at: 1)
        #expect(state.battery(.combined, at: 1)?.fraction == 0)
        input.items = items(.init(left: half))
        state.receive(input, at: 2)
        #expect(state.battery(.left, at: 2)?.fraction == 0)
        input.items = items(.init(left: half, right: half))
        state.receive(input, at: 3)
        #expect(state.battery(.left, at: 3)?.fraction == 0.5)
        #expect(state.battery(.right, at: 3)?.fraction == 0)
        input.items = []
        state.receive(input, at: 3.1)
        #expect(state.end < 3.1)
        input.items = items(.init(right: half))
        state.receive(input, at: 4)
        #expect(state.battery(.right, at: 4)?.fraction == 0.5)
        input.instance += 1
        state.receive(input, at: 5)
        #expect(state.battery(.right, at: 5)?.fraction == 0)
    }

    @Test func reducedMotionNeverSweeps() {
        var bar = BatteryResponse()
        let reading = BatteryReading(level: 50, isCharging: true)
        bar.update(reading, at: 0, reduced: false)
        bar.update(reading, at: 0.1, reduced: true)
        #expect(bar.sample(0.15).fraction == 0.5)
        #expect(bar.sample(0.15).glow == 0)
        #expect(bar.sample(0.15).previousAlpha > 0)
        bar.update(reading, at: 0.2, reduced: false)
        #expect(bar.sample(0.23).alpha == 1)
        #expect(bar.sample(0.56).sweepAlpha == 0)
    }
}
