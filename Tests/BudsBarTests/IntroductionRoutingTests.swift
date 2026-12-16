import Foundation
import Testing
import BudsCore
@testable import BudsBar

@MainActor @Suite struct IntroductionRoutingTests {
    private final class Transport: ControlTransport {
        var eventHandler: ((ControlTransportEvent) -> Void)?
        var isOpen = false
        func open() {}
        func close() {}
        func send(_ bytes: [UInt8]) -> Bool { false }
    }

    @Test(arguments: ["", "1.6", "1.6.0", "1.7", "1.7.0", "1.8", "1.8.0"])
    func firstEntryOwnsIntroductionNextEntryCanOpenControls(previousVersion: String) throws {
        let suite = "IntroductionRouting.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        if !previousVersion.isEmpty { settings.markWhatsNewSeen(version: previousVersion) }
        let session = EarbudsSession(profile: .encoAir5Pro, transport: Transport())
        let buds = Buds(session: session, now: { 0 }, scheduleTimeout: { _,_ in }, settings: settings)
        #expect(!buds.panelWillOpen())
        var introductions = 0
        var feedbackDismissals = 0
        buds.onWhatsNewRequested = { introductions += 1 }
        buds.onQuickActionFeedbackDismissed = { feedbackDismissals += 1 }
        #expect(buds.panelWillOpen())
        #expect(introductions == 1)
        #expect(WhatsNewView.version == "1.8.0")
        #expect(settings.hasSeenWhatsNew(version: "1.8.0-motion"))
        #expect(!buds.panelWillOpen())
        #expect(introductions == 1)
        #expect(feedbackDismissals == 2)
        let restored = AppSettings(defaults: defaults)
        #expect(!WhatsNewPresentationPolicy.requestIfNeeded(version: WhatsNewView.version, settings: restored))
        buds.showWhatsNew()
        #expect(introductions == 2, "Manual introduction remains available after first entry")
    }
}
