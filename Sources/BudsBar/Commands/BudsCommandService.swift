import Foundation
import BudsCore

enum BudsCommand: Equatable, Sendable {
    case noise(NoiseMode, rememberedLevel: ANCLevel? = nil)
    case ancLevel(ANCLevel)
    case equalizer(EQPreset)
    case gameMode(Bool)
    case customEqualizer(CustomEqualizer, gains: [Int8])
    case manageCustomEqualizer(CustomEQAction, baseline: CustomEqualizer?, target: CustomEqualizer)
    case createAndActivate(CustomEqualizer)

    var feature: ControlFeature {
        switch self {
        case .noise, .ancLevel: return .noise
        case .gameMode: return .gameMode
        default: return .equalizer
        }
    }

    /// Retry only the original ordinary target; custom EQ requires a fresh editor baseline.
    static func diagnosticRetry(for target: OperationTarget) -> BudsCommand? {
        switch target {
        case .noise(let mode, let level):
            if mode == .noiseCancellation, let level { return .ancLevel(level) }
            return .noise(mode, rememberedLevel: level)
        case .equalizer(let preset): return .equalizer(preset)
        case .gameMode(let enabled): return .gameMode(enabled)
        case .customEqualizer, .customEQManagement: return nil
        }
    }
}

enum CommandStage: Equatable, Sendable { case accepted, queued, sent, terminal }
enum CommandResult: Equatable, Sendable {
    case confirmed, alreadySatisfied, busy, unsupported, disconnected, unconfirmed, cancelled, failed
}

enum CommandErrorCode: String, Sendable {
    case deviceNotReady = "DEVICE_NOT_READY"
    case userDisconnected = "USER_DISCONNECTED"
    case busy = "BUSY"
    case unsupported = "UNSUPPORTED"
    case eqBindingStale = "EQ_BINDING_STALE"
    case readbackTimeout = "READBACK_TIMEOUT"
    case differentState = "DIFFERENT_STATE"
    case cancelled = "CANCELLED"
    case cancelledAfterSend = "CANCELLED_AFTER_SEND"
    case sendFailed = "SEND_FAILED"

    var message: String {
        switch self {
        case .deviceNotReady: return L10n.t("控制连接未就绪，请先连接耳机")
        case .userDisconnected: return L10n.t("已断开连接，请重新连接后再试")
        case .busy: return L10n.t("另一项设置正在执行，请稍候")
        case .unsupported: return L10n.t("当前耳机不支持此操作")
        case .eqBindingStale: return L10n.t("耳机曲线已变化，请重新读取并核对")
        case .readbackTimeout: return L10n.t("未能确认设置结果，请重新读取或手动重试")
        case .differentState: return L10n.t("耳机返回的状态与请求不同，请重新读取后确认")
        case .cancelled: return L10n.t("已取消，未发送设置")
        case .cancelledAfterSend: return L10n.t("已停止后续设置，已发送项可能生效")
        case .sendFailed: return L10n.t("设置未能发送，请重试")
        }
    }
}

/// No device address, wire bytes, or transport error escapes in a receipt.
struct CommandReceipt: Equatable, Sendable {
    let requestID: UUID
    let sessionID: UUID?
    let generation: UInt64?
    var operationID: UInt64?
    var queuedCommandID: UInt64?
    let feature: ControlFeature
    var stage: CommandStage = .accepted
    var result: CommandResult?
    var errorCode: CommandErrorCode?
    var wasSent = false
    /// Actual send time on the session's monotonic clock; never acceptance time.
    var sentAt: TimeInterval?
    /// Cancellation retains the real outcome of the already dispatched step.
    var executionResult: CommandResult?
    var createdCurve: CustomEqualizer?
    var activationConfirmed = false

    var message: String? { errorCode?.message }
}

struct DeviceWriteLease: Equatable {
    let id: UUID
    let sessionID: UUID
    let generation: UInt64
    fileprivate let targetDeviceID: String
}

@MainActor
final class CommandHandle {
    private(set) var receipt: CommandReceipt
    fileprivate var cancelRequested = false
    fileprivate var finishing = false
    fileprivate var deadlineWork: DispatchWorkItem?
    fileprivate var ownsLease = false
    fileprivate var lease: DeviceWriteLease?
    fileprivate let command: BudsCommand
    fileprivate let source: String
    fileprivate let targetDeviceID: String?
    let acceptedAt: TimeInterval
    let overallDeadline: TimeInterval
    private var observers: [UUID: @MainActor (CommandReceipt) -> Void] = [:]
    private var waiters: [CheckedContinuation<CommandReceipt, Never>] = []
    fileprivate var cancelAction: (() -> Void)?

    fileprivate init(command: BudsCommand, source: String, targetDeviceID: String?,
                     receipt: CommandReceipt, acceptedAt: TimeInterval, overallDeadline: TimeInterval) {
        self.command = command
        self.source = source
        self.targetDeviceID = targetDeviceID
        self.receipt = receipt
        self.acceptedAt = acceptedAt
        self.overallDeadline = overallDeadline
    }

    var isAccepted: Bool {
        receipt.stage != .terminal || receipt.operationID != nil || receipt.result == .confirmed
    }

    @discardableResult
    func observe(_ receive: @escaping @MainActor (CommandReceipt) -> Void) -> UUID {
        let token = UUID()
        if receipt.stage != .terminal { observers[token] = receive }
        receive(receipt)
        return token
    }

    func removeObserver(_ token: UUID) { observers.removeValue(forKey: token) }
    func cancel() { cancelAction?() }

    func result() async -> CommandReceipt {
        if receipt.stage == .terminal { return receipt }
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                if receipt.stage == .terminal { continuation.resume(returning: receipt) }
                else { waiters.append(continuation) }
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.cancel() }
        })
    }

    fileprivate func publish(_ receipt: CommandReceipt) {
        guard self.receipt.stage != .terminal else { return }
        self.receipt = receipt
        let callbacks = Array(observers.values)
        if receipt.stage == .terminal {
            deadlineWork?.cancel()
            deadlineWork = nil
            cancelAction = nil
            observers.removeAll()
            let pending = waiters
            waiters.removeAll()
            for waiter in pending { waiter.resume(returning: receipt) }
        }
        for callback in callbacks { callback(receipt) }
    }
}

/// One thin owner of requests over the existing session, encoder, and send lane.
/// The scene coordinator borrows a device lease and submits one step at a time.
@MainActor
final class BudsCommandService {
    private let bridge = CommandObservationBridge()
    private let now: () -> TimeInterval
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var session: EarbudsSession?
    private var targetDeviceID: String?
    private var active: [UUID: CommandHandle] = [:]
    private var leases: [UUID: DeviceWriteLease] = [:]
    private var observers: [UUID: @MainActor (SessionObservation?) -> Void] = [:]
    private var requestObservers: [UUID: @MainActor (String, TimeInterval, CommandReceipt) -> Void] = [:]
    private(set) var observation: SessionObservation?

    init(session: EarbudsSession? = nil, targetDeviceID: String? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }) {
        self.now = now
        self.schedule = schedule
        bind(session: session, targetDeviceID: targetDeviceID)
    }

    var activeRequestCount: Int { active.count }
    var isWriteBusy: Bool {
        session?.writeLeaseID != nil || session?.state.operations.values.contains(where: { $0.phase.isPending }) == true
    }

    func bind(session next: EarbudsSession?, targetDeviceID nextDevice: String?) {
        guard session !== next || targetDeviceID != nextDevice else { return }
        for handle in Array(active.values) {
            finish(handle, result: .disconnected, code: .deviceNotReady, removeUnsent: true)
        }
        for lease in leases.values { session?.releaseWriteLease(lease.id) }
        leases.removeAll()
        bridge.detach()
        session = next
        targetDeviceID = nextDevice
        observation = next?.observation
        if let next { bridge.attach(to: next) { [weak self] in self?.receive($0) } }
        notifyObservers()
    }

    @discardableResult
    func observe(_ receive: @escaping @MainActor (SessionObservation?) -> Void) -> UUID {
        let token = UUID()
        observers[token] = receive
        receive(observation)
        return token
    }

    func removeObserver(_ token: UUID) { observers.removeValue(forKey: token) }

    /// Diagnostics consumes the same receipts as UI and Intents, without another query.
    @discardableResult
    func observeRequests(_ receive: @escaping @MainActor (String, TimeInterval, CommandReceipt) -> Void) -> UUID {
        let token = UUID()
        requestObservers[token] = receive
        return token
    }

    func removeRequestObserver(_ token: UUID) { requestObservers.removeValue(forKey: token) }

    func acquireWriteLease() -> DeviceWriteLease? {
        guard let session, let targetDeviceID, session.connectionState == .ready else { return nil }
        let lease = DeviceWriteLease(id: UUID(), sessionID: session.sessionID,
            generation: session.state.connectionGeneration, targetDeviceID: targetDeviceID)
        guard session.acquireWriteLease(lease.id) else { return nil }
        leases[lease.id] = lease
        return lease
    }

    func releaseWriteLease(_ lease: DeviceWriteLease) {
        guard leases[lease.id] == lease else { return }
        // A live submitted step still owns the device even if its UI closes.
        guard !active.values.contains(where: { $0.lease == lease }) else { return }
        leases.removeValue(forKey: lease.id)
        session?.releaseWriteLease(lease.id)
    }

    @discardableResult
    func refreshCustomEqualizer() -> Bool { session?.refreshCustomEqualizer() ?? false }

    @discardableResult
    func refreshSoundFeatures() -> Bool { session?.refreshSoundFeatures() ?? false }

    @discardableResult
    func submit(_ command: BudsCommand, source: String = "panel",
                lease borrowed: DeviceWriteLease? = nil, overallTimeout: TimeInterval = 15) -> CommandHandle {
        let id = UUID()
        let acceptedAt = now()
        let handle = CommandHandle(command: command, source: source, targetDeviceID: targetDeviceID,
            receipt: CommandReceipt(requestID: id, sessionID: session?.sessionID,
                generation: session?.state.connectionGeneration, feature: command.feature),
            acceptedAt: acceptedAt, overallDeadline: acceptedAt + overallTimeout)
        handle.observe { [weak self] receipt in
            guard let self else { return }
            for receive in Array(self.requestObservers.values) { receive(source, acceptedAt, receipt) }
        }
        guard let session, session.connectionState == .ready, targetDeviceID != nil else {
            finish(handle, result: .disconnected,
                   code: session?.intent == .disconnectedByUser ? .userDisconnected : .deviceNotReady)
            return handle
        }
        if let borrowed {
            guard leases[borrowed.id] == borrowed, borrowed.sessionID == session.sessionID,
                  borrowed.generation == session.state.connectionGeneration,
                  borrowed.targetDeviceID == targetDeviceID, session.writeLeaseID == borrowed.id else {
                finish(handle, result: .disconnected, code: .deviceNotReady)
                return handle
            }
            guard !session.state.operations.values.contains(where: { $0.phase.isPending }) else {
                finish(handle, result: .busy, code: .busy)
                return handle
            }
            handle.lease = borrowed
        } else {
            guard let lease = acquireWriteLease() else {
                finish(handle, result: .busy, code: .busy)
                return handle
            }
            handle.lease = lease
            handle.ownsLease = true
        }
        if let code = rejection(command, session: session, lease: handle.lease!) {
            finish(handle, result: code == .unsupported ? .unsupported : .failed, code: code)
            return handle
        }
        active[id] = handle
        handle.cancelAction = { [weak self, weak handle] in
            if let handle { self?.cancel(handle) }
        }
        let work = DispatchWorkItem { [weak self, weak handle] in
            MainActor.assumeIsolated {
                guard let self, let handle, handle.receipt.stage != .terminal else { return }
                self.finish(handle, result: .unconfirmed, code: .readbackTimeout, removeUnsent: true)
            }
        }
        handle.deadlineWork = work
        schedule(max(0, overallTimeout), work)
        guard overallTimeout > 0 else {
            finish(handle, result: .unconfirmed, code: .readbackTimeout, removeUnsent: true)
            return handle
        }
        let accepted = dispatch(command, handle: handle, session: session)
        if !accepted, handle.receipt.stage != .terminal {
            finish(handle, result: .failed, code: .sendFailed)
        }
        return handle
    }

    private func rejection(_ command: BudsCommand, session: EarbudsSession, lease: DeviceWriteLease) -> CommandErrorCode? {
        switch command {
        case .noise:
            return session.profile.capabilities.contains(.noiseControl) ? nil : .unsupported
        case .ancLevel:
            return session.profile.capabilities.contains(.ancLevels) ? nil : .unsupported
        case .equalizer:
            return session.profile.capabilities.contains(.equalizer) ? nil : .unsupported
        case .gameMode:
            return session.profile.capabilities.contains(.gameMode) ? nil : .unsupported
        case .customEqualizer(let curve, let gains):
            guard session.profile.supportsCustomEqualizer else { return .unsupported }
            return session.customEqualizerRejection(curve, gains: gains, leaseID: lease.id) == nil ? nil : .eqBindingStale
        case .manageCustomEqualizer, .createAndActivate:
            return session.profile.supportsCustomEqualizer ? nil : .unsupported
        }
    }

    private func dispatch(_ command: BudsCommand, handle: CommandHandle, session: EarbudsSession) -> Bool {
        guard !handle.finishing, handle.receipt.stage != .terminal, now() < handle.overallDeadline,
              session === self.session, session.sessionID == handle.receipt.sessionID,
              session.state.connectionGeneration == handle.receipt.generation else { return false }
        let id = handle.receipt.requestID
        let leaseID = handle.lease?.id
        switch command {
        case .noise(let mode, let level):
            return session.set(mode: mode, rememberedLevel: level, requestID: id, leaseID: leaseID)
        case .ancLevel(let level): return session.set(ancLevel: level, requestID: id, leaseID: leaseID)
        case .equalizer(let preset): return session.set(equalizer: preset, requestID: id, leaseID: leaseID)
        case .gameMode(let enabled): return session.set(gameMode: enabled, requestID: id, leaseID: leaseID)
        case .customEqualizer(let curve, let gains):
            return session.set(customEqualizer: curve, gains: gains, requestID: id, leaseID: leaseID)
        case .manageCustomEqualizer(let action, let baseline, let target):
            return session.manageCustomEqualizer(action, baseline: baseline, target: target, requestID: id, leaseID: leaseID)
        case .createAndActivate(let curve):
            return session.manageCustomEqualizer(.create, baseline: nil, target: curve, requestID: id, leaseID: leaseID)
        }
    }

    private func receive(_ snapshot: SessionObservation) {
        guard snapshot.sessionID == session?.sessionID,
              snapshot.state.connectionGeneration == session?.state.connectionGeneration else { return }
        observation = snapshot
        for handle in Array(active.values) {
            guard !handle.finishing, handle.receipt.sessionID == snapshot.sessionID else { continue }
            guard snapshot.connectionState == .ready,
                  handle.receipt.generation == snapshot.state.connectionGeneration else {
                finish(handle, result: .disconnected,
                       code: snapshot.intent == .disconnectedByUser ? .userDisconnected : .deviceNotReady,
                       removeUnsent: true)
                continue
            }
            guard let operation = snapshot.state.operations[handle.command.feature],
                  operation.requestID == handle.receipt.requestID,
                  operation.generation == handle.receipt.generation,
                  operation.id >= (handle.receipt.operationID ?? 0) else { continue }
            var receipt = handle.receipt
            receipt.operationID = operation.id
            receipt.queuedCommandID = operation.queuedCommandID
            if let sentAt = operation.sentAt { receipt.sentAt = sentAt }
            switch operation.phase {
            case .queued:
                receipt.stage = .queued
                handle.publish(receipt)
            case .sent:
                receipt.stage = .sent
                receipt.wasSent = true
                handle.publish(receipt)
            case .confirmed:
                if case .customEQManagement(.create, let target, let previousIDs) = operation.target {
                    guard case .ready(let curves) = snapshot.state.customEqualizerFeature,
                          let created = curves.first(where: { !previousIDs.contains($0.id) && $0.hasSameContent(as: target) })
                    else { finish(handle, result: .unconfirmed, code: .differentState); continue }
                    receipt.createdCurve = created
                    receipt.executionResult = .confirmed
                    handle.publish(receipt)
                    guard handle.receipt.stage != .terminal, !handle.finishing else { continue }
                    if handle.cancelRequested {
                        finish(handle, result: .cancelled, code: .cancelledAfterSend, execution: .confirmed)
                    } else if case .createAndActivate = handle.command {
                        if created.isSelected {
                            receipt.activationConfirmed = true
                            handle.publish(receipt)
                            finish(handle, result: .confirmed, execution: .confirmed)
                        } else {
                            // Exactly one explicit activation of the device-assigned ID.
                            let accepted = session.map {
                                dispatch(.manageCustomEqualizer(.update, baseline: created, target: created),
                                         handle: handle, session: $0)
                            } ?? false
                            if !accepted { finish(handle, result: .failed, code: .sendFailed) }
                        }
                    } else {
                        finish(handle, result: .confirmed, execution: .confirmed)
                    }
                } else {
                    receipt.activationConfirmed = {
                        switch operation.target {
                        case .customEqualizer, .customEQManagement(.update, _, _): return true
                        default: return false
                        }
                    }()
                    handle.publish(receipt)
                    finish(handle, result: handle.cancelRequested ? .cancelled : .confirmed,
                           code: handle.cancelRequested ? .cancelledAfterSend : nil, execution: .confirmed)
                }
            case .differentState, .timedOut:
                finish(handle, result: handle.cancelRequested ? .cancelled : .unconfirmed,
                       code: handle.cancelRequested ? .cancelledAfterSend :
                        (operation.phase == .timedOut ? .readbackTimeout : .differentState),
                       execution: .unconfirmed)
            case .sendFailed:
                finish(handle, result: .failed, code: .sendFailed, execution: .failed)
            case .cancelled:
                finish(handle, result: .cancelled,
                       code: receipt.wasSent ? .cancelledAfterSend : .cancelled)
            }
        }
        if snapshot.connectionState != .ready { leases.removeAll() }
        notifyObservers()
    }

    private func notifyObservers() {
        for receive in Array(observers.values) { receive(observation) }
    }

    private func cancel(_ handle: CommandHandle) {
        guard handle.receipt.stage != .terminal else { return }
        handle.cancelRequested = true
        if !handle.receipt.wasSent {
            finish(handle, result: .cancelled, code: .cancelled, removeUnsent: true)
        } else {
            // Do not drop the sent step's verification read or its natural 3 s window.
            _ = session?.cancelUnsent(requestID: handle.receipt.requestID)
        }
    }

    private func finish(_ handle: CommandHandle, result: CommandResult, code: CommandErrorCode? = nil,
                        execution: CommandResult? = nil, removeUnsent: Bool = false) {
        guard handle.receipt.stage != .terminal, !handle.finishing else { return }
        handle.finishing = true
        if removeUnsent { _ = session?.cancelUnsent(requestID: handle.receipt.requestID) }
        active.removeValue(forKey: handle.receipt.requestID)
        var receipt = handle.receipt
        receipt.stage = .terminal
        receipt.result = result
        receipt.errorCode = code
        if let execution { receipt.executionResult = execution }
        if handle.ownsLease, let lease = handle.lease { releaseWriteLease(lease) }
        handle.publish(receipt)
    }
}
