import Foundation
import Observation
import BudsCore

struct DiagnosticBatteryInput {
    let slot: DiagnosticBatterySlot
    let reading: BatteryReading?
    let source: DiagnosticSource
    let observedAt: TimeInterval?
}

/// Main projects its already acquired caches here. Optional times mean unavailable evidence time.
/// For battery inputs use the existing vendor/system precedence per slot, never duplicate aggregate L/R.
struct DiagnosticStateInput {
    var deviceID: UUID? = nil
    var profile: BudsProtocol.Profile? = nil
    var systemBluetooth: DiagnosticConnectionState = .unknown
    var observation: SessionObservation? = nil
    var battery: [DiagnosticBatteryInput] = []
    var information: FeatureState<DeviceInformation>? = nil
    var informationRefresh: DeviceInformationRefreshState? = nil
    var informationObservedAt: TimeInterval? = nil
}

/// App-owned, process-only observation sink. It never issues a query, retry or Bluetooth command.
@Observable @MainActor
final class DiagnosticStore {
    nonisolated static let eventLimit = 500
    private struct Entry {
        let deviceID: UUID?
        let sessionID: UUID?
        let requestID: UUID?
        let event: DiagnosticEvent
    }
    private var entries: [Entry] = []
    private(set) var droppedEventCount = 0
    private(set) var status = DiagnosticStatus()
    private var deviceID: UUID?
    private var sessionID: UUID?
    private var profile: BudsProtocol.Profile?
    private let startedAt: TimeInterval
    private let now: () -> TimeInterval
    private let appVersion: String
    private let osVersion: String
    @ObservationIgnored private let provider: (@MainActor () -> DiagnosticStateInput)?

    init(appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
         osVersion: String? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         provider: (@MainActor () -> DiagnosticStateInput)? = nil) {
        self.now = now
        startedAt = now()
        self.appVersion = Self.version(appVersion)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        self.osVersion = Self.version(osVersion ?? "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
        self.provider = provider
    }

    func refreshFromProvider() {
        guard let provider else { return }
        ingest(provider())
    }

    func ingest(_ input: DiagnosticStateInput) {
        selectDevice(input.deviceID, profile: input.profile)
        receive(input.observation)
        updateConnection(systemBluetooth: input.systemBluetooth, controlChannel: status.controlChannel)
        for battery in input.battery {
            recordBattery(slot: battery.slot, reading: battery.reading, source: battery.source, observedAt: battery.observedAt)
        }
        if input.information != nil || input.informationRefresh != nil {
            receiveInformation(input.information ?? input.observation?.state.deviceInformationFeature ?? .unknown,
                refresh: input.informationRefresh ?? input.observation?.state.deviceInformationRefresh ?? .idle,
                observedAt: input.informationObservedAt)
        }
    }

    /// Connect directly to service.observeRequests. Never copy a source string or receipt payload into JSON.
    func recordCommand(receipt: CommandReceipt, source: String, acceptedAt: TimeInterval) {
        let input = provider?()
        if let input { ingest(input) }
        record(receipt, source: DiagnosticSource(entry: source), sentAt: receipt.sentAt,
               acceptedAt: acceptedAt)
    }

    var eventCount: Int { entries.count }
    var recentRequests: [(id: UUID, event: DiagnosticEvent)] {
        let projected = snapshot().events
        var seen = Set<UUID>()
        return zip(entries, projected).reversed().compactMap { entry, event in
            guard let id = entry.requestID, seen.insert(id).inserted else { return nil }
            return (id, event)
        }.prefix(20).map { $0 }
    }
    private func relative(_ time: TimeInterval) -> TimeInterval? {
        guard time.isFinite else { return nil }
        // Caches can be acquired before the lazy App-owned diagnostics store is initialized.
        return time - startedAt
    }
    private static func version(_ value: String) -> String {
        // Actual profiles return dotted numeric firmware; arbitrary text is not export metadata.
        guard !value.isEmpty, value.utf8.count <= 64,
              value.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
              value.utf8.contains(where: { (48...57).contains($0) }) else { return "unknown" }
        return value
    }

    /// Supply a stable runtime UUID for the selected device, never an address or hashed address.
    /// Same device reconnect keeps historical readings; selecting a different device clears its cache.
    func selectDevice(_ runtimeID: UUID?, profile: BudsProtocol.Profile?) {
        if deviceID != runtimeID { status = DiagnosticStatus(); sessionID = nil }
        deviceID = runtimeID
        self.profile = profile
    }

    func updateConnection(systemBluetooth: DiagnosticConnectionState, controlChannel: DiagnosticConnectionState) {
        if status.systemBluetooth != systemBluetooth {
            append(feature: .bluetooth, stage: .observed,
                   result: systemBluetooth == .ready ? .connected : systemBluetooth == .unknown ? .unknown : .disconnected,
                   source: .systemBluetooth, session: sessionID)
        }
        status.systemBluetooth = systemBluetooth
        status.controlChannel = controlChannel
    }

    /// Feed the existing service observation. No protocol extension and no polling.
    func receive(_ observation: SessionObservation?) {
        guard let observation else { status.controlChannel = .disconnected; sessionID = nil; return }
        sessionID = observation.sessionID
        switch observation.connectionState {
        case .ready: status.controlChannel = .ready
        case .idle, .disconnecting: status.controlChannel = .disconnected
        case .connecting, .basebandConnected, .openingControlChannel, .handshaking, .syncing: status.controlChannel = .connecting
        case .failed: status.controlChannel = .failed
        }
        let generation = observation.state.connectionGeneration
        for evidence in observation.features.values where evidence.sessionID == observation.sessionID && evidence.generation == generation {
            markData(source: evidence.source == .report ? .report : .readback, at: evidence.observedAt)
        }
        for (slot, evidence) in observation.state.batteryObservations where evidence.generation == generation {
            let projected: DiagnosticBatterySlot
            switch slot {
            case .left: projected = .left
            case .right: projected = .right
            case .enclosure: projected = .enclosure
            }
            recordBattery(slot: projected, reading: evidence.reading, source: .report, observedAt: evidence.observedAt)
        }
        receiveInformation(observation.state.deviceInformationFeature, refresh: observation.state.deviceInformationRefresh)
    }

    func recordBattery(slot: DiagnosticBatterySlot, reading: BatteryReading?, source: DiagnosticSource, observedAt: TimeInterval?) {
        // An absent provider cache is not a newly observed unknown; keep historical evidence offline.
        guard reading != nil || source != .unknown || observedAt != nil else { return }
        guard let index = status.battery.firstIndex(where: { $0.slot == slot }) else { return }
        let time = observedAt.flatMap(relative)
        let level = reading?.level.flatMap { (0...100).contains($0) ? $0 : nil }
        status.battery[index].percentage = DiagnosticReading(value: level, source: source, asOf: time)
        status.battery[index].charging = DiagnosticReading(value: reading?.isCharging, source: source, asOf: time)
        if level != nil || reading?.isCharging != nil { markData(source: source, at: observedAt) }
    }

    func receiveInformation(_ feature: FeatureState<DeviceInformation>, refresh: DeviceInformationRefreshState,
                            observedAt: TimeInterval? = nil) {
        switch refresh {
        case .idle: status.informationRefresh = .idle
        case .loading: status.informationRefresh = .loading
        case .succeeded: status.informationRefresh = .succeeded
        case .failed: status.informationRefresh = .failed
        case .cancelled: status.informationRefresh = .cancelled
        }
        if case .unsupported = feature { status.informationRefresh = .unsupported }
        guard case .ready(let info) = feature else { return } // refresh failure retains verified values
        let time = observedAt.flatMap(relative)
        let model = info.modelIdentifier
        // The frozen profile supplies the model allowlist; do not encode a device-advertised name.
        let knownModel = profile?.modelIdentifier
        let modelValue = model.value == knownModel ? knownModel : nil
        let modelSource: DiagnosticSource = model.source == .profileMetadata ? .profileMetadata : .remoteQuery
        if status.model.value != modelValue || time != nil {
            status.model = DiagnosticReading(value: modelValue, source: modelSource, asOf: time)
        }
        let firmware = Self.version(info.firmwareVersion.value)
        // Only actual queried firmware is evidence, never profile defaults.
        let firmwareValue = info.firmwareVersion.source == .remoteQuery && firmware != "unknown" ? firmware : nil
        if status.firmware.value != firmwareValue || time != nil {
            status.firmware = DiagnosticReading(value: firmwareValue, source: firmwareValue == nil ? .unknown : .remoteQuery, asOf: time)
        }
        if firmwareValue != nil { markData(source: .remoteQuery, at: observedAt) }
    }

    private func markData(source: DiagnosticSource, at time: TimeInterval?) {
        guard let time = time.flatMap(relative) else {
            // Known cached data with unavailable acquisition time is known data, not a fresh observation.
            if status.latestValidData.isUnknown {
                status.latestValidData = DiagnosticReading(value: "observed", source: source, asOf: nil)
            }
            return
        }
        if let latest = status.latestValidData.asOf, time < latest { return }
        status.latestValidData = DiagnosticReading(value: "observed", source: source, asOf: time)
    }

    /// Stage changes originate in a CommandReceipt; createdCurve and all free-form strings are excluded.
    func record(_ receipt: CommandReceipt, source: DiagnosticSource, sentAt: TimeInterval? = nil,
                acceptedAt: TimeInterval? = nil) {
        let stage: DiagnosticStage
        switch receipt.stage {
        case .accepted: stage = .accepted
        case .queued: stage = .queued
        case .sent: stage = .sent
        case .terminal: stage = .terminal
        }
        let code = receipt.errorCode.flatMap { DiagnosticResultCode(rawValue: $0.rawValue) }
            ?? DiagnosticResultCode.command(receipt.result)
        append(feature: DiagnosticFeature(receipt.feature), stage: stage, result: code, source: source,
               session: receipt.sessionID, request: receipt.requestID, sentAt: sentAt ?? receipt.sentAt,
               execution: receipt.executionResult.map { DiagnosticResultCode.command($0) },
               occurredAt: stage == .accepted ? acceptedAt : nil)
    }

    func record(_ state: SceneExecutionState) {
        let stage: DiagnosticStage
        let result: DiagnosticResultCode
        switch state.phase {
        case .idle: stage = .unknown; result = .unknown
        case .preflight: stage = .preflight; result = .pending
        case .running(let index):
            stage = state.steps.indices.contains(index) && state.steps[index].phase == .sent ? .sent : .queued
            result = .pending
        case .completed: stage = .terminal; result = .confirmed
        case .partial: stage = .terminal; result = .partial
        case .failed: stage = .terminal; result = .failed
        case .cancelled: stage = .terminal; result = .cancelled
        }
        append(feature: .scene, stage: stage,
               result: state.failure.flatMap { DiagnosticResultCode(rawValue: $0.rawValue) } ?? result,
               source: DiagnosticSource(entry: state.source), session: state.sessionID, request: state.requestID,
               execution: state.phase.isTerminal ? result : nil,
               completedCount: state.completedCount, totalCount: state.steps.count)
    }

    func append(feature: DiagnosticFeature, stage: DiagnosticStage, result: DiagnosticResultCode,
                source: DiagnosticSource, session: UUID? = nil, request: UUID? = nil,
                sentAt: TimeInterval? = nil, execution: DiagnosticResultCode? = nil,
                completedCount: Int? = nil, totalCount: Int? = nil, occurredAt: TimeInterval? = nil) {
        let prior = request.flatMap { id in entries.last(where: { $0.requestID == id && $0.sessionID == session }) }
        let historicalDevice = session.flatMap { id in entries.last(where: { $0.sessionID == id })?.deviceID }
        let sendTime = sentAt.flatMap(relative) ?? prior?.event.sentAt
        if let prior, prior.event.stage == stage, prior.event.resultCode == result,
           prior.event.executionResult == execution, prior.event.completedCount == completedCount,
           prior.event.totalCount == totalCount, prior.event.sentAt == sendTime { return }
        let event = DiagnosticEvent(relativeTime: relative(occurredAt ?? now()) ?? 0, deviceAlias: "unknown", sessionAlias: "unknown",
            requestAlias: "unknown", feature: feature, stage: stage, resultCode: result, source: source,
            sentAt: sendTime, executionResult: execution, completedCount: completedCount, totalCount: totalCount)
        if entries.count == Self.eventLimit { entries.removeFirst(); droppedEventCount += 1 }
        entries.append(Entry(deviceID: historicalDevice ?? deviceID, sessionID: session, requestID: request, event: event))
    }

    func snapshot() -> DiagnosticSnapshot {
        // Fresh ordinal aliases for this snapshot; maps live only while projecting the bounded ring.
        var devices: [UUID: String] = [:], sessions: [UUID: String] = [:], requests: [UUID: String] = [:]
        func alias(_ id: UUID?, prefix: String, map: inout [UUID: String]) -> String {
            guard let id else { return "unknown" }
            if let existing = map[id] { return existing }
            let value = "\(prefix)-\(map.count + 1)"; map[id] = value; return value
        }
        let events = entries.map { entry -> DiagnosticEvent in
            let e = entry.event
            return DiagnosticEvent(relativeTime: e.relativeTime,
                deviceAlias: alias(entry.deviceID, prefix: "device", map: &devices),
                sessionAlias: alias(entry.sessionID, prefix: "session", map: &sessions),
                requestAlias: alias(entry.requestID, prefix: "request", map: &requests),
                feature: e.feature, stage: e.stage, resultCode: e.resultCode, source: e.source,
                sentAt: e.sentAt, executionResult: e.executionResult,
                completedCount: e.completedCount, totalCount: e.totalCount)
        }
        return DiagnosticSnapshot(appVersion: appVersion, profile: profile?.rawValue ?? "unknown",
            macOS: osVersion, capturedAt: relative(now()) ?? 0,
            deviceAlias: alias(deviceID, prefix: "device", map: &devices),
            sessionAlias: alias(sessionID, prefix: "session", map: &sessions),
            status: status, events: events, droppedEventCount: droppedEventCount)
    }
}
