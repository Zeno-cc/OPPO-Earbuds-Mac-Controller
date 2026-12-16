import AppKit
import BudsCore
import SwiftUI
import XCTest
@testable import BudsBar

/// Production views in native hosts, with synthetic display geometry and device readings.
final class HUDWindowPreviewTests: XCTestCase {
    private let screen = HUDDisplay(id: 1, frame: CGRect(x: -1440, y: 0, width: 1440, height: 900),
        visible: CGRect(x: -1440, y: 0, width: 1440, height: 868), scale: 2, inset: 32,
        left: CGRect(x: -1440, y: 868, width: 630, height: 32),
        right: CGRect(x: -630, y: 868, width: 630, height: 32))

    @MainActor
    func testHUDSamples() async throws {
        _ = NSApplication.shared
        for style in [HUDStyle.automatic, .floating, .classic] {
            let model = ConnectionHUDViewModel()
            model.snapshot = HUDSnapshot(deviceName: "OPPO Enco Air5 Pro", isConnected: true,
                battery: BatteryPresentation(vendor: BatteryState(left: .init(level: 100), right: .init(level: 100),
                    enclosure: .init(level: 50)),
                    system: BatteryState(), placement: EarbudsPlacementState()),
                noiseControlText: "降噪 · 深度", equalizerText: "原声")
            model.presentationState = .expanded
            let state = render(style, size: HUDPanelLayout.maximumSize, event: .connected)
            try draw("connected-" + style.rawValue, state: state,
                     view: ConnectionHUDView(model: model, surface: state))
            model.event = .reconnected
            let reconnect = render(style, size: HUDPanelLayout.maximumSize, event: .reconnected)
            try draw("reconnected-" + style.rawValue, state: reconnect,
                     view: ConnectionHUDView(model: model, surface: reconnect))
            model.event = .unexpectedDisconnected
            model.snapshot = HUDSnapshot(deviceName: "OPPO Enco Air5 Pro", isConnected: false,
                battery: BatteryPresentation(vendor: BatteryState(), system: BatteryState(),
                                             placement: EarbudsPlacementState()))
            let disconnected = render(style, size: HUDPanelLayout.expandedSize(
                event: .unexpectedDisconnected, hasBattery: false, hasMode: false), event: .unexpectedDisconnected)
            try draw("disconnected-" + style.rawValue, state: disconnected,
                     view: ConnectionHUDView(model: model, surface: disconnected))
            let samples: [(String, QuickActionFeedback)] = [
                ("waiting", .scenePending("正在等待耳机确认游戏模式…")),
                ("confirmed", .confirmed(.transparency, nil)),
                ("partial", .sceneFailed("已完成 2 项，游戏模式未确认。耳机返回的状态与请求不同，请重新读取后确认。"))
            ]
            for (name, feedback) in samples {
                let quick = QuickActionHUDModel()
                quick.feedback = feedback
                let state = render(style, size: feedback.size)
                try draw(name + "-" + style.rawValue, state: state,
                         view: QuickActionHUDView(model: quick, surface: state))
            }
        }
    }

    @MainActor
    private func render(_ style: HUDStyle, size: CGSize, event: ConnectionHUDEvent? = nil) -> HUDRenderState {
        let state = HUDRenderState()
        let (layout, content) = screen.presentation(style: style, size: size,
            canvas: HUDPanelLayout.maximumSize, connectionEvent: event)
        state.layout = layout
        state.contentSize = content
        state.pose = HUDPose(size: layout.expandedSize(for: content), alpha: 1, reveal: 1)
        return state
    }

    @MainActor
    private func draw<V: View>(_ name: String, state: HUDRenderState, view: V) throws {
        let layout = try XCTUnwrap(state.layout)
        let surface = HUDSurface()
        surface.install(view)
        let panel = surface.panel
        panel.appearance = NSAppearance(named: layout.classic ? .darkAqua : .aqua)
        panel.setFrame(layout.frame, display: false)
        let host = try XCTUnwrap(panel.contentViewController as? NSHostingController<V>)
        host.view.layoutSubtreeIfNeeded()
        host.view.displayIfNeeded()
        XCTAssertEqual(host.view.bounds.size, layout.frame.size)
        XCTAssertTrue(host.sizingOptions.isEmpty)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.isVisible)
        let bitmap = try XCTUnwrap(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        // Offscreen cacheDisplay captures glass without the desktop behind it.
        // Composite behind the real pixels, leaving the production foreground unchanged.
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        let cg = context.cgContext
        cg.saveGState()
        cg.setBlendMode(.destinationOver)
        let backdrop = layout.classic ? NSColor(calibratedWhite: 0.16, alpha: 1)
            : NSColor(calibratedRed: 0.86, green: 0.91, blue: 0.97, alpha: 1)
        cg.setFillColor(backdrop.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: CGFloat(bitmap.pixelsWide), height: CGFloat(bitmap.pixelsHigh)))
        cg.restoreGState()
        cg.flush()
        if let path = ProcessInfo.processInfo.environment["HUD_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent(name + ".png"))
        }
    }
}

extension HUDWindowPreviewTests {
    @MainActor
    func testScreenLockAndUntrustedCameraFallback() async {
        let external = HUDDisplay(id: 2, frame: CGRect(x: 0, y: -200, width: 1920, height: 1080),
            visible: CGRect(x: 0, y: -200, width: 1920, height: 1080),
            scale: 1, inset: 0, left: nil, right: nil)
        let pointer = CGPoint(x: 120, y: 100)
        XCTAssertEqual(HUDDisplay.select([screen, external], locked: nil, pointer: pointer)?.id, 2)
        XCTAssertEqual(HUDDisplay.select([screen, external], locked: 1, pointer: pointer)?.id, 1)
        XCTAssertEqual(HUDDisplay.select([external], locked: 1, pointer: pointer)?.id, 2)
        let size = HUDPanelLayout.maximumSize
        let attached = screen.layout(style: .automatic, content: size)
        XCTAssertEqual(attached.frame.maxY, screen.frame.maxY)
        XCTAssertEqual(attached.frame.midX, screen.frame.midX)
        XCTAssertGreaterThanOrEqual(attached.clearance, screen.inset)
        XCTAssertFalse(screen.layout(style: .floating, content: size).attached)
        let classic = screen.layout(style: .classic, content: size)
        XCTAssertEqual(classic.frame.maxX, screen.visible.maxX - 24)
        XCTAssertEqual(classic.frame.maxY, screen.visible.maxY - 22)
        let invalid = HUDDisplay(id: 3, frame: screen.frame, visible: screen.frame, scale: 2,
            inset: screen.inset, left: screen.left, right: nil)
        let fallback = invalid.layout(style: .automatic, content: size)
        XCTAssertFalse(fallback.attached)
        XCTAssertLessThan(fallback.frame.maxY, screen.frame.maxY - screen.inset)
        XCTAssertFalse(external.layout(style: .automatic, content: size).attached)
    }

    @MainActor
    func testConnectionSizingFollowsDisplayAndStyle() async {
        let external = HUDDisplay(id: 2, frame: screen.frame, visible: screen.visible,
                                  scale: 1, inset: 0, left: nil, right: nil)
        let full = HUDPanelLayout.maximumSize
        for display in [screen, external, screen] {
            for style in [HUDStyle.automatic, .floating, .classic] {
                for event in [ConnectionHUDEvent.connected, .reconnected, .unexpectedDisconnected] {
                    let standard = HUDPanelLayout.expandedSize(event: event, hasBattery: true, hasMode: true)
                    let (layout, content) = display.presentation(style: style, size: standard,
                        canvas: full, connectionEvent: event)
                    if display.id == screen.id && style == .automatic {
                        XCTAssertEqual(layout.frame.size, CGSize(width: 280, height: 92))
                        let disconnected = event == .unexpectedDisconnected
                        XCTAssertEqual(content, disconnected ? CGSize(width: 232, height: 44)
                                                             : CGSize(width: 256, height: 58))
                        let shell = layout.expandedSize(for: content)
                        XCTAssertEqual(shell, disconnected ? CGSize(width: 256, height: 78) : layout.frame.size)
                        let path = HUDOutline(shoulder: layout.shoulder).path(in: layout.bounds(size: shell))
                        XCTAssertTrue(path.contains(CGPoint(x: 140, y: 60)))
                        XCTAssertEqual(path.contains(CGPoint(x: 140, y: 85)), !disconnected)
                    } else {
                        XCTAssertEqual(content, standard)
                        XCTAssertEqual(layout.frame.size, full)
                    }
                }
            }
        }
        let quick = CGSize(width: 268, height: 64)
        let (layout, content) = screen.presentation(style: .automatic, size: quick,
            canvas: full, connectionEvent: nil)
        XCTAssertEqual(content, quick)
        XCTAssertEqual(layout, screen.layout(style: .automatic, content: full))
    }

    @MainActor
    func testContinuousReversalAndShoulderHitArea() async {
        let layout = screen.layout(style: .automatic, content: HUDPanelLayout.attachedCanvas)
        let start = HUDPose(size: CGSize(width: 204, height: 34), alpha: 1, reveal: 0)
        let end = HUDPose(size: layout.frame.size, alpha: 1, reveal: 1)
        let entry = HUDMotion(from: start, to: end, start: 0, duration: HUDMotion.entry)
        XCTAssertEqual(entry.sample(at: 0.10).size.height, start.size.height)
        XCTAssertEqual(entry.sample(at: 0.20).size.width, end.size.width)
        XCTAssertLessThan(entry.sample(at: 0.20).size.height, end.size.height)
        XCTAssertEqual(entry.sample(at: 0.52), end)
        let exit = HUDMotion(from: end, to: start, start: 1, duration: HUDMotion.exit)
        let interrupted = exit.sample(at: 1.15)
        let resume = HUDMotion(from: interrupted, to: end, start: 1.15, duration: MotionTokens.standard)
        XCTAssertEqual(resume.sample(at: 1.15), interrupted)
        XCTAssertEqual(resume.sample(at: 1.4), end)
        let path = HUDOutline(shoulder: layout.shoulder).path(in: layout.bounds(size: end.size))
        XCTAssertFalse(path.contains(CGPoint(x: 1, y: 50)))
        XCTAssertTrue(path.contains(CGPoint(x: layout.frame.width / 2, y: 50)))
    }

    @MainActor
    func testGameReceiptWaitsForMatchingConfirmation() async {
        var timers: [DispatchWorkItem] = []
        let hud = QuickActionHUDController { _, item in timers.append(item) }
        defer { hud.dismissImmediately() }
        hud.surface.pointer = { CGPoint(x: -100000, y: -100000) }
        var receipt = CommandReceipt(requestID: UUID(), sessionID: nil, generation: nil, feature: .gameMode)
        hud.receiveIntent(receipt)
        receipt.stage = .sent
        hud.receiveIntent(receipt)
        XCTAssertEqual(hud.visibleFeedback, .scenePending("正在等待耳机确认游戏模式…"))
        let stale = CommandReceipt(requestID: UUID(), sessionID: nil, generation: nil,
                                   feature: .gameMode, stage: .terminal, result: .confirmed)
        hud.receiveIntent(stale)
        XCTAssertTrue(timers.isEmpty)
        receipt.stage = .terminal
        receipt.result = .unconfirmed
        hud.receiveIntent(receipt)
        XCTAssertEqual(hud.visibleFeedback, .failed("游戏模式未确认"))
        XCTAssertEqual(timers.count, 1)
        receipt.stage = .accepted
        receipt.result = nil
        hud.receiveIntent(receipt)
        receipt.stage = .terminal
        receipt.result = .confirmed
        hud.receiveIntent(receipt)
        XCTAssertEqual(hud.visibleFeedback, .sceneCompleted("游戏模式已确认"))
    }
}
