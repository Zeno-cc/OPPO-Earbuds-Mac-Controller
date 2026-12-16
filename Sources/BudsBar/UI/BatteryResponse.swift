import BudsCore
import SwiftUI

struct BatteryResponse: Equatable {
    private var level: Int?
    private var charging = false
    private var seen = false
    private var start = 0.0
    private var from = 0.0
    private var duration = 0.0
    private var injectionEnd = 0.0
    private var sweep: Double?
    private var full: Double?
    private var fade: Double?
    private var oldWidth = 0.0
    private var oldAlpha = 0.0
    private var oldEdge = 0.0

    var end: Double {
        max(start + duration, injectionEnd, (sweep ?? -1) + 0.24,
            (full ?? -1) + 0.16, (fade ?? -1) + 0.12)
    }

    struct Frame {
        var fraction: Double
        var glow: Double
        var roundness: Double
        var sweepPosition: Double
        var sweepAlpha: Double
        var edge: Double
        var previous: Double
        var previousAlpha: Double
        var alpha: Double
    }

    func sample(_ now: Double) -> Frame {
        let target = Double(level ?? 0) / 100
        let t = duration > 0 ? min(1, max(0, (now - start) / duration)) : 1
        let width = t == 1 ? target : from + (target - from) * ResponseMotion.ease(t)
        let s = sweep.map { now - $0 } ?? -1
        let f = full.map { now - $0 } ?? -1
        let p = fade.map { ResponseMotion.ease(min(1, max(0, (now - $0) / 0.12))) } ?? 1
        let remaining = injectionEnd - now
        let glow = injectionEnd > 0 && width > 0
            ? max(0, min(1, (now - start) / 0.05, remaining / 0.14)) : 0
        return Frame(fraction: width, glow: glow,
                     roundness: 1 - ResponseMotion.smooth(min(1, max(0, (now - injectionEnd + 0.08) / 0.08))),
                     sweepPosition: min(1, max(0, s / 0.24)),
                     sweepAlpha: 0.22 * max(0, min(1, s / 0.04, (0.24 - s) / 0.04)),
                     edge: f >= 0 && f < 0.16 ? 0.2 * (1 - ResponseMotion.ease(f / 0.16)) : oldEdge * (1 - p),
                     previous: oldWidth, previousAlpha: oldAlpha * (1 - p), alpha: p)
    }

    mutating func update(_ reading: BatteryReading?, at now: Double, reduced: Bool) {
        guard let next = reading?.level, (0...100).contains(next) else {
            let remembered = seen
            self = BatteryResponse()
            seen = remembered
            return
        }
        let first = !seen
        let restored = seen && level == nil
        let changed = level != next
        let beginsCharging = !charging && reading?.isCharging == true
        let current = sample(now)
        let active = now < end
        seen = true
        level = next
        charging = reading?.isCharging == true
        if restored || reduced {
            if restored || changed || beginsCharging || (active && fade == nil) {
                oldWidth = current.fraction
                oldAlpha = current.alpha
                oldEdge = next == 100 ? current.edge : 0
                duration = 0
                injectionEnd = 0
                full = nil
                sweep = nil
                fade = restored ? nil : now
            }
            return
        }
        if changed {
            fade = nil
            from = current.fraction
            start = now
            duration = first ? 0.36 : 0.22
            injectionEnd = first ? now + 0.44 : 0
            full = next == 100 ? max(injectionEnd, start + duration) : nil
        }
        if !charging || next == 0 || next == 100 {
            sweep = nil
        } else if beginsCharging {
            sweep = max(now, injectionEnd)
        } else if changed, let scheduled = sweep, scheduled > now {
            // A new target superseded the initial fill before its deferred sweep.
            sweep = start + duration
        }
    }
}

struct BatteryLiquid: View {
    let item: BatteryPresentation.Item
    let level: Int
    var panelGlow = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.presentationFrame) private var presentation
    private var charging: Bool { item.reading.isCharging == true }
    static let policy = BatteryNotificationPolicy()

    private var tint: Color {
        if level <= Self.policy.warningThreshold { return .orange }
        return charging ? .green : .accentColor.opacity(PanelDesignTokens.batteryAccentOpacity)
    }

    var body: some View {
        if let frame = presentation.response.battery(item.kind, at: presentation.time) {
            liquid(frame)
        }
    }

    private func liquid(_ frame: BatteryResponse.Frame) -> some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let width = proxy.size.width * frame.fraction
            let radius = min(width, height / 2) * frame.roundness
            ZStack(alignment: .leading) {
                if frame.previousAlpha > 0 {
                    Rectangle().fill(tint)
                        .frame(width: proxy.size.width * frame.previous)
                        .opacity(frame.previousAlpha)
                }
                if level == 0 {
                    Capsule().strokeBorder(.orange, lineWidth: 1).opacity(frame.alpha)
                }
                Rectangle().fill(tint)
                    .overlay(alignment: .trailing) {
                        if panelGlow && frame.glow > 0 {
                            if contrast == .increased || reduceTransparency {
                                Rectangle().fill(Color.primary)
                                    .frame(width: min(width, 1.5))
                                    .opacity(frame.glow)
                            } else {
                                LinearGradient(colors: [.clear, .white.opacity(0.46), .white],
                                               startPoint: .leading, endPoint: .trailing)
                                    .frame(width: min(width, 7))
                                    .opacity(frame.glow * 0.94)
                            }
                        }
                    }
                    .overlay(alignment: .leading) {
                        if frame.sweepAlpha > 0 {
                            Rectangle().fill(.white.opacity(frame.sweepAlpha))
                                .frame(width: 4)
                                .offset(x: (width + 4) * frame.sweepPosition - 4)
                        }
                    }
                    .overlay {
                        if frame.edge > 0 {
                            Rectangle().strokeBorder(.white.opacity(frame.edge), lineWidth: 1)
                        }
                    }
                    .frame(width: width)
                    .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: radius, topTrailingRadius: radius))
                    .opacity(frame.alpha)
            }
            .frame(width: proxy.size.width, height: height, alignment: .leading)
            .clipShape(Capsule())
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transaction { $0.animation = nil }
    }
}
