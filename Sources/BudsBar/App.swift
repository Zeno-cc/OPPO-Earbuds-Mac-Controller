import AppKit
import BudsCore
import SwiftUI
import CoreBluetooth
import Observation

/// Draws the compact two-line battery text independently of `NSStatusBarButtonCell`.
///
/// A status button's cell is designed for one-line menu bar titles. Giving that cell a
/// newline makes its offscreen and real-menu-bar layouts disagree, which can push the
/// second line outside the button. This view owns the full button height and centres two
/// explicit line boxes, so AppKit has no multiline button title to reinterpret.
final class MenuBarBatteryLabel: NSView {
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    static let lineHeight = ceil(font.ascender - font.descender + font.leading)

    var text = "" {
        didSet {
            guard text != oldValue else { return }
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Keep the entire status item clickable, including directly over the readout.
        nil
    }

    var preferredWidth: CGFloat {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(2)
            .map { ceil((String($0) as NSString).size(withAttributes: textAttributes).width) }
            .max() ?? 0
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(2)
        guard !lines.isEmpty else { return }

        let totalHeight = Self.lineHeight * CGFloat(lines.count)
        // Font ascender/descender metrics centre the line boxes, but this all-uppercase and
        // numeric content has more visible ink on one side of the baseline. A one-point
        // optical correction centres the pixels users actually see, not the invisible space.
        let top = floor((bounds.height - totalHeight) / 2) - 1
        for (index, line) in lines.enumerated() {
            let rect = NSRect(
                x: 0,
                y: top + CGFloat(index) * Self.lineHeight,
                width: bounds.width,
                height: Self.lineHeight)
            NSAttributedString(string: String(line), attributes: textAttributes).draw(
                with: rect,
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        [
            .font: Self.font,
            .foregroundColor: NSColor.labelColor,
        ]
    }
}

@main
struct BudsBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The app deliberately has no windows. The menu bar item is an NSStatusItem owned by
        // the delegate rather than a MenuBarExtra: `MenuBarExtra(isInserted:)` kept the item
        // on screen with the binding false, and this app's whole point is that it disappears
        // along with the buds. `NSStatusItem.isVisible` does exactly what it says.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {

    private let buds = Buds()
    private(set) lazy var commandService: BudsCommandService = buds.commandService
    private let updates = UpdateCoordinator()
    private var statusItem: NSStatusItem!
    private let panelBattery = PanelBatteryPresentation()
    private let popover = NSPopover()
    /// nil until the first sync, so the icon is always drawn once at launch.
    private var lastIconConnected: Bool?
    private var outsideClickMonitor: Any?
    /// Pending hide, so removal can be debounced. See `syncStatusItem`.
    private var hideWorkItem: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?
    private var stabilizingAfterWakeUntil = Date.distantPast
    private var appliedDockIconEnabled: Bool?
    private lazy var sceneCoordinator = SceneCoordinator(service: commandService,
        profile: { [buds] in buds.supportsCustomEqualizer ? .encoAir5Pro : nil })
    private lazy var sceneEditorPanelController = SceneEditorPanelController(buds: buds, coordinator: sceneCoordinator)
    private let audioRoutes = AudioRouteCoordinator()
    private lazy var audioRoutePanel = AudioRoutePanelController(coordinator: audioRoutes)
    private lazy var diagnostics = DiagnosticStore(provider: { [weak self] in
        self?.diagnosticStateInput() ?? DiagnosticStateInput()
    })
    private lazy var diagnosticPanel = DiagnosticPanelController(store: diagnostics,
        retryControl: { [weak self] in self?.buds.retryControlConnection() },
        canRetryControl: { [buds] in buds.canRetryControlConnection },
        refreshInformation: { [weak self] in _ = self?.buds.refreshDeviceInformation() },
        retryRequest: { [weak self] id in self?.retryDiagnosticRequest(id) },
        canRetryRequest: { [weak self] id in self?.canRetryDiagnosticRequest(id) ?? false })
    private lazy var intentExecutor = EarbudsIntentExecutor(service: commandService, scenes: sceneCoordinator,
        permission: Self.intentPermission,
        userDisconnected: { [buds] in buds.isSwitchedOff },
        status: { [weak self] in self?.intentStatus() ?? EarbudsStatusSnapshot() },
        refreshStatus: { [weak self] in await self?.refreshIntentStatus() ?? .unavailable })
    private var diagnosticObservationToken: UUID?
    private var diagnosticRequestToken: UUID?
    private var diagnosticSceneToken: UUID?
    private var diagnosticDeviceAddress: String?
    private var diagnosticDeviceID: UUID?
    private var observationDates = IntentObservationDates(date: Date(), uptime: ProcessInfo.processInfo.systemUptime)
    private lazy var quickControlMenu = QuickControlMenu(buds: buds, scenes: sceneCoordinator,
        applyScene: { [weak self] scene in self?.applyScene(scene, source: "quickMenu") },
        manageScenes: { [weak self] in self?.showSceneEditor() })
    private var sceneFeedbackRun: SceneRunHandle?
    private var sceneFeedbackToken: UUID?
    private var sceneFeedbackState: SceneExecutionState?
    private lazy var globalHotKeyController = GlobalHotKeyController()
    private lazy var quickActionHUD = QuickActionHUDController()
    private let menuBarIconView = NSImageView()
    private let menuBarBatteryLabel = MenuBarBatteryLabel()
    private var localMouseMonitor: Any?
    private lazy var whatsNewPanelController = WhatsNewPanelController()
    private lazy var customEqualizerPanelController = CustomEqualizerPanelController(buds: buds)
    private lazy var hudCoordinator = ConnectionHUDCoordinator(
        snapshot: { [buds] event in
            return HUDSnapshot(buds: buds, event: event)
        },
        isEnabled: { [buds] event in
            switch event {
            case .connected: return buds.connectHUDEnabled
            case .reconnected: return buds.reconnectHUDEnabled
            case .unexpectedDisconnected: return buds.unexpectedDisconnectHUDEnabled
            }
        },
        // Both HUDs anchor to the same corner, so the connection card queues instead of
        // drawing over a quick action that is already on screen.
        isSlotBusy: { [weak self] in self?.quickHUDSlotBusy ?? false })
    /// Mirrors `QuickActionHUDController.onVisibilityChange` for `isSlotBusy`.
    private var quickHUDSlotBusy = false

    /// How long unavailability must persist before the item is removed. The link genuinely
    /// bounces during a quick off→on — the old session's teardown notifications land after
    /// the new link is up and knock it down for a second or two before it recovers — and the
    /// item must ride that out rather than flicker away. A case being shut does not recover,
    /// so the item still disappears, just this much later.
    private static let hideDelay: TimeInterval = 6

    func applicationWillFinishLaunching(_ notification: Notification) {
        syncDockIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        EarbudsIntentRuntime.shared.clear()
        if let token = diagnosticObservationToken { commandService.removeObserver(token) }
        if let token = diagnosticRequestToken { commandService.removeRequestObserver(token) }
        if let token = diagnosticSceneToken { sceneCoordinator.removeRunObserver(token) }
        let audioRoutes = audioRoutes
        Task { await audioRoutes.shutdown() }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let token = sceneFeedbackToken { sceneFeedbackRun?.removeObserver(token) }
        sceneFeedbackRun = nil
        sceneFeedbackToken = nil
        sceneFeedbackState = nil
        sceneCoordinator.shutdown()
        buds.shutdown()
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = commandService
        EarbudsIntentRuntime.shared.configure(executor: intentExecutor)
        observeSceneLibrary()
        diagnosticObservationToken = commandService.observe { [weak self] _ in self?.diagnostics.refreshFromProvider() }
        diagnosticRequestToken = commandService.observeRequests { [weak self] source, acceptedAt, receipt in
            self?.diagnostics.recordCommand(receipt: receipt, source: source, acceptedAt: acceptedAt)
        }
        diagnosticSceneToken = sceneCoordinator.observeRuns { [weak self] state in self?.diagnostics.record(state) }
        Task { await audioRoutes.startIfEnabled() }
        buds.onMacAudioRequested = { [weak self] in
            guard let self else { return }
            self.popover.performClose(nil)
            self.audioRoutePanel.show()
        }
        buds.onDiagnosticsRequested = { [weak self] in
            guard let self else { return }
            self.popover.performClose(nil)
            self.diagnostics.refreshFromProvider()
            self.diagnosticPanel.show()
        }
        Task {
            do { try await sceneCoordinator.reload() }
            catch { NSLog("Scene library is unavailable: %@", error.localizedDescription) }
        }
        #if DEBUG
        BudsProtocol.selfCheck()
        #endif

        // Not `.transient`: that closes the popover whenever the app resigns active, and
        // connecting or disconnecting the buds shuffles activation enough to trip it — the
        // panel vanished the instant the power toggle was used. Dismissal is handled here
        // instead, by watching for a click outside.
        popover.behavior = .applicationDefined
        popover.delegate = self
        let hostingController = NSHostingController(rootView: PanelView(buds: buds, scenes: sceneCoordinator,
            panelBattery: panelBattery,
            manageScenes: { [weak self] in self?.showSceneEditor() },
            applyScene: { [weak self] scene in self?.applyScene(scene, source: "panel") }).environment(updates))
        hostingController.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = hostingController

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.title = ""
            button.image = nil
            menuBarIconView.imageScaling = .scaleProportionallyDown
            menuBarIconView.contentTintColor = .labelColor
            menuBarIconView.autoresizingMask = []
            menuBarIconView.setAccessibilityElement(false)
            menuBarBatteryLabel.autoresizingMask = []
            button.addSubview(menuBarIconView)
            button.addSubview(menuBarBatteryLabel)
        }
        globalHotKeyController.onPress = { [weak self] in self?.buds.quickToggle() }
        buds.onQuickHotKeyChange = { [weak self] definition in
            self?.globalHotKeyController.replace(with: definition) ?? false
        }
        if let definition = buds.quickNoiseHotKey {
            _ = globalHotKeyController.replace(with: definition)
        }
        buds.onQuickActionFeedback = { [weak self] feedback in
            guard let self else { return }
            self.quickActionHUD.show(ScenePresentation.shortcutFeedback(feedback, activeScene: self.sceneFeedbackRun?.state))
        }
        buds.onQuickActionFeedbackDismissed = { [weak self] in
            guard let self, self.sceneFeedbackRun?.state.phase.isTerminal != false else { return }
            self.quickActionHUD.dismissImmediately()
        }
        // The quick HUD and the connection HUD share one screen slot. A user-triggered
        // action wins it; a connection event that arrives meanwhile is queued, not lost.
        quickActionHUD.onVisibilityChange = { [weak self] visible in
            guard let self else { return }
            self.quickHUDSlotBusy = visible
            if visible {
                self.hudCoordinator.yieldSlot()
            } else {
                self.hudCoordinator.retryDeferredPresentation()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self, let button = self.statusItem?.button,
                  event.window === button.window,
                  button.convert(event.locationInWindow, from: nil).x >= 0,
                  button.convert(event.locationInWindow, from: nil).x <= button.bounds.width
            else { return event }
            self.showQuickMenu()
            return nil
        }

        hudCoordinator.observe(connectionObservation)
        buds.onStateChange = { [weak self] in
            guard let self else { return }
            self.syncDockIcon()
            self.syncStatusItem()
            self.diagnostics.refreshFromProvider()
            if Date() < self.stabilizingAfterWakeUntil {
                self.hudCoordinator.stabilize(with: self.connectionObservation)
            } else {
                self.hudCoordinator.observe(self.connectionObservation)
            }
        }
        buds.onWhatsNewRequested = { [weak self] in
            guard let self else { return }
            self.popover.performClose(nil)
            self.whatsNewPanelController.show()
        }
        buds.onCustomEqualizerRequested = { [weak self] in
            guard let self else { return }
            self.popover.performClose(nil)
            self.customEqualizerPanelController.show()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reanchorObservationDatesAfterWake()
                self.stabilizingAfterWakeUntil = Date().addingTimeInterval(1)
                // `systemUptime` stops while the Mac sleeps, so a press from before the sleep
                // would otherwise still look fresh. Nothing armed before a wake should fire.
                self.buds.cancelQuickIntent()
                self.hudCoordinator.stabilize(with: self.connectionObservation)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self else { return }
                    self.buds.refreshConnectionState()
                    self.hudCoordinator.stabilize(with: self.connectionObservation)
                }
            }
        }
        syncDockIcon()
        syncStatusItem()
        updates.beforePresentingUI = { [weak self] in self?.popover.performClose(nil) }
        updates.start()
    }

    private func showSceneEditor() {
        popover.performClose(nil)
        sceneEditorPanelController.show()
    }

    private static func intentPermission() -> IntentBluetoothPermission {
        switch CBManager.authorization {
        case .allowedAlways: return .allowed
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    private func observeSceneLibrary() {
        withObservationTracking { _ = sceneCoordinator.scenes } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                EarbudsIntentRuntime.shared.sceneLibraryDidChange()
                self.observeSceneLibrary()
            }
        }
    }

    private func observationDate(_ time: TimeInterval) -> Date? {
        observationDates.date(for: time)
    }

    private func reanchorObservationDatesAfterWake() {
        let observation = commandService.observation
        var times = observation?.features.values.map(\.observedAt) ?? []
        times += observation?.state.batteryObservations.values.map(\.observedAt) ?? []
        times += buds.systemBatteryObservations.values.map(\.observedAt)
        if let time = buds.deviceInformationObservedAt { times.append(time) }
        observationDates.wake(date: Date(), uptime: ProcessInfo.processInfo.systemUptime, retaining: times)
    }

    private func intentStatus() -> EarbudsStatusSnapshot {
        var fallback = EarbudsStatusBattery()
        for (slot, sample) in buds.systemBatteryObservations {
            let field = EarbudsStatusField<Int>(value: sample.reading?.level, source: .systemBattery,
                                               asOf: observationDate(sample.observedAt))
            switch slot {
            case .left: fallback.left = field
            case .right: fallback.right = field
            case .enclosure: fallback.enclosure = field
            case .combined: fallback.combined = field
            }
        }
        var firmware = EarbudsStatusField<String>.unknown
        if case .ready(let information) = buds.deviceInformationFeature,
           information.firmwareVersion.source == .remoteQuery {
            firmware = .init(value: information.firmwareVersion.value, source: .remoteQuery,
                asOf: buds.deviceInformationObservedAt.flatMap(observationDate))
        }
        return EarbudsStatusSnapshot.project(observation: commandService.observation,
            dateForObservation: observationDate, systemBattery: fallback, firmware: firmware)
    }

    private func refreshIntentStatus() async -> EarbudsStatusRefreshOutcome {
        var expected: Set<IntentReadFeature> = []
        if buds.currentProtocolProfile.initialSyncPlan.contains(.battery) { expected.insert(.battery) }
        if buds.supportsEqualizer { expected.insert(.equalizer) }
        if buds.supportsGameMode { expected.insert(.gameMode) }
        if buds.supportsDeviceInformation { expected.insert(.information) }
        let readback = IntentStatusReadback(service: commandService, expected: expected,
            informationObservedAt: { [buds] in buds.deviceInformationObservedAt })
        return await readback.refresh { [buds] in
            buds.refreshBattery(force: true)
            buds.refreshSoundFeatures(force: true)
            if buds.supportsDeviceInformation { _ = buds.refreshDeviceInformation() }
        }
    }

    private func diagnosticStateInput() -> DiagnosticStateInput {
        if diagnosticDeviceAddress != buds.selectedDeviceAddress {
            diagnosticDeviceAddress = buds.selectedDeviceAddress
            diagnosticDeviceID = buds.selectedDeviceAddress == nil ? nil : UUID()
        }
        var readings: [DiagnosticBatteryInput] = []
        for slot in DiagnosticBatterySlot.allCases {
            let kind = BatteryPresentation.Kind(rawValue: slot.rawValue)!
            let vendorSlot: BudsProtocol.BatterySlot? = {
                switch slot { case .left: return .left; case .right: return .right
                case .enclosure: return .enclosure; case .combined: return nil }
            }()
            let vendor = vendorSlot.flatMap { buds.batteryObservations[$0] }
            let system = buds.systemBatteryObservations[kind]
            if let vendor, vendor.reading?.level != nil {
                readings.append(DiagnosticBatteryInput(slot: slot, reading: vendor.reading,
                    source: .report, observedAt: vendor.observedAt))
            } else if let system {
                readings.append(DiagnosticBatteryInput(slot: slot, reading: system.reading,
                    source: .systemBattery, observedAt: system.observedAt))
            } else if let vendor {
                readings.append(DiagnosticBatteryInput(slot: slot, reading: vendor.reading,
                    source: .report, observedAt: vendor.observedAt))
            }
        }
        return DiagnosticStateInput(deviceID: diagnosticDeviceID, profile: buds.currentProtocolProfile,
            systemBluetooth: buds.systemBluetoothConnected.map { $0 ? .ready : .disconnected } ?? .unknown,
            observation: commandService.observation, battery: readings,
            information: buds.deviceInformationFeature, informationRefresh: buds.deviceInformationRefresh,
            informationObservedAt: buds.deviceInformationObservedAt)
    }

    private func canRetryDiagnosticRequest(_ id: UUID) -> Bool {
        if let state = sceneCoordinator.status, state.requestID == id {
            return state.phase.isTerminal && state.phase != .completed && !sceneCoordinator.isRunning
        }
        return diagnosticRetryCommand(id) != nil && !commandService.isWriteBusy
    }

    private func diagnosticRetryCommand(_ id: UUID) -> BudsCommand? {
        guard let observation = commandService.observation, observation.connectionState == .ready,
              let operation = observation.state.operations.values.first(where: { $0.requestID == id }),
              [.differentState, .timedOut, .sendFailed].contains(operation.phase) else { return nil }
        return BudsCommand.diagnosticRetry(for: operation.target)
    }

    private func retryDiagnosticRequest(_ id: UUID) {
        if let state = sceneCoordinator.status, state.requestID == id,
           let scene = sceneCoordinator.scenes.first(where: { $0.id == state.sceneID }) {
            _ = sceneCoordinator.apply(scene, source: "diagnostics")
        } else if let command = diagnosticRetryCommand(id) {
            _ = commandService.submit(command, source: "diagnostics")
        }
    }

    private func applyScene(_ scene: SceneDefinition, source: String) {
        let run = sceneCoordinator.apply(scene, source: source)
        guard source != "panel" else { return }
        if run.state.failure == .busy {
            quickActionHUD.show(ScenePresentation.shortcutFeedback(.sceneFailed(ScenePresentation.failure(.busy)),
                activeScene: sceneFeedbackRun?.state))
            return
        }
        if sceneFeedbackRun === run { return }
        if let token = sceneFeedbackToken { sceneFeedbackRun?.removeObserver(token) }
        sceneFeedbackRun = run
        sceneFeedbackState = nil
        let token = run.observe { [weak self, weak run] state in
            guard let self, let run, self.sceneFeedbackRun === run else { return }
            guard ScenePresentation.shouldAnnounce(previous: self.sceneFeedbackState, current: state) else { return }
            self.sceneFeedbackState = state
            // Keep the actual stage readable even when a long scene name truncates.
            let message = "\(ScenePresentation.status(state)) · \(scene.name)"
            if !state.phase.isTerminal { self.quickActionHUD.show(.scenePending(message)) }
            else if state.phase == .completed { self.quickActionHUD.show(.sceneCompleted(message)) }
            else { self.quickActionHUD.show(.sceneFailed(message)) }
            if let button = self.statusItem?.button {
                NSAccessibility.post(element: button, notification: .announcementRequested,
                    userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
            if state.phase.isTerminal {
                self.sceneFeedbackRun = nil; self.sceneFeedbackToken = nil; self.sceneFeedbackState = nil
            }
        }
        if !run.state.phase.isTerminal { sceneFeedbackToken = token }
        else { run.removeObserver(token) }
    }

    private func syncDockIcon() {
        let enabled = buds.dockIconEnabled
        guard appliedDockIconEnabled != enabled else { return }
        appliedDockIconEnabled = enabled
        NSApplication.shared.setActivationPolicy(enabled ? .regular : .accessory)
    }

    /// Adds or removes the item, and keeps its glyph in step. Driven by `Buds`' own poll, so
    /// it runs every couple of seconds — hence the early-outs when nothing actually moved.
    ///
    /// The two checks are deliberately separate. Assigning `isVisible` rebuilds the status
    /// item's window, which dismisses a popover anchored to its button — so switching the
    /// buds off, which changes the icon but not whether the item belongs on screen, must not
    /// go anywhere near it. Writing the same value counts: the setter does the work anyway.
    private func syncStatusItem() {
        // `onStateChange` can in principle fire from Buds' own init work before
        // `applicationDidFinishLaunching` has created the item.
        guard let statusItem else { return }

        let shouldShow = AppVisibilityPolicy.shouldShowMenuBarItem(
            isDeviceAvailable: buds.isAvailable,
            dockIconEnabled: buds.dockIconEnabled)

        if shouldShow {
            // Showing is immediate; any pending hide was a bounce and is void.
            hideWorkItem?.cancel()
            hideWorkItem = nil
            if !statusItem.isVisible {
                statusItem.isVisible = true
                // Re-insertion can rebuild the item's window, so the glyph cannot be
                // trusted to have survived — forget it and let the check below redraw.
                lastIconConnected = nil
            }
        } else if statusItem.isVisible, hideWorkItem == nil {
            // Hiding is debounced: only an outage that outlives the delay is real.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.hideWorkItem != nil else { return }
                self.hideWorkItem = nil
                guard !self.buds.isAvailable else { return }
                self.statusItem.isVisible = false
                if self.popover.isShown { self.popover.performClose(nil) }
                self.lastIconConnected = nil
            }
            hideWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hideDelay, execute: work)
        }

        if statusItem.isVisible, lastIconConnected != buds.isConnected {
            lastIconConnected = buds.isConnected
            menuBarIconView.image = menuBarIcon
        }
        guard statusItem.isVisible, let button = statusItem.button else { return }
        let battery = buds.menuBarBatteryEnabled ? buds.menuBarBatteryPresentation : nil
        layoutStatusItem(button: button, batteryText: battery?.text)
        button.alphaValue = statusItemOpacity
        button.toolTip = statusItemTooltip
    }

    private func layoutStatusItem(button: NSStatusBarButton, batteryText: String?) {
        let text = batteryText ?? ""
        menuBarBatteryLabel.text = text
        menuBarBatteryLabel.isHidden = text.isEmpty

        let iconSize: CGFloat = 18
        let outerPadding: CGFloat = 4
        let textGap: CGFloat = 3
        let textWidth = menuBarBatteryLabel.preferredWidth
        statusItem.length = text.isEmpty
            ? NSStatusItem.squareLength
            : outerPadding + iconSize + textGap + textWidth + outerPadding

        // Setting the item length updates the button bounds synchronously. Both child views
        // occupy that real height; the label performs its own two-line vertical centring.
        let height = button.bounds.height
        let iconX = text.isEmpty ? floor((button.bounds.width - iconSize) / 2) : outerPadding
        menuBarIconView.frame = NSRect(
            x: iconX,
            y: floor((height - iconSize) / 2),
            width: iconSize,
            height: iconSize)
        menuBarBatteryLabel.frame = NSRect(
            x: outerPadding + iconSize + textGap,
            y: 0,
            width: textWidth,
            height: height)
    }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            buds.quickToggle()
            return
        }
        // macOS treats Control-click as a secondary click; so does the rest of the app.
        if NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showQuickMenu()
            return
        }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        // The panel is rebuilt from live state each time it opens rather than showing
        // whatever it last rendered.
        buds.refreshConnectionState()
        guard !buds.panelWillOpen() else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()

        // Stands in for `.transient`'s click-away dismissal. A global monitor sees only
        // events destined for other apps, so clicks inside the panel — the toggle, the mode
        // buttons — never reach it. Mouse events need no Accessibility grant; key events do.
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            self?.popover.performClose(nil)
        }
    }

    private func showQuickMenu() {
        guard let button = statusItem?.button else { return }
        popover.performClose(nil)
        quickControlMenu.makeMenu().popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: button.bounds.height),
            in: button)
    }

    // The hosting controller survives closes. Start only after AppKit reveals the panel.
    func popoverDidShow(_ notification: Notification) {
        panelBattery.didShow()
    }

    func popoverDidClose(_ notification: Notification) {
        panelBattery.didClose()
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    /// The menu bar glyph.
    ///
    /// Disconnected is drawn in red, which means giving up template rendering for that
    /// state: the menu bar recolours a template image to match itself, so a red one would
    /// come out plain monochrome. Connected stays a template so it still follows the menu
    /// bar's own light/dark appearance.
    ///
    /// `airpods.pro.chargingcase.fill` — the name used here before — is not a real symbol,
    /// which is why the disconnected icon was blank. The `.wireless` variant is the one
    /// that exists.
    private var menuBarIcon: NSImage {
        let name = buds.isConnected ? "airpods.pro" : "airpods.pro.chargingcase.wireless.fill"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: name) ?? NSImage()

        guard !buds.isConnected else {
            image.isTemplate = true
            return image
        }
        let red = image.withSymbolConfiguration(
            NSImage.SymbolConfiguration(paletteColors: [.systemRed])) ?? image
        red.isTemplate = false
        return red
    }

    private var connectionObservation: ConnectionExperienceObservation {
        ConnectionExperienceObservation(
            isConnected: buds.isConnected,
            suppressUnexpectedDisconnect: buds.suppressesUnexpectedDisconnectPresentation,
            deviceIdentity: buds.selectedDeviceAddress)
    }

    private var statusItemOpacity: CGFloat {
        if buds.isBusy { return 0.72 }
        return buds.isConnected ? 1 : 0.52
    }

    private var statusItemTooltip: String {
        let state: String
        if buds.isBusy {
            state = buds.isSwitchedOff ? L10n.t("正在断开") : L10n.t("正在连接")
        } else {
            state = buds.isConnected ? L10n.t("已连接") : L10n.t("未连接")
        }
        var parts = [buds.name, state]
        if let battery = buds.menuBarBatteryPresentation.tooltip {
            // The same projection that draws the title, so the two can never disagree. The
            // panel's vendor-then-system fallback is deliberately not used here: naming a bud
            // from a merged system reading is exactly what the menu bar must not do.
            parts.append(battery)
        }
        return parts.joined(separator: " · ")
    }
}
