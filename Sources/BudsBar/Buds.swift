import BudsCore
import AppKit
import Foundation
import IOBluetooth
import Observation

/// Live state of the earbuds plus the Bluetooth plumbing that produces it.
///
/// Two independent links are involved:
///   - the baseband connection (`openConnection`/`closeConnection`), which is what the
///     power toggle in the UI drives, and
///   - the vendor RFCOMM control channel (`oppointeraction`), which carries noise-control
///     and per-bud battery. The latter only exists while the former is up.
@MainActor
@Observable
final class Buds: NSObject {

    /// Raw protocol logging, off unless asked for — the buds push status every few seconds.
    static let isTracing = ProcessInfo.processInfo.environment["BUDSBAR_TRACE"] != nil

    // MARK: - Published state

    nonisolated static let fallbackName = L10n.t("耳机")
    private static let lowBatteryNotificationError =
        L10n.t("低电量通知未开启，请在系统设置 > 通知中允许耳机控制发送通知。")

    var name: String = Buds.fallbackName
    /// Guards the one-shot background lookup in `syncName`; cleared on a new link.
    private var hasReadDisplayName = false
    var isConnected = false
    /// The system's baseband reading, independent of control traffic and UI connection grace.
    var systemBluetoothConnected: Bool?
    /// True once the vendor control channel is open — noise control needs it.
    var isControlChannelOpen = false
    var battery = Battery()
    var batteryFeature: FeatureState<BatteryState> = .unknown
    var batteryObservations: [BudsProtocol.BatterySlot: BatterySlotObservation] = [:]
    var connectionGeneration: UInt64 = 0
    var deviceInformationFeature: FeatureState<DeviceInformation> = .unknown
    var deviceInformationRefresh: DeviceInformationRefreshState = .idle
    var deviceInformationObservedAt: TimeInterval?
    var equalizerFeature: FeatureState<EQPreset> = .unknown
    var customEqualizerFeature: FeatureState<[CustomEqualizer]> = .unknown
    var gameModeFeature: FeatureState<Bool> = .unknown
    var pendingEqualizer: EQPreset?
    var pendingGameMode: Bool?
    var pendingMode: NoiseMode?
    var operations: [ControlFeature: FeatureOperation] = [:]
    var unknownEqualizerMode: UInt8?
    var soundRefresh: [ControlFeature: FeatureRefreshState] = [:]
    var x4Features = X4FeatureState()
    var pendingANCLevel: ANCLevel?
    /// Battery values exposed by macOS's Bluetooth runtime. This is a fallback while the
    /// vendor channel has not reported a per-bud value; macOS may expose only one aggregate
    /// headset percentage on the audio link.
    var systemBattery = Battery()
    /// Acquisition times for actual macOS readings, independent of vendor reports.
    var systemBatteryObservations: [BatteryPresentation.Kind: BatterySlotObservation] = [:]
    var placement = Placement()
    var mode: NoiseMode?
    /// How hard noise cancellation is working. nil before the first report or when the
    /// earbuds send a value this profile does not know.
    var ancLevel: ANCLevel?
    /// Set while a connect/disconnect is in flight so the toggle can't be double-fired.
    var isBusy = false
    var lastError: String?
    private let settings: AppSettings
    private let batteryNotificationCoordinator = BatteryNotificationCoordinator()
    var launchesAtLogin: Bool { settings.launchesAtLogin }
    var lowBatteryNotificationsEnabled: Bool {
        settings.lowBatteryNotificationsEnabled
    }
    var connectHUDEnabled: Bool { settings.connectHUDEnabled }
    var reconnectHUDEnabled: Bool { settings.reconnectHUDEnabled }
    var unexpectedDisconnectHUDEnabled: Bool { settings.unexpectedDisconnectHUDEnabled }
    var menuBarBatteryEnabled: Bool { settings.menuBarBatteryEnabled }
    var dockIconEnabled: Bool { settings.dockIconEnabled }
    var quickNoiseHotKey: HotKeyDefinition? { settings.quickNoiseHotKey }
    /// Populated when the last shortcut change was refused, for the settings row to show.
    private(set) var quickHotKeyRejection: String?
    /// Registration lives in the AppKit layer, persistence stays here. A definition is only
    /// written after the system accepted the combination, so a refused key leaves the
    /// previous shortcut both registered and persisted.
    var onQuickHotKeyChange: ((HotKeyDefinition?) -> Bool)?
    /// Narration for controls triggered without opening the panel.
    var onQuickActionFeedback: ((QuickActionFeedback) -> Void)?
    var onQuickActionFeedbackDismissed: (() -> Void)?
    var suppressesUnexpectedDisconnectPresentation: Bool {
        isSwitchedOff || isSwitchingDevice
    }
    var batteryPresentation: BatteryPresentation {
        BatteryPresentation(vendor: battery, system: systemBattery, placement: placement)
    }
    var menuBarBatteryPresentation: MenuBarBatteryPresentation {
        MenuBarBatteryPresentation(
            observations: batteryObservations,
            generation: connectionGeneration,
            now: ProcessInfo.processInfo.systemUptime)
    }

    struct DeviceOption: Identifiable, Equatable {
        let id: String
        let name: String
        let isAdapted: Bool
    }

    private(set) var availableDevices: [DeviceOption] = []
    var selectedDeviceAddress: String? { device?.addressString.map(Self.normalizedAddress) }
    var isDeviceSelectionLocked: Bool {
        ProcessInfo.processInfo.environment["BUDSBAR_ADDRESS"] != nil
    }

    /// Set when the power toggle was used to switch the buds off.
    ///
    /// Sticky, and it outranks every other signal — including frames still arriving on the
    /// control channel. A worn earbud re-pages the Mac within a second of `closeConnection`
    /// and macOS brings the audio link straight back up, so anything that reads the link as
    /// evidence of intent ends up undoing the switch-off the user just asked for. Off means
    /// off until the toggle is used again; only `connect()` clears this.
    private(set) var isSwitchedOff = false

    /// Set when a connect the *user* asked for failed, so the item stays on screen with the
    /// error on it. Deliberately not `isSwitchedOff`: that flag also stops the auto-connect
    /// poll, and the user asked for on — the buds are routinely slow to accept the first page
    /// after being dropped, so the retry is exactly what recovers it.
    private var didFailUserConnect = false

    /// Whether the menu bar item should exist at all.
    ///
    /// Classic Bluetooth has no way to ask whether a device is nearby short of paging it,
    /// and paging *is* connecting — `remoteNameRequest` answers from cache, so it cannot
    /// tell a closed case from an open one. So availability is inferred rather than probed:
    /// either the buds are connected, or they were switched off deliberately and the user
    /// needs the toggle to switch them back on. Buds sitting in a shut case are neither, and
    /// the item disappears.
    ///
    /// Busy counts too — but only when the attempt is the user's. Flipping the toggle back
    /// on clears `isSwitchedOff` before the link exists, and without the busy term the item
    /// would vanish the moment it was flipped. The background retry must NOT get the same
    /// courtesy: against a shut case openConnection() blocks for the full page timeout, so
    /// counting auto attempts kept resurfacing the red icon for ~10s of every 20.
    /// With nothing paired the item stays put regardless, so the panel can say why instead
    /// of the app being invisible and looking broken.
    var isAvailable: Bool {
        !isPaired || isConnected || isSwitchedOff || didFailUserConnect
            || (isBusy && !isAutoConnecting)
    }

    /// True while the in-flight connect attempt came from the poll rather than the user.
    private var isAutoConnecting = false
    private var isSwitchingDevice = false
    private var quickNoiseState = QuickNoiseState()
    /// Set while a quick control is in flight, so the HUD only narrates the entry points
    /// that promised an outcome and only until that command resolves.
    private var pendingQuickFeedback: QuickActionFeedbackStyle?
    private var quickFeedbackOperation: (id: UInt64, generation: UInt64)?
    /// Fires when an armed intent outlives its window without a mode report.
    private var quickIntentTimeoutWorkItem: DispatchWorkItem?
    @ObservationIgnored private var quickNow: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var scheduleQuickTimeout: (TimeInterval, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }

    /// False when no paired device speaks the control protocol — nothing to drive.
    var isPaired: Bool { device != nil }

    /// More than one compatible device exists, but none has been chosen or remembered yet.
    /// The status item remains available so the panel can present the picker.
    var requiresDeviceSelection: Bool {
        device == nil && availableDevices.count > 1 && !isDeviceSelectionLocked
    }

    var supportsNoiseControl: Bool {
        protocolProfile.capabilities.contains(.noiseControl)
    }

    var supportsDeviceInformation: Bool {
        protocolProfile.capabilities.contains(.deviceInformation)
    }

    var supportsEqualizer: Bool {
        protocolProfile.capabilities.contains(.equalizer)
    }

    var supportsGameMode: Bool {
        protocolProfile.capabilities.contains(.gameMode)
    }

    /// Called whenever `isAvailable` or `isConnected` may have moved, so the status item can
    /// insert, remove, or recolour itself. A plain callback rather than observation: the
    /// owner is AppKit, not a SwiftUI view.
    var onStateChange: (() -> Void)?
    /// Requests a non-modal AppKit presentation from the application owner. This must not be
    /// a SwiftUI sheet because the controller UI itself lives inside an `NSPopover`.
    var onWhatsNewRequested: (() -> Void)?
    var onCustomEqualizerRequested: (() -> Void)?
    var onMacAudioRequested: (() -> Void)?
    var onDiagnosticsRequested: (() -> Void)?
    var currentProtocolProfile: BudsProtocol.Profile { protocolProfile }

    typealias Battery = EarbudsBatteryState

    /// Where each bud is, as the buds report it. nil until they have said.
    ///
    /// This is what stops a bud charging in the case from being drawn as one in use. It also
    /// covers a gap in the battery report: a bud in the case drops out of it entirely rather
    /// than reporting as unknown, and an absent slot deliberately keeps its last value — so
    /// without placement the panel showed a frozen percentage for a bud that was put away.
    typealias Placement = EarbudsPlacementState

    // MARK: - Private

    private var device: IOBluetoothDevice?
    /// Selected from the advertised model name. The frame format is shared, but Air5 Pro's
    /// mode values and reported value width differ from T500 Pro's.
    private var protocolProfile: BudsProtocol.Profile = .unknown
    private var controlTransport: RFCOMMTransport?
    private var earbudsSession: EarbudsSession?
    var responseSessionID: UUID? { earbudsSession?.sessionID }
    @ObservationIgnored private var storedCommandService: BudsCommandService?
    private(set) var isDeviceWriteBusy = false

    /// Scene/UI coordinators share this instance; injected sessions need no discovery.
    var commandService: BudsCommandService {
        if storedCommandService == nil {
            storedCommandService = BudsCommandService(now: quickNow, schedule: scheduleQuickTimeout)
        }
        let service = storedCommandService!
        service.bind(session: earbudsSession,
                     targetDeviceID: selectedDeviceAddress ?? earbudsSession?.sessionID.uuidString)
        return service
    }

    private func submitCommand(_ command: BudsCommand) -> Bool {
        let handle = commandService.submit(command, source: pendingQuickFeedback == nil ? "panel" : "quick")
        if !handle.isAccepted { lastError = handle.receipt.message }
        return handle.isAccepted
    }
    private var disconnectObserver: IOBluetoothUserNotification?

    /// Until when the link is taken as up on the strength of a positive event, whatever the
    /// `isConnected()` query says. The query lags several seconds behind an openConnection
    /// that has already returned success — the trace showed it still false through three
    /// deviceDidConnect callbacks — and the refresh that trusted it hid the menu bar item in
    /// the gap. Real evidence of a drop (deviceDidDisconnect) cancels the assertion early.
    private var linkAssertedUntil = Date.distantPast

    /// Covers the observed lag with slack; a wrong assertion self-corrects at the next poll.
    private static let linkAssertionGrace: TimeInterval = 10

    /// When a frame last arrived from the buds.
    ///
    /// This is the one unambiguous signal the app has. `isConnected()` under-reports, and
    /// `deviceDidDisconnect` fires on drops the data stream then carries on straight through
    /// — the trace showed battery and mode reports still landing while both the link and the
    /// channel were believed down. Bytes cannot arrive from earbuds that are not there.
    private var lastFrameAt = Date.distantPast

    /// How long the last frame counts for. The buds push status every few seconds unprompted,
    /// so a gap this long means they have genuinely gone rather than merely fallen quiet.
    private static let frameFreshness: TimeInterval = 8

    /// True while frames are arriving often enough to prove the buds are present.
    private var isStreamLive: Bool { Date().timeIntervalSince(lastFrameAt) < Self.frameFreshness }

    private func assertLinkUp() {
        isConnected = true
        didFailUserConnect = false
        linkAssertedUntil = Date().addingTimeInterval(Self.linkAssertionGrace)
    }
    private var pollTimer: Timer?
    private var ticks = 0
    /// Aggregate value read through macOS's accessory-power service. Kept separate so the
    /// two-second IOBluetooth poll cannot erase it with the same stale empty wrapper that
    /// made the fallback necessary.
    private var accessoryBattery: Int?
    private var accessoryBatteryObservedAt: TimeInterval?
    private var isAccessoryBatteryRequestInFlight = false
    private var lastAccessoryBatteryRequestAt = Date.distantPast
    private var lastVendorBatteryRequestAt = Date.distantPast
    private var lastSoundFeatureRequestAt = Date.distantPast

    override init() {
        settings = AppSettings()
        super.init()
        refreshPairedDevices()
        device = selectedDeviceCandidate()
        protocolProfile = BudsProtocol.Profile.forDeviceName(device?.name)
        batteryNotificationCoordinator.setEnabled(settings.lowBatteryNotificationsEnabled)
        syncName()

        // Fires for *any* device connecting; we filter to ours. There is no
        // per-device connect notification in IOBluetooth, only a global one.
        IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceDidConnect(_:device:)))

        refreshConnectionState()

        // Two jobs at two rates. Re-reading the link is a local query, so it runs often and
        // keeps `isConnected` honest no matter which notification was missed. Actually
        // reaching for the buds pages the radio, so that only happens every tenth tick.
        pollTimer = Timer.scheduledTimer(
            withTimeInterval: Self.pollInterval, repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshConnectionState()
                self.ticks += 1
                self.refreshBattery()
                self.refreshSoundFeatures()
                if self.ticks % Self.ticksPerConnectAttempt == 0 { self.attemptAutoConnect() }
            }
        }
        pollTimer?.tolerance = Self.pollInterval / 2   // no deadline worth a forced wakeup
        attemptAutoConnect()
    }

    /// An existing session can drive the presentation without device discovery or polling.
    /// Used by hardware-free integration tests of the real session/feedback boundary.
    init(session: EarbudsSession, now: @escaping () -> TimeInterval,
         scheduleTimeout: @escaping (TimeInterval, DispatchWorkItem) -> Void,
         settings: AppSettings = AppSettings()) {
        self.settings = settings
        super.init()
        earbudsSession = session
        protocolProfile = session.profile
        quickNow = now
        scheduleQuickTimeout = scheduleTimeout
        session.onStateChange = { [weak self] in self?.syncSessionState() }
        syncSessionState()
    }

    // MARK: - Launch at login

    /// Refreshes the value in case the user changed the login-item permission in System
    /// Settings while the panel was closed.
    func refreshLaunchAtLoginState() {
        settings.refreshLaunchAtLogin()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        lastError = settings.setLaunchAtLogin(enabled)
    }

    func setLowBatteryNotifications(_ enabled: Bool) {
        guard enabled else {
            settings.setLowBatteryNotificationsEnabled(false)
            batteryNotificationCoordinator.setEnabled(false)
            if lastError == Self.lowBatteryNotificationError { lastError = nil }
            return
        }

        batteryNotificationCoordinator.requestAuthorization { [weak self] granted, error in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let accepted = granted && error == nil
                self.settings.setLowBatteryNotificationsEnabled(accepted)
                self.batteryNotificationCoordinator.setEnabled(accepted)
                if accepted {
                    if self.lastError == Self.lowBatteryNotificationError {
                        self.lastError = nil
                    }
                } else {
                    self.lastError = Self.lowBatteryNotificationError
                }
                self.onStateChange?()
            }
        }
    }

    func setConnectHUDEnabled(_ enabled: Bool) {
        settings.setConnectHUDEnabled(enabled)
        onStateChange?()
    }

    func setReconnectHUDEnabled(_ enabled: Bool) {
        settings.setReconnectHUDEnabled(enabled)
        onStateChange?()
    }

    func setUnexpectedDisconnectHUDEnabled(_ enabled: Bool) {
        settings.setUnexpectedDisconnectHUDEnabled(enabled)
        onStateChange?()
    }

    func setMenuBarBatteryEnabled(_ enabled: Bool) {
        settings.setMenuBarBatteryEnabled(enabled)
        onStateChange?()
    }

    func setDockIconEnabled(_ enabled: Bool) {
        settings.setDockIconEnabled(enabled)
        onStateChange?()
    }

    @discardableResult
    func setQuickNoiseHotKey(_ definition: HotKeyDefinition?) -> Bool {
        if let definition, !definition.isValid {
            quickHotKeyRejection = L10n.t("至少需要一个 Command、Option 或 Control 修饰键")
            return false
        }
        guard onQuickHotKeyChange?(definition) ?? true else {
            quickHotKeyRejection = L10n.t("该组合已被系统或其他应用占用，请换一个")
            return false
        }
        quickHotKeyRejection = nil
        settings.setQuickNoiseHotKey(definition)
        onStateChange?()
        return true
    }

    /// The recorder must not fight the shortcut it is replacing.
    func suspendQuickNoiseHotKey() {
        _ = onQuickHotKeyChange?(nil)
    }

    func resumeQuickNoiseHotKey() {
        guard let definition = settings.quickNoiseHotKey else { return }
        _ = onQuickHotKeyChange?(definition)
    }

    /// Returns true when the introduction, rather than the control popover, owns this entry.
    @discardableResult
    func panelWillOpen() -> Bool {
        // Opening the panel is an explicit, in-app action: drop the one-shot intent and any
        // pending narration so the popover and a stale quick action cannot both act.
        cancelQuickIntent()
        let version = WhatsNewView.version
        guard let onWhatsNewRequested,
              WhatsNewPresentationPolicy.requestIfNeeded(version: version, settings: settings)
        else { return false }
        onWhatsNewRequested()
        return true
    }

    func showWhatsNew() {
        onWhatsNewRequested?()
    }

    /// How often the link state is re-read. `isConnected()` is a local lookup, not a radio
    /// round trip, so this can be brisk — it sets how fast the menu bar item reacts to a
    /// case being shut.
    private static let pollInterval: TimeInterval = 2

    /// Connect attempts are the expensive part — a shut case answers with a page timeout —
    /// so they run every tenth poll, i.e. every 20s.
    /// ponytail: fixed interval, not a backoff. Tune these two before adding one.
    private static let ticksPerConnectAttempt = 10

    private func attemptAutoConnect() {
        // Pairing can happen while we are running, so keep looking until something turns up.
        refreshPairedDevices()
        if device == nil {
            device = selectedDeviceCandidate()
            protocolProfile = BudsProtocol.Profile.forDeviceName(device?.name)
            if device != nil { hasReadDisplayName = false }
        }
        guard !isConnected, !isSwitchedOff, !isBusy else { return }
        connect(auto: true)
    }

    /// Picks the paired device that advertises the `oppointeraction` control service.
    ///
    /// Matching on the service rather than on a hardcoded address means any earbuds
    /// speaking this protocol work, and no one's Bluetooth address ends up in the source.
    /// `BUDSBAR_ADDRESS` forces a specific one when several are paired.
    private func selectedDeviceCandidate() -> IOBluetoothDevice? {
        BluetoothDeviceDiscovery.select(
            forcedAddress: ProcessInfo.processInfo.environment["BUDSBAR_ADDRESS"],
            preferredAddress: settings.preferredDeviceAddress)
    }

    func selectDevice(address: String) {
        guard !isDeviceSelectionLocked, !isBusy else { return }
        let wanted = Self.normalizedAddress(address)
        guard wanted != selectedDeviceAddress,
              let next = BluetoothDeviceDiscovery.pairedOPODevices().first(where: {
                  Self.normalizedAddress($0.addressString ?? "") == wanted
              })
        else { return }

        isSwitchingDevice = true
        closeControlChannel()
        disconnectObserver?.unregister()
        disconnectObserver = nil
        device = next
        settings.preferredDeviceAddress = wanted
        protocolProfile = BudsProtocol.Profile.forDeviceName(next.name)
        name = next.name ?? Self.fallbackName
        hasReadDisplayName = false
        isConnected = false
        systemBluetoothConnected = nil
        isSwitchedOff = false
        didFailUserConnect = false
        linkAssertedUntil = .distantPast
        lastFrameAt = .distantPast
        battery = Battery()
        batteryFeature = .unknown
        batteryObservations = [:]
        deviceInformationFeature = .unknown
        deviceInformationRefresh = .idle
        deviceInformationObservedAt = nil
        equalizerFeature = .unknown
        customEqualizerFeature = .unknown
        gameModeFeature = .unknown
        pendingEqualizer = nil
        pendingGameMode = nil
        pendingMode = nil
        pendingANCLevel = nil
        operations = [:]
        soundRefresh = [:]
        unknownEqualizerMode = nil
        systemBattery = Battery()
        systemBatteryObservations.removeAll()
        batteryNotificationCoordinator.reset()
        accessoryBattery = nil
        accessoryBatteryObservedAt = nil
        lastAccessoryBatteryRequestAt = .distantPast
        lastVendorBatteryRequestAt = .distantPast
        lastSoundFeatureRequestAt = .distantPast
        placement = Placement()
        mode = nil
        ancLevel = nil
        quickNoiseState = QuickNoiseState()
        cancelQuickIntent()
        connectionGeneration &+= 1
        refreshConnectionState()
        isSwitchingDevice = false
    }

    private func refreshPairedDevices() {
        availableDevices = BluetoothDeviceDiscovery.pairedOPODevices().compactMap { device in
            guard let address = device.addressString else { return nil }
            let profile = BudsProtocol.Profile.forDeviceName(device.name)
            return DeviceOption(
                id: Self.normalizedAddress(address),
                name: device.name ?? Self.fallbackName,
                isAdapted: profile != .unknown)
        }
    }

    nonisolated private static func normalizedAddress(_ value: String) -> String {
        DeviceSelectionPolicy.normalizedAddress(value)
    }

    /// Called at app termination. Releasing the RFCOMM channel matters: macOS grants one
    /// per device, and a channel left to the OS reaper can refuse the next launch its open.
    func shutdown() {
        pollTimer?.invalidate()
        pollTimer = nil
        testTimer?.invalidate()
        testTimer = nil
        disconnectObserver?.unregister()
        disconnectObserver = nil
        closeControlChannel()
    }

    // MARK: - Power toggle

    func connect(auto: Bool = false) {
        guard !isBusy, let address = device?.addressString else { return }
        isAutoConnecting = auto
        // Intent is cleared straight away — the user asked for on, so the auto-connect poll
        // must be free to keep retrying. What holds the menu bar item in place across the
        // attempt is `isBusy` being part of `isAvailable`, not this flag.
        isSwitchedOff = false
        isBusy = true
        // Background retries neither surface errors nor erase one the user is reading.
        if !auto { lastError = nil }
        onStateChange?()
        // openConnection blocks until the baseband link is up or times out.
        DispatchQueue.global(qos: .userInitiated).async {
            let result = IOBluetoothDevice(addressString: address)?.openConnection() ?? kIOReturnNoDevice
            DispatchQueue.main.async {
                self.isBusy = false
                self.isAutoConnecting = false
                if result == kIOReturnSuccess { self.assertLinkUp() }
                // A failed background attempt is the normal state of a shut case, not an
                // error to display when the item next appears. A failed USER attempt is
                // different: with `isSwitchedOff` already cleared and `isBusy` ending here,
                // every availability term would be false and the item would vanish out from
                // under the toggle the user just flipped. `didFailUserConnect` keeps the item
                // and shows the error while leaving the poll free to retry — parking it in
                // `isSwitchedOff` instead also switched the retry off, so one slow page left
                // the app stuck disconnected until the toggle was used again.
                if result != kIOReturnSuccess, !auto {
                    self.lastError = Self.describe(result)
                    self.didFailUserConnect = true
                }
                // Refresh on both outcomes: a failed attempt still ends `isBusy`, and the
                // status item has to be told, or it sits stale until the next poll.
                self.refreshConnectionState()
            }
        }
    }

    func disconnect() {
        guard !isBusy, let address = device?.addressString else { return }
        // The user asked for down — an earlier up-assertion must not outvote them while
        // closeConnection completes.
        linkAssertedUntil = .distantPast
        // Keeps the menu bar item present so the toggle can be switched back on, and stops
        // the auto-connect poll from undoing this a few seconds later.
        isSwitchedOff = true
        // Whatever arrived before this moment no longer counts as evidence of a live link.
        lastFrameAt = .distantPast
        didFailUserConnect = false
        onStateChange?()
        isBusy = true
        closeControlChannel(intent: .disconnectedByUser)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = IOBluetoothDevice(addressString: address)?.closeConnection() ?? kIOReturnNoDevice
            DispatchQueue.main.async {
                self.isBusy = false
                if result != kIOReturnSuccess { self.lastError = Self.describe(result) }
                self.refreshConnectionState()
            }
        }
    }

    // MARK: - Connection tracking

    /// The one place the disconnect observer is written. Both `deviceDidConnect` and
    /// `refreshConnectionState` need to register it, and assigning over a live registration
    /// leaks it still armed — a later disconnect then fires every orphaned observer too.
    private func armDisconnectObserver(for device: IOBluetoothDevice) {
        disconnectObserver?.unregister()
        disconnectObserver = device.register(
            forDisconnectNotification: self,
            selector: #selector(deviceDidDisconnect(_:device:)))
    }

    @objc nonisolated private func deviceDidConnect(_ notification: IOBluetoothUserNotification, device connected: IOBluetoothDevice) {
        let address = connected.addressString
        DispatchQueue.main.async {
            guard let device = self.device, let address, address == device.addressString else { return }
            self.armDisconnectObserver(for: device)
            // A link coming back after a switch-off is macOS re-establishing audio for an
            // earbud that is still being worn, not the user asking for the buds back. It is
            // not evidence of intent, so it does not clear `isSwitchedOff` — nor is there any
            // point asserting a link the app has been told to ignore.
            guard !self.isSwitchedOff else { return }
            self.assertLinkUp()
            // Re-read the display name: a new link is the natural moment to notice a rename.
            self.hasReadDisplayName = false
            self.refreshConnectionState()
        }
    }

    @objc nonisolated private func deviceDidDisconnect(_ notification: IOBluetoothUserNotification, device disconnected: IOBluetoothDevice) {
        let address = disconnected.addressString
        DispatchQueue.main.async {
            guard let address, address == self.device?.addressString else { return }
            self.disconnectObserver = nil
            self.linkAssertedUntil = .distantPast   // a real drop beats any grace window
            self.closeControlChannel()
            self.refreshConnectionState()
        }
    }

    /// Mirrors the name macOS shows in the Bluetooth settings.
    ///
    /// That is not `IOBluetoothDevice.name`, which reports the name the earbuds advertise
    /// over the air — renaming a device in Bluetooth settings does not change what the
    /// hardware calls itself, so the two drift apart (here: "Realme Buds" on screen,
    /// "realme Buds T500 Pro" over the air). Only the Bluetooth daemon holds the display
    /// name; it is in no readable preference file or IORegistry entry, and
    /// `system_profiler` is the one interface that reports it.
    ///
    /// Spawning a process is far too slow for the 2s poll that calls this, so the lookup
    /// runs once in the background and is repeated only when a new link comes up — which
    /// is also when a rename would realistically be noticed. The advertised name stands in
    /// meanwhile, and the hardcoded default only shows before either has answered.
    private func syncName() {
        if name == Self.fallbackName, let advertised = device?.name, !advertised.isEmpty {
            name = advertised
        }

        guard !hasReadDisplayName else { return }
        hasReadDisplayName = true
        guard let address = device?.addressString else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let displayName = Self.displayNameFromSystemProfiler(address: address)
            else { return }
            DispatchQueue.main.async {
                if self.name != displayName {
                    self.name = displayName
                    self.onStateChange?()
                }
            }
        }
    }

    /// Reads the name Bluetooth settings shows. Each device is a single-pair dictionary
    /// keyed by its display name, so the key is the value we want and the address inside
    /// identifies which entry is ours.
    nonisolated private static func displayNameFromSystemProfiler(address: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // Drain before waiting: a full pipe buffer would deadlock the child.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]]
        else { return nil }

        let wanted = address.replacingOccurrences(of: "-", with: ":").uppercased()
        for section in sections {
            // Look in both lists so the name is right even when the buds are away.
            for listKey in ["device_connected", "device_not_connected"] {
                guard let list = section[listKey] as? [[String: Any]] else { continue }
                for entry in list {
                    for (displayName, raw) in entry {
                        guard let info = raw as? [String: Any],
                              let addr = info["device_address"] as? String,
                              addr.uppercased() == wanted
                        else { continue }
                        return displayName
                    }
                }
            }
        }
        return nil
    }

    func refreshConnectionState() {
        syncName()
        let systemConnected = device?.isConnected()
        systemBluetoothConnected = systemConnected
        // A live stream outranks everything else. `isConnected()` under-reports badly — it
        // goes false while the headset link is plainly still up, because the audio side holds
        // its own reference to a device this process has stopped connecting to — and the
        // assertion grace only papered over that for its ten seconds. Once it lapsed the
        // toggle flipped itself off, auto-connect asserted the link up again, and the two took
        // turns forever. The remaining terms are for the window before the first frame lands.
        //
        // A switch-off beats all of it. Frames keep arriving for a while after
        // `closeConnection` — believing them would put the app straight back into the loop
        // under a new name.
        let connected = !isSwitchedOff
            && (isStreamLive
                || isControlChannelOpen
                || (systemConnected ?? false)
                || Date() < linkAssertedUntil)
        if connected != isConnected {
            AppLogger.bluetooth.debug(
                "Link changed connected=\(connected) stream=\(self.isStreamLive) channel=\(self.isControlChannelOpen) available=\(connected || self.isSwitchedOff)")
        }
        isConnected = connected
        // `isSwitchedOff` is deliberately not touched here. It is user intent, and this
        // method is a state re-read that the poll calls every 2s — clearing the flag on
        // `connected` raced the poll against closeConnection(): the tick landing before the
        // link finished dropping saw connected=true, wiped the just-set flag, and the item
        // vanished once the drop completed. Intent is written only by connect()/disconnect()
        // and by deviceDidConnect (a genuine new link means the buds are on and in use).
        defer { onStateChange?() }
        if connected {
            // The connect notification only fires for connections made while we are running,
            // so buds already connected at launch would never get a disconnect observer —
            // and shutting the case would go unnoticed, leaving the menu bar item on screen.
            if disconnectObserver == nil, let device {
                armDisconnectObserver(for: device)
            }
            refreshSystemBattery()
            openControlChannel()
        } else {
            // The closed case stops sending its battery block and an audio-link handoff can
            // briefly make the RFCOMM link look down. Keep the last confirmed case level for
            // this app run; left/right readings are discarded because they change faster and
            // are immediately re-reported when either bud is active again.
            battery = Battery(left: nil, right: nil, enclosure: battery.enclosure, combined: nil)
            systemBattery = Battery()
            systemBatteryObservations.removeAll()
            batteryNotificationCoordinator.reset()
            accessoryBattery = nil
            accessoryBatteryObservedAt = nil
            lastAccessoryBatteryRequestAt = .distantPast
            placement = Placement()
            mode = nil
            ancLevel = nil
            pendingMode = nil
            pendingANCLevel = nil
            pendingEqualizer = nil
            pendingGameMode = nil
        }
    }

    // MARK: - System battery

    /// Reads the battery indicators maintained by macOS for Bluetooth audio devices.
    ///
    /// These selectors are present on the macOS IOBluetooth runtime but are not part of
    /// the public SDK headers. `responds(to:)` keeps older/newer runtimes without a given
    /// indicator readable, and KVC safely boxes the Objective-C scalar result as NSNumber.
    private static func systemBatteryValue(_ device: IOBluetoothDevice, key: String) -> Int? {
        let selector = Selector(key)
        guard device.responds(to: selector),
              let number = device.value(forKey: key) as? NSNumber
        else { return nil }

        let value = number.intValue
        return (1...100).contains(value) ? value : nil
    }

    /// Updates the system fallback without overwriting vendor-protocol readings. The two
    /// sources have different lifetimes: a vendor frame can identify a bud's placement,
    /// while the system audio link may only expose one aggregate percentage.
    private func refreshSystemBattery() {
        guard let device, let address = device.addressString else { return }
        // IOBluetooth wrappers can keep stale battery indicators across both a normal
        // reconnect and a Bluetooth power cycle. Always read a current paired-device
        // snapshot; this method already runs on the existing two-second connected poll.
        let source = BluetoothDeviceDiscovery.pairedDeviceSnapshot(address: address) ?? device

        var next = Battery(
            left: Self.systemBatteryValue(source, key: "batteryPercentLeft")
                .map { BatteryReading(level: $0) },
            right: Self.systemBatteryValue(source, key: "batteryPercentRight")
                .map { BatteryReading(level: $0) },
            enclosure: Self.systemBatteryValue(source, key: "batteryPercentCase")
                .map { BatteryReading(level: $0) },
            combined: (Self.systemBatteryValue(source, key: "batteryPercentCombined")
                ?? Self.systemBatteryValue(source, key: "batteryPercentSingle"))
                .map { BatteryReading(level: $0) }
        )

        let runtimeHasHeadsetBattery = next.left?.level != nil || next.right?.level != nil
            || next.combined?.level != nil
        if runtimeHasHeadsetBattery {
            accessoryBattery = nil
            accessoryBatteryObservedAt = nil
        } else {
            next.combined = accessoryBattery.map { BatteryReading(level: $0) }
        }

        let readAt = ProcessInfo.processInfo.systemUptime
        for (slot, reading) in [(BatteryPresentation.Kind.left, next.left), (.right, next.right),
                                (.enclosure, next.enclosure), (.combined, next.combined)] {
            // Reusing the existing accessory result is not a new pmset observation.
            let observedAt = slot == .combined && !runtimeHasHeadsetBattery
                ? accessoryBatteryObservedAt : readAt
            if let reading, let observedAt {
                systemBatteryObservations[slot] = BatterySlotObservation(
                    reading: reading, generation: connectionGeneration, observedAt: observedAt)
            } else { systemBatteryObservations.removeValue(forKey: slot) }
        }

        if next != systemBattery {
            systemBattery = next
            updateBatteryNotifications()
            if Self.isTracing {
                let value = next.combined?.level.map(String.init) ?? "unknown"
                AppLogger.bluetooth.debug("System battery combined=\(value, privacy: .public)")
            }
        }

        let vendorHasHeadsetBattery = battery.left?.level != nil || battery.right?.level != nil
            || battery.combined?.level != nil
        if !runtimeHasHeadsetBattery, !vendorHasHeadsetBattery {
            requestAccessoryBatteryIfNeeded(
                deviceName: device.name ?? name,
                address: Self.normalizedAddress(address))
        }
    }

    /// `pmset` is a subprocess, so it is used only when both normal battery sources are
    /// empty and no more than once per interval. The result is aggregate by definition and
    /// is therefore assigned only to `combined`, never copied into left and right.
    private static let accessoryBatteryRefreshInterval: TimeInterval = 10

    private func requestAccessoryBatteryIfNeeded(deviceName: String, address: String) {
        guard !isAccessoryBatteryRequestInFlight,
              Date().timeIntervalSince(lastAccessoryBatteryRequestAt)
                  >= Self.accessoryBatteryRefreshInterval
        else { return }

        isAccessoryBatteryRequestInFlight = true
        lastAccessoryBatteryRequestAt = Date()
        DispatchQueue.global(qos: .utility).async {
            let value = SystemAccessoryBatteryReader.read(deviceName: deviceName)
            DispatchQueue.main.async {
                self.isAccessoryBatteryRequestInFlight = false
                guard self.isConnected, self.selectedDeviceAddress == address else { return }
                self.accessoryBattery = value
                self.accessoryBatteryObservedAt = value == nil ? nil : ProcessInfo.processInfo.systemUptime
                // Compose the fresh aggregate with any case value immediately; do not make
                // the user wait for the next two-second UI poll.
                self.refreshSystemBattery()
                self.onStateChange?()
            }
        }
    }

    // MARK: - Vendor control channel

    private func openControlChannel() {
        if let earbudsSession {
            switch earbudsSession.connectionState {
            case .idle, .failed:
                earbudsSession.open(intent: isAutoConnecting ? .automatic : .connected)
            default:
                break
            }
            return
        }

        guard let device else { return }
        let transport = RFCOMMTransport(device: device, tracing: Self.isTracing)
        var initialState = EarbudsState()
        initialState.battery = battery
        initialState.batteryFeature = batteryFeature
        initialState.deviceInformationFeature = deviceInformationFeature
        initialState.equalizerFeature = equalizerFeature
        initialState.gameModeFeature = gameModeFeature
        initialState.placement = placement
        initialState.mode = mode
        initialState.ancLevel = ancLevel
        let session = EarbudsSession(
            profile: protocolProfile, transport: transport, initialState: initialState)
        session.onActivity = { [weak self] in self?.controlChannelBecameActive() }
        session.onStateChange = { [weak self] in self?.syncSessionState() }
        controlTransport = transport
        earbudsSession = session
        session.open(intent: isAutoConnecting ? .automatic : .connected)
    }

    private func closeControlChannel(intent: ConnectionIntent = .automatic) {
        earbudsSession?.close(intent: intent)
        earbudsSession = nil
        storedCommandService?.bind(session: nil, targetDeviceID: nil)
        isDeviceWriteBusy = false
        controlTransport = nil
        isControlChannelOpen = false
        // A one-shot intent belongs to the link it was armed on; nothing may carry it over.
        cancelQuickIntent(dismissFeedback: intent == .disconnectedByUser || quickNoiseState.isWaitingForMode)
    }

    private func controlChannelBecameActive() {
        guard !isSwitchedOff else {
            closeControlChannel(intent: .disconnectedByUser)
            return
        }
        lastFrameAt = Date()
        assertLinkUp()
    }

    private func syncSessionState() {
        guard let earbudsSession else { return }
        storedCommandService?.bind(session: earbudsSession,
            targetDeviceID: selectedDeviceAddress ?? earbudsSession.sessionID.uuidString)
        isControlChannelOpen = earbudsSession.connectionState == .ready
        isDeviceWriteBusy = earbudsSession.writeLeaseID != nil
            || earbudsSession.state.operations.values.contains(where: { $0.phase.isPending })

        let next = earbudsSession.state
        battery = next.battery
        batteryObservations = next.batteryObservations
        connectionGeneration = next.connectionGeneration
        batteryFeature = next.batteryFeature
        deviceInformationFeature = next.deviceInformationFeature
        if next.deviceInformationRefresh == .succeeded && deviceInformationRefresh != .succeeded {
            deviceInformationObservedAt = ProcessInfo.processInfo.systemUptime
        }
        deviceInformationRefresh = next.deviceInformationRefresh
        equalizerFeature = next.equalizerFeature
        customEqualizerFeature = next.customEqualizerFeature
        gameModeFeature = next.gameModeFeature
        pendingEqualizer = next.pendingEqualizer
        pendingGameMode = next.pendingGameMode
        pendingMode = next.pendingMode
        if Self.isTracing {
            for (feature, operation) in next.operations where operations[feature] != operation {
                let detail = "operation sessionGeneration=\(operation.generation) id=\(operation.id) feature=\(feature) phase=\(operation.phase) target=\(operation.target)"
                AppLogger.session.debug("\(detail, privacy: .public)")
            }
        }
        operations = next.operations
        soundRefresh = next.soundRefresh
        x4Features = next.x4
        unknownEqualizerMode = next.unknownEqualizerMode
        pendingANCLevel = next.pendingANCLevel
        if case .loading = batteryFeature {
            lastVendorBatteryRequestAt = Date()
        }
        placement = next.placement
        mode = next.mode
        ancLevel = next.ancLevel
        quickNoiseState.confirmedMode = next.mode
        quickNoiseState.operationPending = next.operations[.noise]?.phase.isPending == true
        if quickNoiseState.isWaitingForMode,
           !isControlChannelOpen || quickNoiseState.pendingGeneration != next.connectionGeneration {
            cancelQuickIntent()
        }
        if let mode = next.mode {
            let wasWaiting = quickNoiseState.isWaitingForMode
            let decision = QuickNoiseReducer.modeArrived(
                &quickNoiseState, mode: mode, generation: next.connectionGeneration,
                now: quickNow())
            quickIntentTimeoutWorkItem?.cancel()
            quickIntentTimeoutWorkItem = nil
            if case .send(let target) = decision {
                if pendingQuickFeedback == .full { onQuickActionFeedback?(.submitted) }
                if !set(mode: target) {
                    _ = reportQuickFailure(lastError ?? L10n.t("降噪切换未能发送"))
                }
            } else if wasWaiting {
                _ = reportQuickFailure(L10n.t("未收到当前模式，未执行切换"))
            }
        }
        resolveQuickFeedback()
        updateBatteryNotifications()

        if case .failed(let error) = earbudsSession.connectionState {
            lastError = error.message
            AppLogger.session.error("Session failed: \(error.message, privacy: .public)")
        } else if isControlChannelOpen {
            lastError = nil
            if ProcessInfo.processInfo.environment["BUDSBAR_TEST"] != nil,
               testTimer == nil, testQueue.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.startModeTest() }
            }
        }
        onStateChange?()
    }

    private func updateBatteryNotifications() {
        func preferred(_ vendor: BatteryReading?, _ system: BatteryReading?) -> BatteryReading? {
            vendor?.level != nil ? vendor : system
        }

        let left = preferred(battery.left, systemBattery.left)
        let right = preferred(battery.right, systemBattery.right)
        var suppressedComponents: Set<BatteryComponent> = []
        if placement.left == .inCase { suppressedComponents.insert(.left) }
        if placement.right == .inCase { suppressedComponents.insert(.right) }

        batteryNotificationCoordinator.update(
            deviceName: name,
            state: Battery(
                left: left,
                right: right,
                enclosure: preferred(battery.enclosure, systemBattery.enclosure),
                combined: preferred(battery.combined, systemBattery.combined)),
            suppressing: suppressedComponents)
    }

    // MARK: - Noise control

    @discardableResult
    func set(mode requested: NoiseMode) -> Bool {
        // Deliberately not updating `mode` here. The buds echo a state notification
        // once they have actually switched, and that echo is what the UI renders —
        // it is also what keeps this panel and the phone app in agreement.
        guard supportsNoiseControl else {
            lastError = L10n.t("此耳机型号尚未适配降噪控制")
            return false
        }
        return submitCommand(.noise(requested, rememberedLevel: ancLevel))
    }

    var canQuickNoiseControl: Bool {
        isControlChannelOpen && supportsNoiseControl
            && !isDeviceWriteBusy && operations[.noise]?.phase.isPending != true
    }

    /// Option-click and the global hotkey: ANC → Transparency, Transparency or Off → ANC.
    @discardableResult
    @objc func quickToggle() -> Bool { quickToggle(style: .full) }

    /// The quick menu's own toggle row. The menu is its own acknowledgement, so it stays
    /// quiet unless something failed.
    @discardableResult
    @objc func quickToggleFromMenu() -> Bool { quickToggle(style: .failuresOnly) }

    @discardableResult
    private func quickToggle(style: QuickActionFeedbackStyle) -> Bool {
        // A repeated press must neither send again nor steal the accepted command's reply.
        guard operations[.noise]?.phase.isPending != true else { return false }
        if quickNoiseState.isWaitingForMode { return true }
        guard canQuickNoiseControl else {
            return reportQuickFailure(isDeviceWriteBusy ? CommandErrorCode.busy.message : L10n.t("控制通道尚未就绪，请先连接耳机"))
        }
        quickNoiseState.confirmedMode = mode
        pendingQuickFeedback = style
        quickFeedbackOperation = nil
        switch QuickNoiseReducer.toggle(
            &quickNoiseState, generation: connectionGeneration,
            now: quickNow()) {
        case .send(let target):
            if style == .full { onQuickActionFeedback?(.submitted) }
            guard set(mode: target) else {
                return reportQuickFailure(lastError ?? L10n.t("降噪切换未能发送"))
            }
            return true
        case .waitForMode:
            // The buds have not reported the current mode yet. The reducer holds the intent
            // for two seconds and sends at most one command once the real mode arrives; the
            // timer below is what makes "two seconds" true when that report never comes.
            if style == .full { onQuickActionFeedback?(.waitingForMode) }
            scheduleQuickIntentTimeout()
            return true
        case .ignored:
            return reportQuickFailure(L10n.t("上一项降噪操作尚未结束，请稍候"))
        }
    }

    /// The intent is one-shot. Without this the state would stay "waiting" forever after a
    /// silent mode report, and every later press would be a no-op that still appeared to act.
    private func scheduleQuickIntentTimeout() {
        quickIntentTimeoutWorkItem?.cancel()
        guard let since = quickNoiseState.pendingSince,
              let generation = quickNoiseState.pendingGeneration else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.quickNoiseState.isWaitingForMode,
                  self.quickNoiseState.pendingSince == since,
                  self.quickNoiseState.pendingGeneration == generation else { return }
            self.quickIntentTimeoutWorkItem = nil
            QuickNoiseReducer.cancel(&self.quickNoiseState)
            _ = self.reportQuickFailure(L10n.t("未收到当前模式，未执行切换"))
        }
        quickIntentTimeoutWorkItem = work
        scheduleQuickTimeout(max(0, since + QuickNoiseReducer.intentTimeout - quickNow()), work)
    }

    /// Drops an armed intent together with the narration it owned.
    func cancelQuickIntent(dismissFeedback: Bool = true) {
        quickIntentTimeoutWorkItem?.cancel()
        quickIntentTimeoutWorkItem = nil
        QuickNoiseReducer.cancel(&quickNoiseState)
        pendingQuickFeedback = nil
        quickFeedbackOperation = nil
        if dismissFeedback { onQuickActionFeedbackDismissed?() }
    }

    /// Explicit menu choices: the menu is its own acknowledgement, so only failures surface.
    @discardableResult
    func selectNoiseMode(_ requested: NoiseMode) -> Bool {
        guard operations[.noise]?.phase.isPending != true else { return false }
        cancelQuickIntent()
        guard canQuickNoiseControl else {
            return reportQuickFailure(isDeviceWriteBusy ? CommandErrorCode.busy.message : L10n.t("控制通道尚未就绪，请先连接耳机"))
        }
        pendingQuickFeedback = .failuresOnly
        guard set(mode: requested) else {
            return reportQuickFailure(lastError ?? L10n.t("降噪切换未能发送"))
        }
        return true
    }

    @discardableResult
    func selectANCLevel(_ requested: ANCLevel) -> Bool {
        guard operations[.noise]?.phase.isPending != true else { return false }
        cancelQuickIntent()
        guard canQuickNoiseControl else {
            return reportQuickFailure(isDeviceWriteBusy ? CommandErrorCode.busy.message : L10n.t("控制通道尚未就绪，请先连接耳机"))
        }
        pendingQuickFeedback = .failuresOnly
        guard set(ancLevel: requested) else {
            return reportQuickFailure(lastError ?? L10n.t("降噪切换未能发送"))
        }
        return true
    }

    @objc func chooseNoiseMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let requested = NoiseMode(rawValue: raw) else { return }
        _ = selectNoiseMode(requested)
    }

    @objc func chooseANCLevel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let requested = ANCLevel(rawValue: raw) else { return }
        _ = selectANCLevel(requested)
    }

    @discardableResult
    private func reportQuickFailure(_ message: String) -> Bool {
        pendingQuickFeedback = nil
        quickFeedbackOperation = nil
        onQuickActionFeedback?(.failed(message))
        return false
    }

    /// Turns a finished noise operation into the message the entry point promised to show.
    private func resolveQuickFeedback() {
        guard !quickNoiseState.isWaitingForMode,
              let style = pendingQuickFeedback, let operation = operations[.noise] else { return }
        if quickFeedbackOperation == nil {
            guard operation.phase.isPending else { return }
            quickFeedbackOperation = (operation.id, operation.generation)
        }
        guard quickFeedbackOperation?.id == operation.id,
              quickFeedbackOperation?.generation == operation.generation else { return }
        switch operation.phase {
        case .confirmed:
            pendingQuickFeedback = nil
            quickFeedbackOperation = nil
            guard style == .full, let mode else { return }
            onQuickActionFeedback?(.confirmed(
                mode, mode == .noiseCancellation ? ancLevel : nil))
        case .differentState, .timedOut, .sendFailed, .cancelled:
            pendingQuickFeedback = nil
            quickFeedbackOperation = nil
            onQuickActionFeedback?(.failed(operation.phase.message ?? L10n.t("降噪切换未确认")))
        case .queued, .sent:
            break
        }
    }

    /// Same contract as `set(mode:)` — the level shown is the level the buds reported, not
    /// the one that was asked for, so the panel and the phone app cannot drift apart.
    @discardableResult
    func set(ancLevel requested: ANCLevel) -> Bool {
        guard supportsNoiseControl else {
            lastError = L10n.t("此耳机型号尚未适配降噪控制")
            return false
        }
        return submitCommand(.ancLevel(requested))
    }

    func set(equalizer preset: EQPreset) {
        guard supportsEqualizer else {
            lastError = L10n.t("此耳机型号尚未适配均衡器控制")
            return
        }
        _ = submitCommand(.equalizer(preset))
    }

    func set(gameMode enabled: Bool) {
        guard supportsGameMode else {
            lastError = L10n.t("此耳机型号尚未适配游戏模式")
            return
        }
        _ = submitCommand(.gameMode(enabled))
    }

    private static let vendorBatteryRefreshInterval: TimeInterval = 30

    func refreshBattery(force: Bool = false) {
        guard isConnected,
              force || Date().timeIntervalSince(lastVendorBatteryRequestAt)
                  >= Self.vendorBatteryRefreshInterval,
              earbudsSession?.retryBatterySync() == true
        else { return }
        lastVendorBatteryRequestAt = Date()
    }

    @discardableResult
    func refreshDeviceInformation() -> Bool {
        guard deviceInformationRefresh != .loading else { return false }
        guard isControlChannelOpen else {
            deviceInformationRefresh = .failed(L10n.t("控制通道尚未就绪，请先连接耳机"))
            return false
        }
        return earbudsSession?.retryDeviceInformationSync() ?? false
    }

    private static let soundFeatureRefreshInterval: TimeInterval = 10

    func refreshSoundFeatures(force: Bool = false) {
        guard isConnected,
              supportsEqualizer || supportsGameMode,
              force || Date().timeIntervalSince(lastSoundFeatureRequestAt)
                  >= Self.soundFeatureRefreshInterval,
              earbudsSession?.refreshSoundFeatures() == true
        else { return }
        lastSoundFeatureRequestAt = Date()
    }

    func refreshCustomEqualizer() {
        _ = earbudsSession?.refreshCustomEqualizer()
    }

    /// Explicit diagnostic retry of the vendor channel; does not change the audio link.
    var canRetryControlConnection: Bool {
        isConnected && !isSwitchedOff && !isControlChannelOpen
    }

    func retryControlConnection() {
        guard canRetryControlConnection else { return }
        openControlChannel()
    }

    func applyCustomEqualizer(_ baseline: CustomEqualizer, gains: [Int8]) -> Bool {
        submitCommand(.customEqualizer(baseline, gains: gains))
    }

    func customEqualizerRejection(_ baseline: CustomEqualizer, gains: [Int8]) -> String? {
        guard let earbudsSession else { return L10n.t("控制会话不存在，请重新连接耳机") }
        return earbudsSession.customEqualizerRejection(baseline, gains: gains)
    }

    func manageCustomEqualizer(_ action: CustomEQAction, baseline: CustomEqualizer?, target: CustomEqualizer) -> Bool {
        submitCommand(.manageCustomEqualizer(action, baseline: baseline, target: target))
    }

    func createAndActivateCustomEqualizer(_ target: CustomEqualizer) -> Bool {
        submitCommand(.createAndActivate(target))
    }

    var supportsCustomEqualizer: Bool { protocolProfile.supportsCustomEqualizer }
    var supportsX4Features: Bool { protocolProfile == .encoX4 }

    func refreshX4Features() { earbudsSession?.refreshX4Features() }
    func set(adaptiveLevel: AdaptiveANCLevel) { _ = earbudsSession?.set(adaptiveLevel: adaptiveLevel) }
    func set(spatialAudio: SpatialAudioMode) { _ = earbudsSession?.set(spatialAudio: spatialAudio) }
    func set(bassWaveCurrent: Int8) { _ = earbudsSession?.set(bassWaveCurrent: bassWaveCurrent) }
    func set(gameSoundEnabled: Bool) { _ = earbudsSession?.set(gameSoundEnabled: gameSoundEnabled) }
    func set(promptVolume: Int) { _ = earbudsSession?.set(promptVolume: promptVolume) }
    func set(featureFlag: X4FeatureFlag, enabled: Bool) { _ = earbudsSession?.set(featureFlag: featureFlag, enabled: enabled) }
    func set(findEarbuds: Bool) { _ = earbudsSession?.set(findEarbuds: findEarbuds) }
    func startFitTest() { _ = earbudsSession?.startFitTest() }
    func startSpineCalibration() { _ = earbudsSession?.startSpineCalibration() }
    func cancelSpineCalibration() { _ = earbudsSession?.cancelSpineCalibration() }
    func refreshSpineHistory() { _ = earbudsSession?.refreshSpineHistory() }
    func set(touchGesture: X4TouchGesture) { _ = earbudsSession?.set(touchGesture: touchGesture) }
    func operateMultiConnect(_ op: X4MultiConnectOp, addressDisplay: [UInt8]) {
        _ = earbudsSession?.operateMultiConnect(op, addressDisplay: addressDisplay)
    }
    func refreshConnectedDevices() { earbudsSession?.refreshConnectedDevices() }
    func set(noiseCycleMask: NoiseCycleMask) { _ = earbudsSession?.set(noiseCycleMask: noiseCycleMask) }
    func set(x4Equalizer: X4EQPreset) { _ = earbudsSession?.set(x4Equalizer: x4Equalizer) }

    // MARK: - Mode cycle test

    /// Drives every mode and every ANC level in turn so the commands can be verified end to
    /// end against the notifications the buds send back. Runs only under BUDSBAR_TEST=1.
    private var testQueue: [(label: String, send: () -> Void)] = []
    private var testTimer: Timer?

    private func startModeTest() {
        guard isControlChannelOpen else { return }
        testQueue = ANCLevel.allCases.map { level in
            ("ANC \(level.label), value \(self.protocolProfile.wire(for: level).map(String.init) ?? "unsupported")",
             { [weak self] in self?.set(ancLevel: level) })
        } + [
            ("Transparency", { [weak self] in self?.set(mode: .transparency) }),
            ("Off", { [weak self] in self?.set(mode: .off) }),
        ]
        testLog("cycling modes, 3s apart")
        testTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let next = self.testQueue.first else {
                    self.testLog("mode cycle complete")
                    self.testTimer?.invalidate()
                    self.testTimer = nil
                    return
                }
                self.testQueue.removeFirst()
                self.testLog("commanding \(next.label)")
                next.send()
            }
        }
    }

    private func testLog(_ message: String) {
        AppLogger.diagnostics.notice("Mode test: \(message, privacy: .public)")
    }

    // MARK: - Errors

    private static func describe(_ code: IOReturn) -> String {
        switch code {
        case kIOReturnSuccess: return L10n.t("正常")
        case kIOReturnTimeout: return L10n.t("连接超时——耳机可能处于休眠、充电盒内或超出范围")
        case kIOReturnNoDevice: return L10n.t("未找到设备")
        case kIOReturnBusy: return L10n.t("设备忙")
        case kIOReturnExclusiveAccess: return L10n.t("设备已被其他应用占用")
        case kIOReturnNotOpen: return L10n.t("设备未打开")
        default: return "系统错误（IOReturn \(code)）"
        }
    }
}
