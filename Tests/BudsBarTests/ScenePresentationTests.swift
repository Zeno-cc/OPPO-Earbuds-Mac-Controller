import AppKit
@testable import BudsCore
import SwiftUI
import Testing
@testable import BudsBar

@MainActor @Suite struct ScenePresentationTests {
    private func scene(order: Int = 0, favorite: Bool = true) -> SceneDefinition {
        SceneDefinition(name: "长中文场景名称测试", order: order, isFavorite: favorite,
            noise: .ancLevel(.max), gameMode: .enabled(false))
    }
    private func state() -> SceneExecutionState {
        SceneExecutionState(scene: scene(), source: "panel", sessionID: UUID(), generation: 1, acceptedAt: 0)
    }

    @Test func favoritesAndOverflowPreserveEverySceneAndOrder() {
        let input = (0..<8).reversed().map { scene(order: $0, favorite: $0 < 5) }
        let favorites = ScenePresentation.favorites(input)
        let overflow = ScenePresentation.overflow(input)
        #expect(favorites.map(\.order) == [0, 1, 2])
        #expect(overflow.map(\.order) == [3, 4, 5, 6, 7])
        #expect(Set((favorites + overflow).map(\.id)) == Set(input.map(\.id)))
    }

    @Test func summaryDescribesTargetsWithoutAnActivationPromise() {
        let content = ScenePresentation.summary(scene())
        #expect(content.contains(ANCLevel.max.label))
        #expect(content.contains("EQ 保持"))
        #expect(content.contains("游戏关闭"))
        #expect(!content.contains("已启用"))
    }

    @Test func partialAndSentCancellationKeepActualOutcomesReadable() {
        var partial = state()
        partial.install([ScenePlannedStep(action: .ancLevel(.max)), ScenePlannedStep(action: .gameMode(false))])
        partial.update(step: 0, phase: .confirmed, wasSent: true)
        partial.update(step: 1, phase: .unconfirmed, wasSent: true, failure: .readbackTimeout)
        partial.finish(failure: .readbackTimeout)
        #expect(ScenePresentation.status(partial).contains("部分完成 · 1/2"))
        #expect(ScenePresentation.detail(partial).contains("未确认，设置可能已生效"))
        var cancelled = state()
        cancelled.install([ScenePlannedStep(action: .ancLevel(.max)), ScenePlannedStep(action: .gameMode(false))])
        cancelled.update(step: 0, phase: .confirmed, wasSent: true)
        cancelled.requestCancel()
        cancelled.finish(failure: .cancelledAfterSend, cancelled: true)
        #expect(ScenePresentation.status(cancelled).contains("已停止后续步骤"))
        #expect(ScenePresentation.detail(cancelled).contains("游戏模式：未执行"))
    }

    @Test func quickHUDWaitsUntilActualSceneTerminalResult() {
        #expect(QuickActionFeedback.scenePending("等待 EQ").isPending)
        #expect(QuickActionFeedback.scenePending("等待 EQ").holdDuration == nil)
        #expect(!QuickActionFeedback.sceneCompleted("完成").isPending)
        #expect(QuickActionFeedback.sceneCompleted("完成").holdDuration != nil)
        #expect(QuickActionFeedback.sceneFailed("部分完成").holdDuration != nil)
    }

    @Test func runningProjectionDistinguishesSubmissionAndActualStepOutcome() {
        var value = state()
        value.install([ScenePlannedStep(action: .ancLevel(.max)), ScenePlannedStep(action: .gameMode(false))])
        value.update(step: 0, phase: .queued)
        #expect(ScenePresentation.status(value).contains("准备降噪确认"))
        value.update(step: 0, phase: .sent, wasSent: true)
        #expect(ScenePresentation.status(value).contains("已提交降噪，等待确认"))
        value.update(step: 0, phase: .confirmed, wasSent: true)
        #expect(value.phase == .running(0), "The synchronous confirmed intermediate state is reachable")
        #expect(ScenePresentation.status(value).contains("降噪已确认 · 1/2"))
        #expect(!ScenePresentation.status(value).contains("准备"))
        value.update(step: 1, phase: .unconfirmed, wasSent: true, failure: .readbackTimeout)
        #expect(ScenePresentation.status(value).contains("游戏模式未确认"))
        value.update(step: 1, phase: .failed, failure: .sendFailed)
        #expect(ScenePresentation.status(value).contains("游戏模式未完成"))
    }

    @Test func announcementsFollowReadableStagesNotRepeatedReceipts() {
        var queued = state()
        queued.install([ScenePlannedStep(action: .ancLevel(.max))])
        queued.update(step: 0, phase: .queued)
        #expect(ScenePresentation.shouldAnnounce(previous: nil, current: queued))
        #expect(!ScenePresentation.shouldAnnounce(previous: queued, current: queued))
        var sent = queued
        sent.update(step: 0, phase: .sent, wasSent: true)
        #expect(sent.phase == queued.phase)
        #expect(ScenePresentation.shouldAnnounce(previous: queued, current: sent))
        var confirmed = sent
        confirmed.update(step: 0, phase: .confirmed, wasSent: true)
        #expect(confirmed.phase == sent.phase)
        #expect(ScenePresentation.shouldAnnounce(previous: sent, current: confirmed))
        #expect(!ScenePresentation.shouldAnnounce(previous: confirmed, current: confirmed))
        var cancelled = sent
        cancelled.requestCancel()
        #expect(ScenePresentation.shouldAnnounce(previous: sent, current: cancelled))
        #expect(ScenePresentation.status(cancelled).contains("已请求停止后续"))
        var next = state()
        next.install([ScenePlannedStep(action: .ancLevel(.max))])
        next.update(step: 0, phase: .queued)
        #expect(ScenePresentation.shouldAnnounce(previous: queued, current: next), "A separate request deserves its own acknowledgement")
        #expect(!ScenePresentation.shouldAnnounce(previous: queued, current: nil))
        let shortcut = SceneExecutionState(scene: scene(), source: "quickMenu", sessionID: UUID(), generation: 1, acceptedAt: 0)
        #expect(!ScenePresentation.shouldAnnounce(previous: nil, current: shortcut, source: "panel"),
                "A hidden panel must not duplicate the shortcut HUD's announcement")
        #expect(ScenePresentation.shouldAnnounce(previous: nil, current: shortcut, source: "quickMenu"))
    }

    @Test func competingShortcutFailureKeepsScenePendingUntilItsOwnTerminal() {
        var running = state()
        running.install([ScenePlannedStep(action: .ancLevel(.max))])
        running.update(step: 0, phase: .sent, wasSent: true)
        for rejected in [QuickActionFeedback.failed("其他设置正在处理"), .sceneFailed("其他来源场景繁忙")] {
            let feedback = ScenePresentation.shortcutFeedback(rejected, activeScene: running)
            guard case .scenePending(let text) = feedback else { Issue.record("Lost active scene pending narration"); continue }
            #expect(text.contains("等待确认"))
            #expect(feedback.isPending)
            #expect(feedback.holdDuration == nil, "A busy attempt must not start a hide timer for the active scene")
        }
        running.update(step: 0, phase: .confirmed, wasSent: true)
        running.finish()
        let failure = QuickActionFeedback.failed("新的失败")
        #expect(ScenePresentation.shortcutFeedback(failure, activeScene: running) == failure)
        #expect(ScenePresentation.shortcutFeedback(failure, activeScene: nil) == failure)
    }

    @Test func oneHundredCompletedRunsReleaseHandlesAndLeaveNoRequestsOrExtraSessionObservers() throws {
        final class Transport: ControlTransport {
            var eventHandler: ((ControlTransportEvent) -> Void)?
            var isOpen = false
            func open() { isOpen = true; eventHandler?(.opened) }
            func close() { isOpen = false; eventHandler?(.closed) }
            func send(_ bytes: [UInt8]) -> Bool { isOpen }
        }
        let fixture = try LibraryTestFixture()
        let clock = TestClock()
        let transport = Transport()
        let session = EarbudsSession(profile: .encoAir5Pro, transport: transport,
            now: { clock.now }, scheduler: clock.schedule)
        session.open()
        clock.advance(by: 12)
        let service = BudsCommandService(session: session, targetDeviceID: "synthetic-device", now: { clock.now }, schedule: { delay, work in
            clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
        })
        let coordinator = SceneCoordinator(service: service, store: SceneStore(libraryStore: fixture.store()),
            profile: { .encoAir5Pro }, now: { clock.now }, schedule: { delay, work in
                clock.schedule(after: delay) { if !work.isCancelled { work.perform() } }
            })
        defer { coordinator.shutdown(); service.bind(session: nil, targetDeviceID: nil) }
        transport.eventHandler?(.bytes(BudsProtocol.makeFrame(0, 0, 4, 2, sequence: 90,
            payload: [3, 1, 1, 0, 1])))
        let definition = SceneDefinition(name: "交流", noise: .mode(.transparency))
        let baselineObservers = session.observerCount
        var submissionDurations: [TimeInterval] = []
        func runOnce() -> WeakRun {
            let startedAt = ProcessInfo.processInfo.systemUptime
            let run = coordinator.apply(definition)
            submissionDurations.append(ProcessInfo.processInfo.systemUptime - startedAt)
            #expect(run.state.phase == .completed)
            return WeakRun(run)
        }
        for _ in 0..<100 {
            let weak = runOnce()
            #expect(weak.value == nil)
            #expect(service.activeRequestCount == 0)
            #expect(!service.isWriteBusy)
            #expect(session.observerCount == baselineObservers)
        }
        clock.advance(by: 15)
        #expect(service.activeRequestCount == 0)
        #expect(!service.isWriteBusy)
        #expect(session.observerCount == baselineObservers)
        let sorted = submissionDurations.sorted()
        #expect(sorted.count == 100)
        let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        #expect(p95 <= 0.1, "Synthetic coordinator apply acceptance/terminal P95 must be <= 100 ms")
        if let output = ProcessInfo.processInfo.environment["SCENE_PREVIEW_DIR"] {
            let metrics = """
            Scope: synthetic transport, pure coordinator apply acceptance/terminal; all targets already satisfied.
            Not actual mouse/trackpad feedback, real-device latency, or a v1.6 energy/resource comparison.
            Runs: \(sorted.count)
            P95 seconds: \(String(format: "%.6f", p95))
            Maximum seconds: \(String(format: "%.6f", sorted.last ?? 0))
            Post-loop virtual clock drain: 15 seconds
            Active requests after drain: \(service.activeRequestCount)
            Write busy after drain: \(service.isWriteBusy)
            Session observers before/after: \(baselineObservers)/\(session.observerCount)
            """
            try metrics.write(to: URL(fileURLWithPath: output).appendingPathComponent("lifecycle-metrics.txt"),
                              atomically: true, encoding: .utf8)
        }
    }

    private final class WeakRun {
        weak var value: SceneRunHandle?
        init(_ run: SceneRunHandle) { value = run }
    }

    @Test func normalPendingErrorOfflineHaveIdenticalStatusHeightInBothAppearances() throws {
        var normal = state()
        normal.install([ScenePlannedStep(action: .ancLevel(.max), unchanged: true)])
        normal.finish()
        var pending = state()
        pending.install([ScenePlannedStep(action: .ancLevel(.max))])
        pending.update(step: 0, phase: .sent, wasSent: true)
        var error = state()
        error.finish(failure: .eqBindingStale)
        var offline = state()
        offline.finish(failure: .deviceNotReady)
        for (name, value) in [("normal", normal), ("pending", pending), ("error", error), ("offline", offline)] {
            for scheme in [ColorScheme.light, .dark] {
                let row = SceneStatusRow(state: value, idleMessage: "", cancel: {}, retry: {})
                    .frame(width: 328)
                    .background(scheme == .light ? Color.white : Color.black)
                    .environment(\.colorScheme, scheme)
                // ImageRenderer substitutes unsupported native controls. Draw the
                // real hosted AppKit view in a hidden window instead; never order it front.
                let rect = NSRect(x: 0, y: 0, width: 328, height: 42)
                let panel = NSPanel(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                defer { panel.close() }
                panel.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
                let host = NSHostingController(rootView: row)
                host.sizingOptions = []
                panel.contentViewController = host
                host.view.frame = rect
                host.view.layoutSubtreeIfNeeded()
                host.view.displayIfNeeded()
                #expect(!panel.isVisible)
                #expect(host.view.bounds.width == 328)
                #expect(host.view.bounds.height == 42, "Status changes must not move the ANC section")
                // sizingOptions=[] deliberately disables AppKit intrinsic sizing.
                // Ask SwiftUI for its actual root layout under a loose height proposal.
                let measured = host.sizeThatFits(in: NSSize(width: 328, height: 1000))
                #expect(measured.width == 328)
                #expect(measured.height == 42, "Every state must retain the row's real 42-point root height")
                let image = try #require(host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds))
                host.view.cacheDisplay(in: host.view.bounds, to: image)
                #expect(image.pixelsWide > 0 && image.pixelsHigh > 0)
                #expect(image.pixelsHigh * 328 == image.pixelsWide * 42, "Native backing pixels must preserve the 328 x 42 point viewport")
                if let output = ProcessInfo.processInfo.environment["SCENE_PREVIEW_DIR"] {
                    let png = try #require(image.representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: output).appendingPathComponent("scene-\(name)-\(scheme).png"))
                }
            }
        }
    }
}
