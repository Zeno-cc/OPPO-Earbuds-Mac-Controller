import Foundation
import BudsCore
import Observation

@MainActor
final class AudioRouteHandle {
    private(set) var receipt: RouteReceipt
    fileprivate var cancelAction: (() -> Void)?
    private var observers: [UUID: @MainActor (RouteReceipt) -> Void] = [:]
    private var waiters: [CheckedContinuation<RouteReceipt, Never>] = []
    fileprivate init(_ receipt: RouteReceipt) { self.receipt = receipt }
    @discardableResult
    func observe(_ receive: @escaping @MainActor (RouteReceipt) -> Void) -> UUID {
        let token = UUID()
        if !receipt.phase.isTerminal { observers[token] = receive }
        receive(receipt)
        return token
    }
    func removeObserver(_ token: UUID) { observers.removeValue(forKey: token) }
    func result() async -> RouteReceipt {
        if receipt.phase.isTerminal { return receipt }
        return await withCheckedContinuation { waiters.append($0) }
    }
    func cancel() { cancelAction?() }
    fileprivate func publish(_ next: RouteReceipt) {
        guard !receipt.phase.isTerminal else { return }
        receipt = next
        let callbacks = Array(observers.values)
        if next.phase.isTerminal {
            cancelAction = nil
            observers.removeAll()
            let pending = waiters
            waiters.removeAll()
            pending.forEach { $0.resume(returning: next) }
        }
        callbacks.forEach { $0(next) }
    }
}

/// App-owned, independent of Bluetooth and window lifetime. No background polling.
@Observable @MainActor
final class AudioRouteCoordinator {
    private(set) var enabled: Bool
    private(set) var isMonitoring = false
    private(set) var snapshot = AudioRouteSnapshot()
    private(set) var receipt: RouteReceipt?
    private(set) var lastAppliedReceipt: RouteReceipt?
    private(set) var error: AudioRouteError?
    private(set) var selectedInputUID: String?
    private(set) var selectedOutputUID: String?
    private(set) var confirmedOutputUID: String?
    var isRunning: Bool { active != nil }
    var canRestore: Bool {
        enabled && isMonitoring && !isRunning && lastAppliedReceipt.map {
            $0.input.actuallyChanged || $0.output.actuallyChanged
        } == true
    }
    var selectionError: AudioRouteError? {
        guard enabled else { return .disabled }
        guard let input = selectedInputUID, let output = selectedOutputUID else { return .selectionRequired }
        guard confirmedOutputUID == output else { return .outputConfirmationRequired }
        for (direction, uid) in [(AudioRouteDirection.input, input), (.output, output)] {
            guard snapshot.device(uid)?.isAvailable(for: direction) == true else { return .unavailable(direction) }
            guard snapshot.isSettable(direction) else { return .notSettable(direction) }
        }
        return nil
    }
    @ObservationIgnored private let client: any AudioHardwareClient
    @ObservationIgnored private let preferences: AudioRoutePreferences
    @ObservationIgnored private let now: () -> TimeInterval
    @ObservationIgnored private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    @ObservationIgnored private var monitoringTask: Task<Void, Never>?
    @ObservationIgnored private var ioTask: Task<Void, Never>?
    @ObservationIgnored private var lifecycle = UUID()
    @ObservationIgnored private var active: AudioRouteHandle?
    @ObservationIgnored private var pendingDirection: AudioRouteDirection?
    @ObservationIgnored private var eventSeen = false
    @ObservationIgnored private var confirmationExpired = false
    @ObservationIgnored private var deadlineWork: DispatchWorkItem?
    @ObservationIgnored private var stopRequested: AudioRouteError?

    init(client: any AudioHardwareClient = CoreAudioHardwareClient(),
         preferences: AudioRoutePreferences? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }) {
        self.client = client
        let preferences = preferences ?? AudioRoutePreferences()
        self.preferences = preferences
        self.now = now
        self.schedule = schedule
        enabled = preferences.enabled
        selectedInputUID = preferences.inputUID
        selectedOutputUID = preferences.outputUID
        confirmedOutputUID = preferences.confirmedOutputUID
    }

    isolated deinit {
        deadlineWork?.cancel()
        monitoringTask?.cancel()
        ioTask?.cancel()
        let client = client
        let handle = active
        // Complete retained handles even if their owner is released while waiting.
        Task { @MainActor in
            // A released terminal result also guarantees the listener has been removed.
            await client.stopMonitoring()
            if let handle, !handle.receipt.phase.isTerminal {
                var result = handle.receipt
                result.phase = .cancelled
                result.error = .released
                for direction in AudioRouteDirection.allCases
                    where [.planned, .sending, .waiting].contains(result[direction].phase) {
                    result[direction].phase = result[direction].sent ? .unconfirmed : .skipped
                    result[direction].error = .released
                }
                handle.publish(result)
            }
        }
    }

    func selectInput(_ uid: String?) {
        selectedInputUID = uid
        preferences.inputUID = uid
    }
    func selectOutput(_ uid: String?) {
        selectedOutputUID = uid
        preferences.outputUID = uid
        if uid != confirmedOutputUID {
            confirmedOutputUID = nil
            preferences.confirmedOutputUID = nil
        }
    }
    func confirmSelectedOutput() {
        guard let uid = selectedOutputUID, snapshot.device(uid)?.isAvailable(for: .output) == true else { return }
        confirmedOutputUID = uid
        preferences.confirmedOutputUID = uid
    }
    func startIfEnabled() async { if enabled && !isMonitoring { await setEnabled(true) } }
    func setEnabled(_ value: Bool) async {
        if value && enabled && isMonitoring { return }
        let generation = UUID()
        lifecycle = generation
        enabled = value
        preferences.enabled = value
        monitoringTask?.cancel()
        monitoringTask = nil
        isMonitoring = false
        if !value { finish(error: .disabled, cancelled: true) }
        await client.stopMonitoring()
        guard value, lifecycle == generation else { return }
        do {
            let stream = try await client.startMonitoring()
            let initial = try await client.snapshot()
            guard lifecycle == generation, enabled else { return }
            snapshot = initial
            error = nil
            isMonitoring = true
            let client = client
            monitoringTask = Task { [weak self] in
                for await event in stream {
                    if Task.isCancelled { break }
                    do {
                        let value = try await client.snapshot()
                        guard !Task.isCancelled else { break }
                        self?.receive(event, snapshot: value, generation: generation)
                    } catch {
                        self?.monitorFailed(Self.routeError(error), generation: generation)
                    }
                }
            }
        } catch {
            await client.stopMonitoring()
            guard lifecycle == generation else { return }
            self.error = Self.routeError(error)
            finish(error: self.error)
        }
    }
    /// App termination releases runtime ownership without changing the user's preference.
    func shutdown() async {
        lifecycle = UUID()
        enabled = false
        isMonitoring = false
        monitoringTask?.cancel()
        monitoringTask = nil
        finish(error: .released, cancelled: true)
        await client.stopMonitoring()
    }

    @discardableResult
    func apply() -> AudioRouteHandle {
        begin(restoring: nil)
    }
    @discardableResult
    func restore() -> AudioRouteHandle {
        guard let previous = lastAppliedReceipt else {
            var value = RouteReceipt(requestID: UUID(), restoringRequestID: nil)
            value.phase = .failed
            value.error = active != nil ? .busy : (!enabled || !isMonitoring ? .disabled : .selectionRequired)
            return AudioRouteHandle(value)
        }
        return begin(restoring: previous)
    }
    private func begin(restoring: RouteReceipt?) -> AudioRouteHandle {
        var value = RouteReceipt(requestID: UUID(), restoringRequestID: restoring?.requestID)
        let rejected: AudioRouteError?
        if active != nil { rejected = .busy }
        else if !enabled || !isMonitoring { rejected = .disabled }
        else if restoring == nil { rejected = selectionError }
        else { rejected = nil }
        if let rejected {
            value.phase = .failed
            value.error = rejected
            return AudioRouteHandle(value)
        }
        // A restore without a runtime receipt is never another apply.
        value.input.afterUID = restoring?.input.beforeUID ?? selectedInputUID
        value.output.afterUID = restoring?.output.beforeUID ?? selectedOutputUID
        let handle = AudioRouteHandle(value)
        active = handle
        receipt = value
        error = nil
        stopRequested = nil
        handle.cancelAction = { [weak self] in self?.cancel() }
        let client = client
        let requestID = value.requestID
        ioTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let fresh = try await client.snapshot()
                try Task.checkCancellation()
                self?.preflight(fresh, requestID: requestID, restoring: restoring)
            } catch { self?.fail(Self.routeError(error), requestID: requestID) }
        }
        return handle
    }

    private func preflight(_ fresh: AudioRouteSnapshot, requestID: UUID, restoring: RouteReceipt?) {
        guard let handle = active, handle.receipt.requestID == requestID else { return }
        snapshot = fresh
        var result = handle.receipt
        for direction in AudioRouteDirection.allCases {
            var field = result[direction]
            field.beforeUID = fresh.current(direction)
            if let original = restoring {
                let previous = original[direction]
                field.afterUID = previous.beforeUID
                if !previous.actuallyChanged {
                    field.phase = .unchanged
                } else if fresh.current(direction) != previous.afterUID {
                    field.phase = .skipped
                    field.error = .externalChange(direction)
                } else if fresh.device(previous.beforeUID)?.isAvailable(for: direction) != true {
                    field.phase = .skipped
                    field.error = .originalUnavailable(direction)
                } else if !fresh.isSettable(direction) {
                    field.phase = .skipped
                    field.error = .notSettable(direction)
                }
            } else {
                guard let target = field.afterUID, fresh.device(target)?.isAvailable(for: direction) == true else {
                    publish(result); fail(.unavailable(direction), requestID: requestID); return
                }
                guard fresh.isSettable(direction) else {
                    publish(result); fail(.notSettable(direction), requestID: requestID); return
                }
                if field.beforeUID == field.afterUID { field.phase = .unchanged }
            }
            result[direction] = field
        }
        result.phase = .running
        publish(result)
        advance()
    }

    private func advance() {
        guard let handle = active else { return }
        if let stopRequested { finish(error: stopRequested, cancelled: true); return }
        if let next = AudioRouteDirection.allCases.first(where: { handle.receipt[$0].phase == .planned }) {
            send(next)
        } else {
            let skipped = AudioRouteDirection.allCases.compactMap { handle.receipt[$0].error }.first
            finish(error: skipped)
        }
    }

    private func send(_ direction: AudioRouteDirection) {
        guard let handle = active, let uid = handle.receipt[direction].afterUID else {
            finish(error: .selectionRequired); return
        }
        pendingDirection = direction
        eventSeen = false
        confirmationExpired = false
        var value = handle.receipt
        value[direction].phase = .sending
        publish(value)
        // Observers may cancel at the handoff stage, before any platform write is issued.
        guard active === handle, stopRequested == nil else { return }
        let requestID = value.requestID
        let before = value[direction].beforeUID
        let other = value[direction == .input ? .output : .input]
        let otherExpected = other.confirmed ? other.afterUID : other.beforeUID
        let client = client
        ioTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let write = try await client.writeDefault(direction, uid: uid,
                    expectedCurrentUID: before, expectedOtherUID: otherExpected)
                self?.sent(write, direction: direction, requestID: requestID)
            } catch { self?.fail(Self.routeError(error), requestID: requestID, direction: direction) }
        }
    }
    private func sent(_ write: AudioHardwareWrite, direction: AudioRouteDirection, requestID: UUID) {
        guard let handle = active, handle.receipt.requestID == requestID else { return }
        var value = handle.receipt
        value[direction].sent = true
        value[direction].sentAt = write.sentAt
        value[direction].phase = .waiting
        publish(value)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.timeout(direction, requestID: requestID) }
        }
        deadlineWork = work
        schedule(max(0, write.sentAt + 3 - now()), work)
        checkConfirmation()
    }

    private func receive(_ event: AudioHardwareEvent, snapshot fresh: AudioRouteSnapshot, generation: UUID) {
        guard generation == lifecycle, enabled else { return }
        snapshot = fresh
        guard let handle = active, handle.receipt.phase == .running else { return }
        var value = handle.receipt
        for direction in AudioRouteDirection.allCases {
            var field = value[direction]
            if field.sent || field.phase == .sending {
                if field.beforeUID != field.afterUID && fresh.current(direction) == field.afterUID {
                    field.actuallyChanged = true
                }
                value[direction] = field
            }
        }
        publish(value)
        for direction in AudioRouteDirection.allCases {
            let field = value[direction]
            guard field.phase != .skipped,
                  !(value.restoringRequestID != nil && field.phase == .unchanged) else { continue }
            if let uid = field.afterUID, fresh.device(uid)?.isAvailable(for: direction) != true {
                fail(.unavailable(direction), requestID: value.requestID, direction: direction); return
            }
            let current = fresh.current(direction)
            let pending = direction == pendingDirection
            let expected = field.confirmed ? field.afterUID : field.beforeUID
            if current != expected && !(pending && current == field.afterUID) {
                fail(.externalChange(direction), requestID: value.requestID, direction: direction); return
            }
        }
        if case .defaultChanged(let direction) = event, direction == pendingDirection { eventSeen = true }
        checkConfirmation()
    }
    private func checkConfirmation() {
        guard let handle = active, let direction = pendingDirection,
              handle.receipt[direction].phase == .waiting, eventSeen,
              !confirmationExpired,
              snapshot.current(direction) == handle.receipt[direction].afterUID else { return }
        deadlineWork?.cancel()
        deadlineWork = nil
        var result = handle.receipt
        result[direction].confirmed = true
        result[direction].phase = .confirmed
        result[direction].actuallyChanged = result[direction].beforeUID != result[direction].afterUID
        pendingDirection = nil
        publish(result)
        advance()
    }
    private func timeout(_ direction: AudioRouteDirection, requestID: UUID) {
        guard let handle = active, handle.receipt.requestID == requestID else { return }
        confirmationExpired = true
        let client = client
        // Readback records actual side effects, but never substitutes for missing listener evidence.
        Task { [weak self] in
            let fresh = try? await client.snapshot()
            guard let self, let handle = self.active, handle.receipt.requestID == requestID else { return }
            if let fresh {
                self.snapshot = fresh
                var result = handle.receipt
                if result[direction].beforeUID != result[direction].afterUID
                    && fresh.current(direction) == result[direction].afterUID {
                    result[direction].actuallyChanged = true
                }
                self.publish(result)
            }
            self.fail(.timeout(direction), requestID: requestID, direction: direction)
        }
    }
    func cancel() {
        guard let handle = active else { return }
        stopRequested = .cancelled
        if pendingDirection == nil || pendingDirection.map({ !handle.receipt[$0].sent }) == true {
            finish(error: .cancelled, cancelled: true)
        }
        // Sent writes retain their natural confirmation window; no later step is issued.
    }
    private func monitorFailed(_ failure: AudioRouteError, generation: UUID) {
        guard generation == lifecycle else { return }
        error = failure
        finish(error: failure)
    }
    private func fail(_ failure: AudioRouteError, requestID: UUID, direction: AudioRouteDirection? = nil) {
        guard let handle = active, handle.receipt.requestID == requestID else { return }
        var result = handle.receipt
        if let direction {
            result[direction].error = failure
            if !result[direction].confirmed {
                result[direction].phase = result[direction].sent ? .unconfirmed : .failed
            }
        }
        publish(result)
        finish(error: failure, cancelled: stopRequested != nil)
    }
    private func finish(error failure: AudioRouteError?, cancelled: Bool = false) {
        guard let handle = active else { return }
        ioTask?.cancel()
        ioTask = nil
        deadlineWork?.cancel()
        deadlineWork = nil
        var result = handle.receipt
        result.error = failure
        for direction in AudioRouteDirection.allCases {
            if [.planned, .sending, .waiting].contains(result[direction].phase) {
                result[direction].phase = result[direction].sent ? .unconfirmed : .skipped
                result[direction].error = result[direction].error ?? failure
            }
        }
        if cancelled { result.phase = .cancelled }
        else if failure == nil { result.phase = .completed }
        else if result.input.confirmed || result.output.confirmed { result.phase = .partial }
        else { result.phase = .failed }
        if result.restoringRequestID == nil {
            if result.input.sent || result.output.sent { lastAppliedReceipt = result }
        } else if var previous = lastAppliedReceipt {
            for direction in AudioRouteDirection.allCases where result[direction].actuallyChanged {
                previous[direction].actuallyChanged = false
            }
            lastAppliedReceipt = previous
        }
        active = nil
        pendingDirection = nil
        stopRequested = nil
        receipt = result
        error = failure
        handle.publish(result)
    }
    private func publish(_ value: RouteReceipt) {
        receipt = value
        active?.publish(value)
    }
    private static func routeError(_ error: Error) -> AudioRouteError {
        error as? AudioRouteError ?? .hardware(operation: L10n.t("读取"), status: -1)
    }
}
