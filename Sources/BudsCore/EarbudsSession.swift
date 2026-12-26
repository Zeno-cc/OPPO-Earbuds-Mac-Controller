import Foundation

public typealias EarbudsBatteryState = BatteryState

public struct EarbudsPlacementState: Equatable, Sendable {
    public var left: BudsProtocol.BudPlacement?
    public var right: BudsProtocol.BudPlacement?

    public init(left: BudsProtocol.BudPlacement? = nil,
                right: BudsProtocol.BudPlacement? = nil) {
        self.left = left
        self.right = right
    }

    public subscript(slot: BudsProtocol.BatterySlot) -> BudsProtocol.BudPlacement? {
        get { slot == .left ? left : slot == .right ? right : nil }
        set {
            switch slot {
            case .left: left = newValue
            case .right: right = newValue
            case .enclosure: break
            }
        }
    }
}

public struct EarbudsState: Equatable, Sendable {
    public var battery = EarbudsBatteryState()
    public var batteryFeature: FeatureState<BatteryState> = .unknown
    public var batteryObservations: [BudsProtocol.BatterySlot: BatterySlotObservation] = [:]
    public var connectionGeneration: UInt64 = 0
    public var deviceInformationFeature: FeatureState<DeviceInformation> = .unknown
    public var deviceInformationRefresh: DeviceInformationRefreshState = .idle
    public var equalizerFeature: FeatureState<EQPreset> = .unknown
    public var customEqualizerFeature: FeatureState<[CustomEqualizer]> = .unknown
    public var unknownEqualizerMode: UInt8?
    public var unknownPlacementValues: [BudsProtocol.BatterySlot: UInt8] = [:]
    public var gameModeFeature: FeatureState<Bool> = .unknown
    public var placement = EarbudsPlacementState()
    public var mode: NoiseMode?
    public var ancLevel: ANCLevel?
    public var pendingMode: NoiseMode?
    public var pendingANCLevel: ANCLevel?
    public var pendingEqualizer: EQPreset?
    public var pendingGameMode: Bool?
    public var operations: [ControlFeature: FeatureOperation] = [:]
    public var soundRefresh: [ControlFeature: FeatureRefreshState] = [:]
    public var x4 = X4FeatureState()

    public init() {}
}

public final class EarbudsSession {
    public let sessionID = UUID()
    public let profile: BudsProtocol.Profile
    public private(set) var connectionState: SessionState = .idle
    public private(set) var intent: ConnectionIntent = .automatic
    public private(set) var state = EarbudsState()

    public var onStateChange: (() -> Void)?
    public var onActivity: (() -> Void)?
    public private(set) var writeLeaseID: UUID?
    private var observers: [UUID: (SessionObservation) -> Void] = [:]
    private var featureObservations: [ControlFeature: FeatureObservation] = [:]

    public var observation: SessionObservation {
        SessionObservation(sessionID: sessionID, connectionState: connectionState,
                           intent: intent, state: state, features: featureObservations)
    }

    public var observerCount: Int { observers.count }

    @discardableResult
    public func subscribe(_ observer: @escaping (SessionObservation) -> Void) -> UUID {
        let token = UUID()
        observers[token] = observer
        return token
    }

    public func unsubscribe(_ token: UUID) { observers.removeValue(forKey: token) }

    private func notifyStateChange() {
        onStateChange?()
        let snapshot = observation
        for observer in Array(observers.values) { observer(snapshot) }
    }

    private func record(_ feature: ControlFeature, value: FeatureObservationValue,
                        source: ObservationSource) {
        featureObservations[feature] = FeatureObservation(value: value, source: source,
            sessionID: sessionID, generation: connectionGeneration, observedAt: now())
    }

    /// A scene holds this across steps. Existing ordinary write entry points must obey it.
    public func acquireWriteLease(_ id: UUID) -> Bool {
        guard connectionState == .ready, writeLeaseID == nil,
              !state.operations.values.contains(where: { $0.phase.isPending }) else { return false }
        writeLeaseID = id
        notifyStateChange()
        return true
    }

    public func releaseWriteLease(_ id: UUID) {
        guard writeLeaseID == id else { return }
        writeLeaseID = nil
        notifyStateChange()
    }

    public func permitsWrite(leaseID: UUID? = nil) -> Bool {
        writeLeaseID == nil ? leaseID == nil : writeLeaseID == leaseID
    }

    @discardableResult
    public func cancelUnsent(requestID: UUID) -> [UInt64] {
        commands.cancelUnsent(requestID: requestID)
    }

    private let transport: any ControlTransport
    private let commands: CommandQueue
    private var receiveBuffer: [UInt8] = []
    private var initialSyncWorkItem: DispatchWorkItem?
    private let schedule: CommandQueue.Scheduler
    private let now: () -> TimeInterval
    private var nextOperationID: UInt64 = 0
    private var connectionGeneration: UInt64 = 0
    private var differentObservations: Set<ControlFeature> = []

    public init(profile: BudsProtocol.Profile, transport: any ControlTransport,
                initialState: EarbudsState = EarbudsState(),
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                scheduler: @escaping CommandQueue.Scheduler = CommandQueue.scheduleOnMain) {
        self.profile = profile
        self.transport = transport
        self.schedule = scheduler
        self.now = now
        self.commands = CommandQueue(transport: transport, scheduler: scheduler)
        self.state = initialState
        self.state.pendingMode = nil
        self.state.customEqualizerFeature = .unknown
        self.state.pendingANCLevel = nil
        self.state.pendingEqualizer = nil
        self.state.pendingGameMode = nil
        self.state.operations = [:]
        self.state.soundRefresh = [:]
        self.state.deviceInformationRefresh = .idle
        self.state.placement = EarbudsPlacementState()
        self.state.unknownPlacementValues = [:]
        self.state.batteryObservations = [:]
        self.state.connectionGeneration = connectionGeneration
        if !profile.capabilities.contains(.deviceInformation) {
            self.state.deviceInformationFeature = .unsupported
        }
        if !profile.capabilities.contains(.equalizer) {
            self.state.equalizerFeature = .unsupported
        }
        if !profile.capabilities.contains(.gameMode) {
            self.state.gameModeFeature = .unsupported
        }
        transport.eventHandler = { [weak self] event in self?.handle(event) }
    }

    public func open(intent: ConnectionIntent = .automatic) {
        self.intent = intent
        guard connectionState == .idle || isFailed else { return }
        connectionGeneration &+= 1
        state.connectionGeneration = connectionGeneration
        state.batteryObservations = [:]
        featureObservations = [:]
        connectionState = .openingControlChannel
        notifyStateChange()
        transport.open()
    }

    @discardableResult
    public func refreshCustomEqualizer(confirmingPendingWrite: Bool = false) -> Bool {
        guard connectionState == .ready, profile.supportsCustomEqualizer else { return false }
        let readbackID = confirmingPendingWrite ? state.operations[.equalizer]?.id : nil
        state.customEqualizerFeature = .loading
        notifyStateChange()
        commands.enqueueCustomEqualizerQuery(verification: confirmingPendingWrite) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let frame):
                if let curves = CustomEqualizer.decodeList(frame.payload) {
                    self.state.customEqualizerFeature = .ready(curves)
                    self.record(.equalizer, value: .customEqualizers(curves), source: .readback)
                    if let selected = curves.first(where: \.isSelected) {
                        self.state.equalizerFeature = .unknown
                        self.state.unknownEqualizerMode = selected.id
                    }
                    if confirmingPendingWrite, let operation = self.state.operations[.equalizer] {
                        let matches: Bool
                        switch operation.target {
                        case .customEqualizer(let target):
                            matches = curves.contains { $0.id == target.id && $0.isSelected && $0.hasSameContent(as: target) }
                        case .customEQManagement(let action, let target, let previousIDs):
                            switch action {
                            case .create: matches = curves.contains { !previousIDs.contains($0.id) && $0.hasSameContent(as: target) }
                            case .update: matches = curves.contains { $0.id == target.id && $0.isSelected && $0.hasSameContent(as: target) }
                            case .delete: matches = !curves.contains { $0.id == target.id }
                            }
                        default: matches = false
                        }
                        self.observe(.equalizer, matches: matches, readbackID: readbackID, isReadback: true)
                    }
                } else {
                    self.state.customEqualizerFeature = .failed(L10n.t("暂不支持这份自定义曲线数据"))
                }
            case .failure(.cancelled): self.state.customEqualizerFeature = .unknown
            case .failure: self.state.customEqualizerFeature = .failed(L10n.t("读取自定义曲线失败"))
            }
            self.notifyStateChange()
        }
        return true
    }

    @discardableResult
    public func set(customEqualizer baseline: CustomEqualizer, gains: [Int8],
                    requestID: UUID? = nil, leaseID: UUID? = nil) -> Bool {
        guard customEqualizerRejection(baseline, gains: gains, leaseID: leaseID) == nil,
              let target = baseline.replacingGains(gains) else { return false }
        let id = beginOperation(.equalizer, target: .customEqualizer(target), requestID: requestID)
        return acceptDispatch(.equalizer, id: id, accepted: commands.setCustomEqualizer(
            target, requestID: requestID, enqueued: enqueueHandler(.equalizer, id: id),
            dispatched: dispatchHandler(.equalizer, id: id)))
    }

    public func customEqualizerRejection(_ baseline: CustomEqualizer, gains: [Int8],
                                         leaseID: UUID? = nil) -> String? {
        guard permitsWrite(leaseID: leaseID) else { return L10n.t("另一项设置正在执行，请稍候") }
        guard connectionState == .ready else { return L10n.t("控制连接未就绪，请等待连接完成") }
        guard profile.supportsCustomEqualizer else { return L10n.t("当前型号不支持自定义 EQ 写入") }
        guard state.operations[.equalizer]?.phase.isPending != true else {
            return L10n.t("上一项 EQ 操作尚未结束，请稍候")
        }
        guard case .ready(let curves) = state.customEqualizerFeature, curves.contains(baseline) else {
            return L10n.t("耳机曲线已变化或尚未读完，请重新读取并核对草稿")
        }
        guard let target = baseline.replacingGains(gains) else {
            return L10n.t("需要 10 个频段，每段必须在 −6～+6 dB 内")
        }
        guard target.writePayload != nil else {
            let format = baseline.prefix.map { String(format: "%02X", $0) }.joined(separator: " ")
            return "当前曲线格式尚未验证写入（前缀 \(format)），已阻止发送"
        }
        return nil
    }

    /// Mutations are confirmed against a fresh full list, including device-assigned IDs.
    @discardableResult
    public func manageCustomEqualizer(_ action: CustomEQAction, baseline: CustomEqualizer?,
                                      target: CustomEqualizer, requestID: UUID? = nil,
                                      leaseID: UUID? = nil) -> Bool {
        guard permitsWrite(leaseID: leaseID), connectionState == .ready, profile.supportsCustomEqualizer,
              state.operations[.equalizer]?.phase.isPending != true,
              case .ready(let curves) = state.customEqualizerFeature,
              target.payload(for: action) != nil else { return false }
        if action == .create {
            guard baseline == nil, target.id == 0 else { return false }
        } else {
            guard let baseline, curves.contains(baseline), target.id == baseline.id else { return false }
        }
        let id = beginOperation(.equalizer, target: .customEQManagement(action, target, Set(curves.map(\.id))), requestID: requestID)
        return acceptDispatch(.equalizer, id: id, accepted: commands.setCustomEqualizer(
            target, action: action, requestID: requestID, enqueued: enqueueHandler(.equalizer, id: id), dispatched: dispatchHandler(.equalizer, id: id)))
    }

    public func close(intent: ConnectionIntent = .disconnectedByUser) {
        state.customEqualizerFeature = .unknown
        self.intent = intent
        writeLeaseID = nil
        featureObservations = [:]
        connectionState = .disconnecting
        state.placement = EarbudsPlacementState()
        state.unknownPlacementValues = [:]
        state.batteryObservations = [:]
        notifyStateChange()
        initialSyncWorkItem?.cancel()
        initialSyncWorkItem = nil
        cancelOperations()
        commands.cancelAll()
        transport.close()
        receiveBuffer.removeAll()
        connectionState = .idle
        notifyStateChange()
    }

    @discardableResult
    public func set(mode: NoiseMode, rememberedLevel: ANCLevel? = nil,
                    requestID: UUID? = nil, leaseID: UUID? = nil) -> Bool {
        guard permitsWrite(leaseID: leaseID), connectionState == .ready, profile.capabilities.contains(.noiseControl)
        else { return false }
        guard state.operations[.noise]?.phase.isPending != true else { return false }
        let level = profile == .t500Pro && mode == .noiseCancellation ? rememberedLevel : nil
        state.pendingMode = mode
        state.pendingANCLevel = level
        let id = beginOperation(.noise, target: .noise(mode, level), requestID: requestID)
        return acceptDispatch(.noise, id: id, accepted: commands.setNoiseMode(
            mode, level: level, profile: profile, requestID: requestID, enqueued: enqueueHandler(.noise, id: id), dispatched: dispatchHandler(.noise, id: id)))
    }

    @discardableResult
    public func set(ancLevel: ANCLevel, requestID: UUID? = nil, leaseID: UUID? = nil) -> Bool {
        guard permitsWrite(leaseID: leaseID), connectionState == .ready, profile.capabilities.contains(.ancLevels),
              state.operations[.noise]?.phase.isPending != true
        else { return false }
        state.pendingMode = .noiseCancellation
        state.pendingANCLevel = ancLevel
        let id = beginOperation(.noise, target: .noise(.noiseCancellation, ancLevel), requestID: requestID)
        return acceptDispatch(.noise, id: id, accepted: commands.setNoiseMode(
            .noiseCancellation, level: ancLevel, profile: profile, requestID: requestID, enqueued: enqueueHandler(.noise, id: id),
            dispatched: dispatchHandler(.noise, id: id)))
    }

    @discardableResult
    public func set(equalizer preset: EQPreset, requestID: UUID? = nil, leaseID: UUID? = nil) -> Bool {
        guard permitsWrite(leaseID: leaseID), connectionState == .ready, profile.capabilities.contains(.equalizer),
              state.operations[.equalizer]?.phase.isPending != true
        else { return false }
        state.pendingEqualizer = preset
        let id = beginOperation(.equalizer, target: .equalizer(preset), requestID: requestID)
        return acceptDispatch(.equalizer, id: id, accepted: commands.setEqualizer(
            preset, profile: profile, requestID: requestID, enqueued: enqueueHandler(.equalizer, id: id), dispatched: dispatchHandler(.equalizer, id: id)))
    }

    @discardableResult
    public func set(gameMode enabled: Bool, requestID: UUID? = nil, leaseID: UUID? = nil) -> Bool {
        guard permitsWrite(leaseID: leaseID), connectionState == .ready, profile.capabilities.contains(.gameMode),
              state.operations[.gameMode]?.phase.isPending != true
        else { return false }
        state.pendingGameMode = enabled
        let id = beginOperation(.gameMode, target: .gameMode(enabled), requestID: requestID)
        return acceptDispatch(.gameMode, id: id, accepted: commands.setGameMode(
            enabled, profile: profile, requestID: requestID, enqueued: enqueueHandler(.gameMode, id: id), dispatched: dispatchHandler(.gameMode, id: id)))
    }

    private func beginOperation(_ feature: ControlFeature, target: OperationTarget, requestID: UUID?) -> UInt64 {
        nextOperationID &+= 1
        let id = nextOperationID
        differentObservations.remove(feature)
        state.operations[feature] = FeatureOperation(
            requestID: requestID, id: id, generation: connectionGeneration, target: target, phase: .queued)
        return id
    }

    private func enqueueHandler(_ feature: ControlFeature, id: UInt64) -> (UInt64) -> Void {
        { [weak self] queuedID in
            guard let self, self.state.operations[feature]?.id == id else { return }
            self.state.operations[feature]?.queuedCommandID = queuedID
            self.notifyStateChange()
        }
    }

    private func acceptDispatch(_ feature: ControlFeature, id: UInt64, accepted: Bool) -> Bool {
        if !accepted { finishOperation(feature, id: id, phase: .sendFailed) }
        return accepted
    }

    private func dispatchHandler(_ feature: ControlFeature, id: UInt64) -> (WriteDispatchResult) -> Void {
        { [weak self] result in
            guard let self, self.state.operations[feature]?.id == id,
                  self.state.operations[feature]?.phase == .queued else { return }
            switch result {
            case .sent:
                let sentAt = self.now()
                self.state.operations[feature]?.phase = .sent
                self.state.operations[feature]?.sentAt = sentAt
                self.state.operations[feature]?.deadline = sentAt + 3
                self.schedule(3) { [weak self] in
                    guard let self, self.state.operations[feature]?.id == id,
                          self.state.operations[feature]?.phase == .sent else { return }
                    self.finishOperation(feature, id: id,
                        phase: self.differentObservations.contains(feature) ? .differentState : .timedOut)
                }
                if feature == .noise, self.profile == .encoX4 {
                    _ = self.queryNoiseMode()
                }
                if feature == .equalizer {
                    switch self.state.operations[feature]?.target {
                    case .customEqualizer, .customEQManagement:
                        self.state.equalizerFeature = .unknown
                        self.state.unknownEqualizerMode = nil
                        _ = self.refreshCustomEqualizer(confirmingPendingWrite: true)
                    default:
                        _ = self.queryEqualizer(confirmingPendingWrite: true)
                    }
                }
                if feature == .gameMode { _ = self.queryGameMode(confirmingPendingWrite: true) }
                self.notifyStateChange()
            case .failed: self.finishOperation(feature, id: id, phase: .sendFailed)
            case .cancelled: self.finishOperation(feature, id: id, phase: .cancelled)
            }
        }
    }

    private func finishOperation(_ feature: ControlFeature, id: UInt64, phase: OperationPhase) {
        guard state.operations[feature]?.id == id,
              state.operations[feature]?.phase.isPending == true else { return }
        state.operations[feature]?.phase = phase
        switch feature {
        case .noise: state.pendingMode = nil; state.pendingANCLevel = nil
        case .equalizer: state.pendingEqualizer = nil
        case .gameMode: state.pendingGameMode = nil
        }
        notifyStateChange()
    }

    private func cancelOperations() {
        for (feature, operation) in state.operations where operation.phase.isPending {
            finishOperation(feature, id: operation.id, phase: .cancelled)
        }
    }

    private func observe(_ feature: ControlFeature, matches: Bool,
                         readbackID: UInt64? = nil, isReadback: Bool = false) {
        guard let operation = state.operations[feature], operation.phase == .sent else { return }
        if isReadback, operation.id != readbackID { return }
        if matches { finishOperation(feature, id: operation.id, phase: .confirmed) }
        else { differentObservations.insert(feature) }
    }

    @discardableResult
    public func enqueueQuery(_ command: PendingCommand,
                             decodeResponse: @escaping (BudsProtocol.Frame)
                                 -> [BudsProtocol.Update] = { _ in [] },
                             completion: @escaping CommandQueue.Completion) -> Bool {
        guard connectionState == .ready else { return false }
        commands.enqueue(command) { [weak self] result in
            if case .success(let frame) = result {
                self?.apply(decodeResponse(frame))
            }
            completion(result)
        }
        return true
    }

    @discardableResult
    public func retryBatterySync() -> Bool {
        guard connectionState == .ready,
              profile.capabilities.contains(.activeBatteryQuery)
        else { return false }
        let interruptedInitialSync = initialSyncWorkItem != nil
        initialSyncWorkItem?.cancel()
        initialSyncWorkItem = nil
        let enqueued = queryBattery()
        if interruptedInitialSync,
           profile.initialSyncPlan.contains(.deviceInformation) {
            _ = queryDeviceInformation()
        }
        if interruptedInitialSync, profile.initialSyncPlan.contains(.equalizer) {
            _ = queryEqualizer()
        }
        if interruptedInitialSync, profile.initialSyncPlan.contains(.gameMode) {
            _ = queryGameMode()
        }
        return enqueued
    }

    @discardableResult
    public func retryDeviceInformationSync() -> Bool {
        guard connectionState == .ready,
              profile.capabilities.contains(.deviceInformation)
        else { return false }
        let interruptedInitialSync = initialSyncWorkItem != nil
        initialSyncWorkItem?.cancel()
        initialSyncWorkItem = nil
        if interruptedInitialSync,
           profile.initialSyncPlan.contains(.battery) {
            _ = queryBattery()
        }
        let enqueued = queryDeviceInformation()
        if interruptedInitialSync, profile.initialSyncPlan.contains(.equalizer) {
            _ = queryEqualizer()
        }
        if interruptedInitialSync, profile.initialSyncPlan.contains(.gameMode) {
            _ = queryGameMode()
        }
        return enqueued
    }

    /// Refreshes both user-facing sound settings. If the initial sync is about to run,
    /// leave it intact instead of adding duplicate requests to the serial queue.
    @discardableResult
    public func refreshSoundFeatures() -> Bool {
        guard connectionState == .ready else { return false }
        if initialSyncWorkItem != nil { return true }
        let equalizerQueued = queryEqualizer()
        let gameModeQueued = queryGameMode()
        return equalizerQueued || gameModeQueued
    }

    private var isFailed: Bool {
        if case .failed = connectionState { return true }
        return false
    }

    private func handle(_ event: ControlTransportEvent) {
        switch event {
        case .opened:
            guard connectionState == .openingControlChannel else { return }
            connectionState = .handshaking
            notifyStateChange()
            if commands.sendHello() {
                connectionState = .ready
                scheduleInitialSync()
            } else {
                connectionState = .failed(.handshakeFailed)
            }
            notifyStateChange()

        case .bytes(let chunk):
            guard connectionState == .ready else { return }
            onActivity?()
            receiveBuffer.append(contentsOf: chunk)
            for frame in BudsProtocol.drainFrames(from: &receiveBuffer) {
                commands.receive(frame)
                // Official RequestCommandManager 0x0506: unsolicited full custom-EQ list.
                if profile.supportsCustomEqualizer, frame.opcode == 0x0605,
                   let curves = CustomEqualizer.decodeList([0] + frame.payload) {
                    state.customEqualizerFeature = .ready(curves)
                    record(.equalizer, value: .customEqualizers(curves), source: .report)
                    notifyStateChange()
                }
                if profile == .encoX4 {
                    applyX4Unsolicited(frame)
                }
                apply(BudsProtocol.interpret(frame, profile: profile))
            }

        case .closed:
            writeLeaseID = nil
            featureObservations = [:]
            state.customEqualizerFeature = .unknown
            state.x4.leftInEar = false
            state.x4.rightInEar = false
            state.x4.isFindingEarbuds = false
            state.x4.fitTest = .idle
            if state.x4.spineCalibration == .calibrating {
                state.x4.spineCalibration = .unknown
            }
            connectionState = .idle
            state.placement = EarbudsPlacementState()
            state.unknownPlacementValues = [:]
            state.batteryObservations = [:]
            cancelOperations()
            initialSyncWorkItem?.cancel()
            initialSyncWorkItem = nil
            commands.cancelAll()
            receiveBuffer.removeAll()
            connectionState = .idle
            notifyStateChange()

        case .failed(let error):
            writeLeaseID = nil
            featureObservations = [:]
            state.customEqualizerFeature = .unknown
            connectionState = .failed(.transport(error))
            state.placement = EarbudsPlacementState()
            state.unknownPlacementValues = [:]
            state.batteryObservations = [:]
            cancelOperations()
            initialSyncWorkItem?.cancel()
            initialSyncWorkItem = nil
            commands.cancelAll()
            transport.close()
            receiveBuffer.removeAll()
            connectionState = .failed(.transport(error))
            notifyStateChange()
        }
    }

    private func apply(
        _ updates: [BudsProtocol.Update],
        readbackID: UInt64? = nil,
        isReadback: Bool = false
    ) {
        guard !updates.isEmpty else { return }
        var receivedBattery = false
        for update in updates {
            switch update {
            case .noiseMode(let mode):
                state.mode = mode
            case .ancLevel(let level):
                state.ancLevel = level
            case .battery(let slot, let reading):
                receivedBattery = true
                switch slot {
                case .left:
                    state.battery.left = reading
                case .right:
                    state.battery.right = reading
                case .enclosure:
                    state.battery.enclosure = reading
                }
                state.batteryObservations[slot] = BatterySlotObservation(
                    reading: reading, generation: connectionGeneration, observedAt: now())
            case .placement(let slot, let placement):
                state.unknownPlacementValues.removeValue(forKey: slot)
                let changed = state.placement[slot] != placement
                state.placement[slot] = placement
                if changed, placement == .inCase {
                    switch slot {
                    case .left:
                        // Preserve an explicit charging reading that arrived just before
                        // the placement report. Otherwise clear the stale out-of-case value.
                        if state.battery.left?.isCharging != true {
                            state.battery.left = nil
                        }
                    case .right:
                        if state.battery.right?.isCharging != true {
                            state.battery.right = nil
                        }
                    case .enclosure: break
                    }
                }
            case .unknownPlacement(let slot, let value):
                state.placement[slot] = nil
                state.unknownPlacementValues[slot] = value
            case .unknownEqualizer(let value):
                record(.equalizer, value: .unknownEqualizer(value), source: isReadback ? .readback : .report)
                state.unknownEqualizerMode = value
                state.equalizerFeature = .unknown
                if case .ready(let curves) = state.customEqualizerFeature {
                    let selectedCurves = curves.map { $0.selecting($0.id == value) }
                    state.customEqualizerFeature = .ready(selectedCurves)
                    if selectedCurves.contains(where: { $0.id == value }) {
                        record(.equalizer, value: .customEqualizers(selectedCurves),
                               source: isReadback ? .readback : .report)
                    }
                }
                observe(.equalizer, matches: false,
                        readbackID: readbackID, isReadback: isReadback)
            case .deviceInformation(let information):
                state.deviceInformationFeature = .ready(information)
            case .equalizer(let preset):
                record(.equalizer, value: .equalizer(preset), source: isReadback ? .readback : .report)
                state.unknownEqualizerMode = nil
                state.equalizerFeature = .ready(preset)
                if case .ready(let curves) = state.customEqualizerFeature {
                    state.customEqualizerFeature = .ready(curves.map { $0.selecting(false) })
                }
                observe(.equalizer, matches: state.pendingEqualizer == preset,
                        readbackID: readbackID, isReadback: isReadback)
            case .gameMode(let enabled):
                record(.gameMode, value: .gameMode(enabled), source: isReadback ? .readback : .report)
                state.gameModeFeature = .ready(enabled)
                observe(.gameMode, matches: state.pendingGameMode == enabled,
                        readbackID: readbackID, isReadback: isReadback)
            }
        }
        if receivedBattery {
            state.batteryFeature = .ready(state.battery)
        }
        let noiseModes = updates.compactMap { update -> NoiseMode? in
            if case .noiseMode(let mode) = update { return mode }; return nil
        }
        let levels = updates.compactMap { update -> ANCLevel? in
            if case .ancLevel(let level) = update { return level }; return nil
        }
        if let mode = noiseModes.last {
            record(.noise, value: .noise(mode, levels.last), source: isReadback ? .readback : .report)
            observe(.noise, matches: noiseModes.contains(where: { $0 == state.pendingMode })
                && (state.pendingANCLevel == nil || levels.contains(where: { $0 == state.pendingANCLevel })))
        }
        notifyStateChange()
    }

    private func scheduleInitialSync() {
        let plan = profile.initialSyncPlan
        guard !plan.isEmpty else { return }
        if plan.contains(.battery) { state.batteryFeature = .loading }
        if plan.contains(.deviceInformation) {
            switch state.deviceInformationFeature {
            case .ready:
                // Keep the last verified version visible while the control channel refreshes it.
                break
            default:
                state.deviceInformationFeature = .loading
            }
        }
        if plan.contains(.equalizer), case .ready = state.equalizerFeature {
            // Keep the last confirmed preset visible while it refreshes.
        } else if plan.contains(.equalizer) {
            state.equalizerFeature = .loading
        }
        if plan.contains(.gameMode), case .ready = state.gameModeFeature {
            // Keep the last confirmed switch state visible while it refreshes.
        } else if plan.contains(.gameMode) {
            state.gameModeFeature = .loading
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.connectionState == .ready else { return }
            self.initialSyncWorkItem = nil
            if plan.contains(.eventSubscription) { self.subscribeStatusEvents() }
            if plan.contains(.noiseMode) { self.queryNoiseMode() }
            if plan.contains(.battery) { self.queryBattery() }
            if plan.contains(.deviceInformation) { self.queryDeviceInformation() }
            if plan.contains(.equalizer) { self.queryEqualizer() }
            if plan.contains(.gameMode) { self.queryGameMode() }
            if self.profile == .encoX4 { self.refreshX4Features() }
        }
        initialSyncWorkItem = work
        schedule(0.2) { work.perform() }
    }

    @discardableResult
    private func subscribeStatusEvents() -> Bool {
        commands.enqueueEventSubscription(completion: { _ in })
    }

    @discardableResult
    private func queryNoiseMode() -> Bool {
        commands.enqueueNoiseModeQuery(
            profile: profile,
            completion: { [weak self] result in
                guard let self else { return }
                if case .success(let frame) = result {
                    let updates = BudsProtocol.interpretNoiseModeResponse(frame, profile: self.profile)
                    if !updates.isEmpty {
                        self.apply(updates)
                    }
                }
            })
    }

    // MARK: - Enco X4 extended features

    public func refreshX4Features() {
        guard connectionState == .ready, profile == .encoX4 else { return }
        queryX4WearState()
        queryX4SpatialAudio()
        queryX4BassWave()
        queryX4GameSound()
        queryX4PromptVolume()
        queryX4Codec()
        queryX4FeatureFlags()
        queryX4NoiseCycle()
        queryX4SpineCalibrationStatus()
        queryX4ConnectedDevices()
        queryX4TouchGestures()
        queryX4GoldenSound()
    }

    @discardableResult
    public func set(adaptiveLevel: AdaptiveANCLevel) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        state.x4.adaptiveLevel = adaptiveLevel
        state.mode = .noiseCancellation
        state.ancLevel = nil
        notifyStateChange()
        return commands.enqueueX4Write({ $0.encodeSetAdaptiveANC(adaptiveLevel) }) { [weak self] result in
            if result == .sent { _ = self?.queryNoiseMode() }
        }
    }

    @discardableResult
    public func set(spatialAudio mode: SpatialAudioMode) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        state.x4.spatialAudio = mode
        notifyStateChange()
        return commands.enqueueX4Write({ $0.encodeSetSpatialAudio(mode) }) { [weak self] result in
            if result == .sent { self?.queryX4SpatialAudio() }
        }
    }

    @discardableResult
    public func set(bassWaveCurrent value: Int8) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        var current = state.x4.bassWave ?? BassWaveState()
        current.current = min(max(value, current.min), current.max)
        state.x4.bassWave = current
        notifyStateChange()
        return commands.enqueueX4Write({ $0.encodeSetBassWave(current) }) { [weak self] result in
            if result == .sent { self?.queryX4BassWave() }
        }
    }

    @discardableResult
    public func set(gameSoundEnabled enabled: Bool) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        state.x4.gameSoundEnabled = enabled
        notifyStateChange()
        return commands.enqueueX4Write({ $0.encodeSetGameSound(enabled: enabled) }) { [weak self] result in
            if result == .sent { self?.queryX4GameSound() }
        }
    }

    @discardableResult
    public func set(promptVolume volume: Int) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        let clamped = min(max(volume, 1), 10)
        state.x4.promptVolume = clamped
        notifyStateChange()
        return commands.enqueueX4Write({ $0.encodeSetPromptVolume(clamped) }) { [weak self] result in
            if result == .sent { self?.queryX4PromptVolume() }
        }
    }

    @discardableResult
    public func set(featureFlag flag: X4FeatureFlag, enabled: Bool) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        applyX4FeatureFlag(flag, enabled: enabled)
        notifyStateChange()
        return commands.enqueueX4Write({ $0.encodeSetFeatureFlag(flag, enabled: enabled) }) { [weak self] result in
            if result == .sent { self?.queryX4FeatureFlags() }
        }
    }

    @discardableResult
    public func set(findEarbuds enabled: Bool) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        // Hearing protection: never start ringing while either earbud is worn in-ear.
        if enabled, state.x4.isAnyEarbudInEar { return false }
        state.x4.isFindingEarbuds = enabled
        notifyStateChange()
        if enabled {
            schedule(50) { [weak self] in
                guard let self, self.state.x4.isFindingEarbuds else { return }
                self.state.x4.isFindingEarbuds = false
                self.notifyStateChange()
            }
        }
        return commands.enqueueX4Write({ $0.encodeFindEarbuds(enabled: enabled) })
    }

    @discardableResult
    public func startFitTest() -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        state.x4.fitTest = .running
        notifyStateChange()
        schedule(15) { [weak self] in
            guard let self, self.state.x4.fitTest == .running else { return }
            self.state.x4.fitTest = .idle
            self.notifyStateChange()
        }
        return commands.enqueueX4Write({ $0.encodeFitTest(enabled: true) })
    }

    @discardableResult
    public func startSpineCalibration() -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        state.x4.spineCalibration = .calibrating
        notifyStateChange()
        schedule(20) { [weak self] in
            guard let self, self.state.x4.spineCalibration == .calibrating else { return }
            _ = self.cancelSpineCalibration()
        }
        return commands.enqueueX4Write({ $0.encodeSpineCalibration(start: true) })
    }

    @discardableResult
    public func cancelSpineCalibration() -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        if state.x4.spineCalibration == .calibrating {
            state.x4.spineCalibration = .unknown
            notifyStateChange()
        }
        return commands.enqueueX4Write({ $0.encodeSpineCalibration(start: false) }) { [weak self] result in
            if result == .sent { self?.queryX4SpineCalibrationStatus() }
        }
    }

    @discardableResult
    public func refreshSpineHistory() -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        let start = Calendar.current.startOfDay(for: Date().addingTimeInterval(-6 * 86400))
        let startUnix = UInt32(max(0, start.timeIntervalSince1970))
        return commands.enqueueX4Write({ $0.encodeSpineHistoryQuery(startUnix: startUnix, endUnix: 0) })
    }

    @discardableResult
    public func set(touchGesture gesture: X4TouchGesture) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        if let idx = state.x4.touchGestures.firstIndex(where: { $0.id == gesture.id }) {
            state.x4.touchGestures[idx] = gesture
            notifyStateChange()
        }
        return commands.enqueueX4Write({ $0.encodeSetTouchGesture(gesture) }) { [weak self] result in
            if result == .sent { self?.queryX4TouchGestures() }
        }
    }

    @discardableResult
    public func operateMultiConnect(_ op: X4MultiConnectOp, addressDisplay: [UInt8]) -> Bool {
        guard connectionState == .ready, profile == .encoX4, addressDisplay.count == 6 else { return false }
        return commands.enqueueX4Write({ $0.encodeMultiConnectOperation(op, addressDisplay: addressDisplay) }) { [weak self] result in
            if result == .sent {
                self?.schedule(1.2) { [weak self] in self?.queryX4ConnectedDevices() }
            }
        }
    }

    public func refreshConnectedDevices() {
        guard connectionState == .ready, profile == .encoX4 else { return }
        queryX4ConnectedDevices()
    }

    @discardableResult
    public func set(noiseCycleMask mask: NoiseCycleMask) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        guard mask.rawValue != 0 else { return false }
        state.x4.noiseCycleMask = mask
        notifyStateChange()
        _ = commands.enqueueX4Write({ $0.encodeSetNoiseCycle(mask, side: 0x03) })
        return commands.enqueueX4Write({ $0.encodeSetNoiseCycle(mask, side: 0x04) }) { [weak self] result in
            if result == .sent { self?.queryX4NoiseCycle() }
        }
    }

    @discardableResult
    public func set(x4Equalizer preset: X4EQPreset) -> Bool {
        guard connectionState == .ready, profile == .encoX4 else { return false }
        state.x4.x4EqualizerPreset = preset
        notifyStateChange()
        return commands.enqueueX4Write({ $0.encodeSetX4Equalizer(preset) }) { [weak self] result in
            if result == .sent { _ = self?.queryEqualizer() }
        }
    }

    private func applyX4Unsolicited(_ frame: BudsProtocol.Frame) {
        var changed = false
        if let wear = X4Protocol.decodeWearInEar(frame) {
            if let left = wear.left { state.x4.leftInEar = left }
            if let right = wear.right { state.x4.rightInEar = right }
            changed = true
            if state.x4.isFindingEarbuds && state.x4.isAnyEarbudInEar {
                _ = set(findEarbuds: false)
            }
        }
        if let spatial = X4Protocol.decodeSpatialAudio(frame) {
            state.x4.spatialAudio = spatial
            changed = true
        }
        if let bass = X4Protocol.decodeBassWave(frame) {
            state.x4.bassWave = bass
            changed = true
        }
        if let fit = X4Protocol.decodeFitTestEvent(frame) {
            state.x4.fitTest = .result(left: fit.left, right: fit.right)
            changed = true
        }
        if let calResult = X4Protocol.decodeSpineCalibrationResult(frame) {
            state.x4.spineCalibration = calResult
            changed = true
            queryX4SpineCalibrationStatus()
        }
        if let buckets = X4Protocol.decodeSpineHistoryBuckets(frame) {
            let normal = buckets.reduce(0) { $0 + Int($1.normalSeconds) } / 60
            let mild = buckets.reduce(0) { $0 + Int($1.mildSeconds) } / 60
            let severe = buckets.reduce(0) { $0 + Int($1.severeSeconds) } / 60
            state.x4.spineHistory = SpineHistorySummary(normalMinutes: normal, mildMinutes: mild, severeMinutes: severe)
            changed = true
        }
        if let devices = X4Protocol.decodeSourceDevices(frame) {
            state.x4.sourceDevices = devices
            changed = true
        }
        if let adaptive = X4Protocol.decodeAdaptiveANCLevel(from: frame) {
            state.x4.adaptiveLevel = adaptive
            changed = true
        } else if frame.opcode == BudsProtocol.opcodeStatusReport,
                  frame.payload.count >= 5,
                  frame.payload[0] == 0x03, frame.payload[1] == 0x01, frame.payload[2] == 0x01
        {
            if state.x4.adaptiveLevel != nil {
                state.x4.adaptiveLevel = nil
                changed = true
            }
        }
        if frame.opcode == BudsProtocol.opcodeEqualizerReport, frame.payload.count == 1,
           let preset = X4EQPreset(rawValue: frame.payload[0])
        {
            state.x4.x4EqualizerPreset = preset
            changed = true
        }
        if frame.opcode == X4Protocol.opcodeFeatureNotification {
            let flags = X4Protocol.decodeFeatureFlags(frame)
            for (flag, enabled) in flags {
                applyX4FeatureFlag(flag, enabled: enabled)
                changed = true
            }
        }
        if changed { notifyStateChange() }
    }

    private func applyX4FeatureFlag(_ flag: X4FeatureFlag, enabled: Bool) {
        switch flag {
        case .wearDetection: state.x4.wearDetection = enabled
        case .goldenSound: state.x4.goldenSoundEnabled = enabled
        case .dualConnection: state.x4.dualConnection = enabled
        case .bassWave: state.x4.bassWaveEnabled = enabled
        case .spineMonitoring: state.x4.spineMonitoring = enabled
        case .spineFatigueReminder: state.x4.spineFatigueReminder = enabled
        case .spineExerciseReminder: state.x4.spineExerciseReminder = enabled
        case .gameModeMaster: break
        case .sleepDetection: state.x4.sleepDetection = enabled
        case .headMotion: state.x4.headMotion = enabled
        case .spineReminderTone: state.x4.spineReminderTone = enabled
        case .windNoiseReduction: state.x4.windNoiseReduction = enabled
        }
    }

    private func queryX4WearState() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeWearStateQuery() },
            expectedOpcode: X4Protocol.opcodeWearStateResponse,
            coalescingKey: 0x0901
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let wear = X4Protocol.decodeWearInEar(frame) else { return }
            if let left = wear.left { self.state.x4.leftInEar = left }
            if let right = wear.right { self.state.x4.rightInEar = right }
            if self.state.x4.isFindingEarbuds && self.state.x4.isAnyEarbudInEar {
                _ = self.set(findEarbuds: false)
            }
            self.notifyStateChange()
        }
    }

    private func queryX4SpatialAudio() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeSpatialAudioQuery() },
            expectedOpcode: X4Protocol.opcodeSpatialResponse,
            coalescingKey: 0x2a01
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let mode = X4Protocol.decodeSpatialAudio(frame) else { return }
            self.state.x4.spatialAudio = mode
            self.notifyStateChange()
        }
    }

    private func queryX4BassWave() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeBassWaveQuery() },
            expectedOpcode: X4Protocol.opcodeBassResponse,
            coalescingKey: 0x2401
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let bass = X4Protocol.decodeBassWave(frame) else { return }
            self.state.x4.bassWave = bass
            self.notifyStateChange()
        }
    }

    private func queryX4GameSound() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeGameSoundQuery() },
            expectedOpcode: X4Protocol.opcodeGameSoundResponse,
            coalescingKey: 0x2b01
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let enabled = X4Protocol.decodeGameSound(frame) else { return }
            self.state.x4.gameSoundEnabled = enabled
            self.notifyStateChange()
        }
    }

    private func queryX4PromptVolume() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodePromptVolumeQuery() },
            expectedOpcode: X4Protocol.opcodePromptVolumeResponse,
            coalescingKey: 0x3001
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let volume = X4Protocol.decodePromptVolume(frame) else { return }
            self.state.x4.promptVolume = volume
            self.notifyStateChange()
        }
    }

    private func queryX4Codec() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeCodecQuery() },
            expectedOpcode: X4Protocol.opcodeCodecResponse,
            coalescingKey: 0x1401
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let codec = X4Protocol.decodeCodec(frame) else { return }
            self.state.x4.codec = codec
            self.notifyStateChange()
        }
    }

    private func queryX4FeatureFlags() {
        let flags: [X4FeatureFlag] = [
            .wearDetection, .goldenSound, .dualConnection, .bassWave, .sleepDetection, .headMotion,
            .windNoiseReduction, .spineMonitoring, .spineFatigueReminder,
            .spineExerciseReminder, .spineReminderTone,
        ]
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeFeatureFlagsQuery(flags) },
            expectedOpcode: BudsProtocol.opcodeGameModeResponse,
            coalescingKey: 0x0d02
        ) { [weak self] result in
            guard let self, case .success(let frame) = result else { return }
            let decoded = X4Protocol.decodeFeatureFlags(frame)
            guard !decoded.isEmpty else { return }
            for (flag, enabled) in decoded {
                self.applyX4FeatureFlag(flag, enabled: enabled)
            }
            self.notifyStateChange()
        }
    }

    private func queryX4SpineCalibrationStatus() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeSpineCalibrationStatusQuery() },
            expectedOpcode: X4Protocol.opcodeSpineCalibrationResponse,
            coalescingKey: 0x2901
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let status = X4Protocol.decodeSpineCalibrationStatus(frame) else { return }
            if self.state.x4.spineCalibration != .calibrating {
                self.state.x4.spineCalibration = status
                self.notifyStateChange()
            }
        }
    }

    private func queryX4ConnectedDevices() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeConnectedDevicesQuery() },
            expectedOpcode: X4Protocol.opcodeConnectedDevicesResponse,
            coalescingKey: 0x1201
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let devices = X4Protocol.decodeSourceDevices(frame) else { return }
            self.state.x4.sourceDevices = devices
            self.notifyStateChange()
        }
    }

    private func queryX4TouchGestures() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeTouchControlsQuery() },
            expectedOpcode: X4Protocol.opcodeTouchControlsResponse,
            coalescingKey: 0x0801
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let gestures = X4Protocol.decodeTouchGestures(frame) else { return }
            self.state.x4.touchGestures = gestures
            self.notifyStateChange()
        }
    }

    private func queryX4GoldenSound() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeGoldenSoundQuery() },
            expectedOpcode: X4Protocol.opcodeGoldenSoundResponse,
            coalescingKey: 0x1501
        ) { [weak self] result in
            guard let self, case .success(let frame) = result else { return }
            self.state.x4.goldenSoundProfileName = X4Protocol.decodeGoldenSoundProfileName(frame)
            self.notifyStateChange()
        }
    }

    private func queryX4NoiseCycle() {
        _ = commands.enqueueX4EncodedQuery(
            { $0.encodeNoiseCycleQuery() },
            expectedOpcode: BudsProtocol.opcodeNoiseModeResponse,
            coalescingKey: 0x0c02
        ) { [weak self] result in
            guard let self, case .success(let frame) = result,
                  let mask = X4Protocol.decodeNoiseCycleResponse(frame) else { return }
            self.state.x4.noiseCycleMask = mask
            self.notifyStateChange()
        }
    }

    @discardableResult
    private func queryBattery() -> Bool {
        state.batteryFeature = .loading
        notifyStateChange()
        guard commands.enqueueBatteryQuery(
            profile: profile,
            completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let frame):
                let updates = BudsProtocol.interpretBatteryResponse(frame, profile: self.profile)
                if updates.isEmpty {
                    self.state.batteryFeature = .failed(L10n.t("电量响应格式异常"))
                    self.notifyStateChange()
                } else {
                    self.apply(updates)
                }
            case .failure(.cancelled):
                return
            case .failure:
                if case .ready = self.state.batteryFeature {
                    return
                }
                self.state.batteryFeature = .failed(L10n.t("读取电量失败"))
                self.notifyStateChange()
            }
        }) else {
            state.batteryFeature = .unsupported
            notifyStateChange()
            return false
        }
        return true
    }

    @discardableResult
    private func queryDeviceInformation() -> Bool {
        guard state.deviceInformationRefresh != .loading else { return false }
        let generation = connectionGeneration
        state.deviceInformationRefresh = .loading
        switch state.deviceInformationFeature {
        case .ready:
            // A refresh should not hide information already obtained from this device.
            break
        default:
            state.deviceInformationFeature = .loading
        }
        notifyStateChange()
        guard commands.enqueueDeviceInformationQuery(
            profile: profile,
            completion: { [weak self] result in
            guard let self, self.connectionGeneration == generation else { return }
            switch result {
            case .success(let frame):
                let updates = BudsProtocol.interpretDeviceInformationResponse(
                    frame, profile: self.profile)
                if updates.isEmpty {
                    self.state.deviceInformationRefresh = .failed(L10n.t("设备信息响应格式异常"))
                    switch self.state.deviceInformationFeature {
                    case .ready: break
                    default:
                        self.state.deviceInformationFeature = .failed(L10n.t("设备信息响应格式异常"))
                    }
                    self.notifyStateChange()
                } else {
                    self.state.deviceInformationRefresh = .succeeded
                    self.apply(updates)
                }
            case .failure(.cancelled):
                self.state.deviceInformationRefresh = .cancelled
                if case .loading = self.state.deviceInformationFeature {
                    self.state.deviceInformationFeature = .unknown
                }
                self.notifyStateChange()
            case .failure:
                self.state.deviceInformationRefresh = .failed(L10n.t("读取设备信息失败"))
                switch self.state.deviceInformationFeature {
                case .ready: break
                default:
                    self.state.deviceInformationFeature = .failed(L10n.t("读取设备信息失败"))
                }
                self.notifyStateChange()
            }
        }) else {
            state.deviceInformationFeature = .unsupported
            state.deviceInformationRefresh = .idle
            notifyStateChange()
            return false
        }
        return true
    }

    @discardableResult
    private func queryEqualizer(confirmingPendingWrite: Bool = false) -> Bool {
        state.soundRefresh[.equalizer] = .loading
        notifyStateChange()
        let readbackID = state.operations[.equalizer]?.phase == .sent
            ? state.operations[.equalizer]?.id : nil
        switch state.equalizerFeature {
        case .ready:
            break
        default:
            state.equalizerFeature = .loading
            notifyStateChange()
        }
        guard commands.enqueueEqualizerQuery(
            profile: profile,
            verification: confirmingPendingWrite,
            completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let frame):
                if self.profile == .encoX4, frame.payload.count >= 2, frame.payload[0] == 0x00 {
                    self.state.x4.x4EqualizerPreset = X4EQPreset(rawValue: frame.payload[1])
                }
                let updates = BudsProtocol.interpretEqualizerResponse(
                    frame, profile: self.profile)
                if updates.isEmpty {
                    self.state.soundRefresh[.equalizer] = .failed(L10n.t("均衡器响应格式异常"))
                    if case .ready = self.state.equalizerFeature {
                        self.notifyStateChange()
                        return
                    }
                    self.state.equalizerFeature = .failed(L10n.t("均衡器响应格式异常"))
                    self.notifyStateChange()
                } else {
                    self.state.soundRefresh[.equalizer] = .idle
                    self.apply(updates, readbackID: readbackID, isReadback: true)
                }
            case .failure(.cancelled):
                self.state.soundRefresh[.equalizer] = .idle
                return
            case .failure:
                self.state.soundRefresh[.equalizer] = .failed(L10n.t("读取均衡器失败"))
                if case .ready = self.state.equalizerFeature {
                    self.notifyStateChange()
                    return
                }
                self.state.equalizerFeature = .failed(L10n.t("读取均衡器失败"))
                self.notifyStateChange()
            }
        }) else {
            state.soundRefresh[.equalizer] = .idle
            state.equalizerFeature = .unsupported
            state.pendingEqualizer = nil
            notifyStateChange()
            return false
        }
        return true
    }

    @discardableResult
    private func queryGameMode(confirmingPendingWrite: Bool = false) -> Bool {
        state.soundRefresh[.gameMode] = .loading
        notifyStateChange()
        let readbackID = state.operations[.gameMode]?.phase == .sent
            ? state.operations[.gameMode]?.id : nil
        switch state.gameModeFeature {
        case .ready:
            break
        default:
            state.gameModeFeature = .loading
            notifyStateChange()
        }
        guard commands.enqueueGameModeQuery(
            profile: profile,
            verification: confirmingPendingWrite,
            completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let frame):
                let updates = BudsProtocol.interpretGameModeResponse(
                    frame, profile: self.profile)
                if updates.isEmpty {
                    self.state.soundRefresh[.gameMode] = .failed(L10n.t("游戏模式响应格式异常"))
                    if case .ready = self.state.gameModeFeature {
                        self.notifyStateChange()
                        return
                    }
                    self.state.gameModeFeature = .failed(L10n.t("游戏模式响应格式异常"))
                    self.notifyStateChange()
                } else {
                    self.state.soundRefresh[.gameMode] = .idle
                    self.apply(updates, readbackID: readbackID, isReadback: true)
                }
            case .failure(.cancelled):
                self.state.soundRefresh[.gameMode] = .idle
                return
            case .failure:
                self.state.soundRefresh[.gameMode] = .failed(L10n.t("读取游戏模式失败"))
                if case .ready = self.state.gameModeFeature {
                    self.notifyStateChange()
                    return
                }
                self.state.gameModeFeature = .failed(L10n.t("读取游戏模式失败"))
                self.notifyStateChange()
            }
        }) else {
            state.soundRefresh[.gameMode] = .idle
            state.gameModeFeature = .unsupported
            state.pendingGameMode = nil
            notifyStateChange()
            return false
        }
        return true
    }
}
