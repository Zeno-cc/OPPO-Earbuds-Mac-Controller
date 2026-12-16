import Foundation
import BudsCore
import Testing
@testable import BudsBar

@MainActor @Suite struct SceneResponseStyleTests {
    @Test func templatesAndPriority() {
        let templates: [(SceneEditorTemplate, SceneResponseStyle)] = [
            (.focus, .focus), (.game, .game), (.music, .music), (.conversation, .commute)
        ]
        for (template, expected) in templates {
            #expect(SceneResponseStyle(template.make(order: 2)) == expected)
        }
        #expect(SceneResponseStyle(nil) == .generic)
        var scene = SceneDefinition(name: "睡眠", gameMode: .enabled(false))
        #expect(SceneResponseStyle(scene) == .generic)
        scene.noise = .mode(.transparency)
        #expect(SceneResponseStyle(scene) == .commute)
        scene.noise = .ancLevel(.smart)
        #expect(SceneResponseStyle(scene) == .commute)
        scene.noise = .ancLevel(.max)
        scene.eq = .preset(.bass)
        #expect(SceneResponseStyle(scene) == .music)
        scene.eq = .customSnapshot(.init(name: "曲线", gainsDb: Array(repeating: 0, count: CustomEqualizer.bandFrequencies.count)))
        #expect(SceneResponseStyle(scene) == .music)
        scene.gameMode = .enabled(true)
        #expect(SceneResponseStyle(scene) == .game)
        scene.icon = "bed.double.fill"
        #expect(SceneResponseStyle(scene) == .sleep)
        scene.icon = "moon.fill"
        #expect(SceneResponseStyle(scene) == .game)
    }

    @Test func peakOffsets() {
        let frame = SceneGather(age: 0.070)
        let base = frame.point(style: .generic, index: 0, origin: 10, center: 50)
        let sleep = frame.point(style: .sleep, index: 0, origin: 10, center: 50)
        #expect(sleep.y == 5 && sleep.opacity == 0.55)
        #expect(frame.point(style: .game, index: 0, origin: 10, center: 50).x == base.x + 3)
        #expect(frame.trailLength == 4)
        #expect(frame.point(style: .music, index: 0, origin: 10, center: 50).y == 1)
        #expect(frame.point(style: .music, index: 1, origin: 90, center: 50).y == 5)
        #expect(frame.arcSpread == 3)
        let focus = frame.point(style: .focus, index: 0, origin: 10, center: 50)
        #expect(abs(focus.x - (base.x + 50) / 2) < 1e-8)
    }

    @Test func sharedKeyframes() {
        #expect(SceneGather(age: 0).peak == 0)
        #expect(SceneGather(age: 0.070).peak == 1)
        #expect(SceneGather(age: 0.140).peak == 0)
        #expect(SceneGather(age: 0.140).progress == 1)
        #expect(SceneGather(age: 0.140).check == 0)
        #expect(abs(SceneGather(age: 0.220).check - 1) < 1e-8)
    }

    @Test func sleepPersistsThroughEditorAndCopy() async throws {
        let suite = "SceneResponseStyleTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LocalEqualizerStore(suiteName: suite, directory: directory)
        let service = BudsCommandService()
        let coordinator = SceneCoordinator(service: service, store: SceneStore(libraryStore: library),
                                           profile: { .encoAir5Pro })
        defer {
            coordinator.shutdown()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let editor = SceneEditorModel(coordinator: coordinator, library: library, deviceWriteBusy: { false })
        await editor.load()
        editor.request(.new(.focus))
        editor.draft?.icon = "bed.double.fill"
        let saved = await editor.save()
        #expect(saved)
        let id = try #require(editor.draft?.id)
        let reopened = SceneEditorModel(coordinator: coordinator, library: library, deviceWriteBusy: { false })
        await reopened.load()
        reopened.request(.scene(id))
        #expect(SceneResponseStyle(reopened.draft) == .sleep)
        reopened.request(.copy(id))
        #expect(reopened.draft?.id != id)
        #expect(SceneResponseStyle(reopened.draft) == .sleep)
        reopened.draft?.icon = "moon.fill"
        #expect(SceneResponseStyle(reopened.draft) == .focus)
        reopened.request(.scene(id))
        await reopened.resolveUnsaved(.discard)
        #expect(SceneResponseStyle(reopened.draft) == .sleep)
        #expect(service.activeRequestCount == 0)
    }
}
