import BudsCore
import Foundation

enum IntentReadFeature: Hashable { case battery, equalizer, gameMode, information }

/// The awake clock pauses during sleep. Keep dates for the bounded live cache when re-anchoring.
struct IntentObservationDates {
    private var origin: TimeInterval
    private var cachedDates: [TimeInterval: Date] = [:]

    init(date: Date, uptime: TimeInterval) { origin = date.timeIntervalSince1970 - uptime }

    func date(for time: TimeInterval) -> Date? {
        guard time.isFinite, time >= 0 else { return nil }
        return cachedDates[time] ?? Date(timeIntervalSince1970: origin + time)
    }

    mutating func wake(date: Date, uptime: TimeInterval, retaining times: [TimeInterval]) {
        // Only timestamps still present in real feature/battery/firmware caches survive each wake.
        var retained: [TimeInterval: Date] = [:]
        for time in times {
            if let observed = self.date(for: time) { retained[time] = observed }
        }
        cachedDates = retained
        origin = date.timeIntervalSince1970 - uptime
    }
}

/// Waits for the existing read-only queries; cached values cannot complete a refresh.
@MainActor
final class IntentStatusReadback {
    private let service: BudsCommandService
    private let expected: Set<IntentReadFeature>
    private let informationObservedAt: () -> TimeInterval?
    private let now: () -> TimeInterval
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var sessionID: UUID?
    private var startedAt: TimeInterval = 0
    private var fresh: Set<IntentReadFeature> = []
    private var token: UUID?
    private var deadline: DispatchWorkItem?
    private var continuation: CheckedContinuation<EarbudsStatusRefreshOutcome, Never>?
    private var didStart = false

    init(service: BudsCommandService, expected: Set<IntentReadFeature>,
         informationObservedAt: @escaping () -> TimeInterval? = { nil },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }) {
        self.service = service; self.expected = expected
        self.informationObservedAt = informationObservedAt
        self.now = now; self.schedule = schedule
    }

    func refresh(dispatch: () -> Void) async -> EarbudsStatusRefreshOutcome {
        guard !Task.isCancelled, let snapshot = service.observation,
              snapshot.connectionState == .ready else { return .unavailable }
        if expected.isEmpty { return .unavailable }
        sessionID = snapshot.sessionID
        startedAt = now()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                token = service.observe { [weak self] in self?.receive($0) }
                let deadline = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.finish(self.fresh.isEmpty ? .failed : .partial)
                    }
                }
                self.deadline = deadline
                schedule(15, deadline)
                didStart = true
                if Task.isCancelled { finish(.unavailable); return }
                dispatch()
                receive(service.observation)
            }
        }, onCancel: { [weak self] in Task { @MainActor in self?.finish(.unavailable) } })
    }

    private func receive(_ snapshot: SessionObservation?) {
        guard didStart, continuation != nil else { return }
        guard let snapshot, snapshot.sessionID == sessionID,
              snapshot.connectionState == .ready else { finish(.unavailable); return }
        for (feature, observation) in snapshot.features where observation.sessionID == sessionID
            && observation.generation == snapshot.state.connectionGeneration
            && observation.observedAt >= startedAt && observation.observedAt <= now()
            && observation.source == .readback {
            if feature == .equalizer { fresh.insert(.equalizer) }
            if feature == .gameMode { fresh.insert(.gameMode) }
        }
        if snapshot.state.batteryObservations.values.contains(where: {
            $0.generation == snapshot.state.connectionGeneration && $0.observedAt >= startedAt && $0.observedAt <= now()
        }) { fresh.insert(.battery) }
        if snapshot.state.deviceInformationRefresh == .succeeded,
           let time = informationObservedAt(), time >= startedAt, time <= now() { fresh.insert(.information) }
        if expected.isSubset(of: fresh) { finish(.confirmed) }
    }

    private func finish(_ outcome: EarbudsStatusRefreshOutcome) {
        guard let continuation else { return }
        self.continuation = nil
        deadline?.cancel(); deadline = nil
        if let token { service.removeObserver(token) }
        token = nil
        continuation.resume(returning: outcome)
    }
}
