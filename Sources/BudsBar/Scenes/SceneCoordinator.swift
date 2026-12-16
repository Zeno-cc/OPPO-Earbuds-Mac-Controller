import Foundation
import Observation
import BudsCore

@MainActor
final class SceneRunHandle {
    private(set) var state: SceneExecutionState
    fileprivate var cancelAction: (() -> Void)?
    private var observers: [UUID: @MainActor (SceneExecutionState) -> Void] = [:]
    private var waiters: [CheckedContinuation<SceneExecutionState, Never>] = []

    fileprivate init(_ state: SceneExecutionState) { self.state = state }
    @discardableResult
    func observe(_ receive: @escaping @MainActor (SceneExecutionState) -> Void) -> UUID {
        let token = UUID()
        if !state.phase.isTerminal { observers[token] = receive }
        receive(state)
        return token
    }
    func removeObserver(_ token: UUID) { observers.removeValue(forKey: token) }
    func cancel() { cancelAction?() }
    func result() async -> SceneExecutionState {
        if state.phase.isTerminal { return state }
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                if state.phase.isTerminal { continuation.resume(returning: state) }
                else { waiters.append(continuation) }
            }
        }, onCancel: { [weak self] in Task { @MainActor in self?.cancel() } })
    }
    fileprivate func publish(_ next: SceneExecutionState) {
        guard !state.phase.isTerminal else { return }
        state = next
        let callbacks = Array(observers.values)
        if next.phase.isTerminal {
            cancelAction = nil
            observers.removeAll()
            let pending = waiters
            waiters.removeAll()
            for waiter in pending { waiter.resume(returning: next) }
        }
        for callback in callbacks { callback(next) }
    }
}

enum SceneBindingPreparation: Equatable {
    case idle, refreshing
    case activating, creating
    case candidates([CustomEqualizer])
    case needsCreation
    case bound(RemoteEQBinding)
    case failed(SceneFailure)
}

/// Owned by the app, independent of a popover or management window lifetime.
@Observable @MainActor
final class SceneCoordinator {
    private(set) var scenes: [SceneDefinition] = []
    @ObservationIgnored private(set) var responseStyle = SceneResponseStyle.generic
    private(set) var status: SceneExecutionState?
    private(set) var bindingPreparation: SceneBindingPreparation = .idle
    /// Includes partial creation: createdCurve is not a ready binding until activation confirms.
    private(set) var bindingReceipt: CommandReceipt?
    private(set) var observation: SessionObservation?
    var isRunning: Bool { active != nil }

    @ObservationIgnored private let service: BudsCommandService
    @ObservationIgnored private let store: SceneStore
    @ObservationIgnored private let profile: () -> BudsProtocol.Profile?
    @ObservationIgnored private let now: () -> TimeInterval
    @ObservationIgnored private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    @ObservationIgnored private var sessionToken: UUID?
    @ObservationIgnored private var active: SceneRunHandle?
    @ObservationIgnored private var activeScene: SceneDefinition?
    @ObservationIgnored private var lease: DeviceWriteLease?
    @ObservationIgnored private var command: CommandHandle?
    @ObservationIgnored private var commandToken: UUID?
    @ObservationIgnored private var deadlineWork: DispatchWorkItem?
    @ObservationIgnored private var waitingForEQ = false
    @ObservationIgnored private var eqRefreshAt: TimeInterval = 0
    private var bindings: [UUID: RemoteEQBinding] = [:]
    @ObservationIgnored private var preparationScene: SceneDefinition?
    @ObservationIgnored private var preparationSession: UUID?
    @ObservationIgnored private var preparationGeneration: UInt64?
    @ObservationIgnored private var preparationStartedAt: TimeInterval = 0
    @ObservationIgnored private var preparationDeadline: DispatchWorkItem?
    @ObservationIgnored private var preparationIntent: BindingIntent?
    @ObservationIgnored private var bindingCommand: CommandHandle?
    @ObservationIgnored private var bindingCommandToken: UUID?
    @ObservationIgnored private var preparationID = UUID()
    @ObservationIgnored private var runObservers: [UUID: @MainActor (SceneExecutionState) -> Void] = [:]

    private enum BindingIntent { case activate(UInt8), create }

    /// 06 supplies { buds.supportsCustomEqualizer ? .encoAir5Pro : nil }.
    init(service: BudsCommandService, store: SceneStore = SceneStore(),
         profile: @escaping () -> BudsProtocol.Profile?,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }) {
        self.service = service
        self.store = store
        self.profile = profile
        self.now = now
        self.schedule = schedule
        sessionToken = service.observe { [weak self] in self?.receive($0) }
    }

    isolated deinit {
        deadlineWork?.cancel()
        preparationDeadline?.cancel()
        // App-owned for its lifetime; explicit shutdown also completes active waiters.
        if let sessionToken {
            let service = service
            Task { @MainActor in service.removeObserver(sessionToken) }
        }
    }

    func reload() async throws { scenes = try await store.load() }

    @discardableResult
    func observeRuns(_ receive: @escaping @MainActor (SceneExecutionState) -> Void) -> UUID {
        let token = UUID()
        runObservers[token] = receive
        return token
    }

    func removeRunObserver(_ token: UUID) { runObservers.removeValue(forKey: token) }

    private func observeForDiagnostics(_ run: SceneRunHandle) {
        run.observe { [weak self] state in
            guard let self else { return }
            for receive in Array(self.runObservers.values) { receive(state) }
        }
    }

    @discardableResult
    func save(_ scene: SceneDefinition, expectedRevision: Int? = nil) async throws -> SceneDefinition {
        if let error = scene.validationError { throw error }
        var normalized = scene
        normalized.name = scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = try await store.save(normalized, expectedRevision: expectedRevision)
        try await reload()
        return saved
    }

    func delete(id: UUID) async throws {
        try await store.delete(id: id)
        bindings.removeValue(forKey: id)
        try await reload()
    }

    func match(_ scene: SceneDefinition) -> SceneMatch {
        ScenePlanner.match(scene, observation: observation, binding: bindings[scene.id])
    }

    /// Readiness belongs to this scene and live session, not the last editor shown.
    func hasValidBinding(for scene: SceneDefinition) -> Bool {
        guard case .customSnapshot(let snapshot) = scene.eq else { return true }
        guard let binding = bindings[scene.id], let current = observation,
              current.connectionState == .ready,
              case .ready(let curves) = current.state.customEqualizerFeature else { return false }
        return binding.resolve(snapshot: snapshot, observation: current, curves: curves) != nil
    }

    @discardableResult
    func updateSnapshot(sceneID: UUID, expectedRevision: Int) async throws -> SceneDefinition {
        let saved = try await store.updateSnapshot(sceneID: sceneID, expectedRevision: expectedRevision)
        bindings.removeValue(forKey: sceneID)
        try await reload()
        return saved
    }

    /// Reads only. Even a single matching candidate is confirmed explicitly by the user.
    func prepareBinding(for scene: SceneDefinition) {
        beginBindingRead(for: scene, intent: nil)
    }

    /// Explicit user selection. Acceptance is not readiness; observe bindingPreparation/Receipt.
    @discardableResult
    func selectAndActivateBinding(for scene: SceneDefinition, curveID: UInt8) -> Bool {
        guard active == nil, bindingCommand == nil, preparationScene == scene,
              case .candidates(let candidates) = bindingPreparation,
              candidates.contains(where: { $0.id == curveID }) else { return false }
        return beginBindingRead(for: scene, intent: .activate(curveID))
    }

    /// Explicit creation only, never reached by apply or candidate discovery.
    /// A newly appeared identical curve returns candidates instead of creating a duplicate.
    @discardableResult
    func createAndActivateBinding(for scene: SceneDefinition) -> Bool {
        guard active == nil, bindingCommand == nil, preparationScene == scene,
              bindingPreparation == .needsCreation else { return false }
        return beginBindingRead(for: scene, intent: .create)
    }

    @discardableResult
    private func beginBindingRead(for scene: SceneDefinition, intent: BindingIntent?) -> Bool {
        guard active == nil, bindingCommand == nil, bindingPreparation != .refreshing else { return false }
        preparationDeadline?.cancel()
        guard scene.validationError == nil, case .customSnapshot = scene.eq else {
            bindingPreparation = .failed(.invalidScene); return false
        }
        guard profile() == .encoAir5Pro, let current = service.observation,
              current.connectionState == .ready else {
            bindingPreparation = .failed(.deviceNotReady); return false
        }
        preparationID = UUID()
        let id = preparationID
        preparationIntent = intent
        bindingReceipt = nil
        preparationScene = scene
        preparationSession = current.sessionID
        preparationGeneration = current.state.connectionGeneration
        preparationStartedAt = now()
        bindingPreparation = .refreshing
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.preparationID == id,
                      self.bindingPreparation == .refreshing || self.bindingCommand != nil else { return }
                self.bindingPreparation = .failed(.readbackTimeout)
                self.preparationIntent = nil
                self.bindingCommand?.cancel()
            }
        }
        preparationDeadline = work
        schedule(ScenePlanner.overallTimeout, work)
        if !service.refreshCustomEqualizer() {
            bindingPreparation = .failed(.readbackTimeout)
            preparationIntent = nil
            preparationDeadline?.cancel()
            return false
        }
        return true
    }

    /// The ID comes from the displayed full-list candidates; never substitute another ID.
    @discardableResult
    func confirmBinding(for scene: SceneDefinition, curveID: UInt8) -> Bool {
        guard active == nil, preparationScene == scene,
              case .candidates(let candidates) = bindingPreparation,
              candidates.contains(where: { $0.id == curveID }),
              let current = service.observation,
              current.connectionState == .ready, current.sessionID == preparationSession,
              current.state.connectionGeneration == preparationGeneration,
              let curves = fullReadback(current, since: preparationStartedAt),
              case .customSnapshot(let snapshot) = scene.eq, let draft = snapshot.draft,
              let chosen = curves.first(where: { $0.id == curveID }), chosen.hasSameContent(as: draft) else {
            bindingPreparation = .failed(.eqBindingStale); return false
        }
        guard chosen.isSelected else { return false }
        let binding = RemoteEQBinding(sessionID: current.sessionID,
            generation: current.state.connectionGeneration, curve: chosen, verifiedAt: now())
        bindings[scene.id] = binding
        bindingPreparation = .bound(binding)
        return true
    }

    @discardableResult
    func apply(_ scene: SceneDefinition, source: String = "panel") -> SceneRunHandle {
        if let active {
            if active.state.sceneID == scene.id && active.state.sceneRevision == scene.revision,
               active.state.source == source { return active }
            return rejected(scene, source: source, failure: .busy)
        }
        if bindingPreparation == .refreshing || bindingCommand != nil {
            return rejected(scene, source: source, failure: .busy)
        }
        if scene.validationError != nil { return rejected(scene, source: source, failure: .invalidScene) }
        guard profile() == .encoAir5Pro else { return rejected(scene, source: source, failure: .unsupported) }
        guard let current = service.observation, current.connectionState == .ready else {
            return rejected(scene, source: source, failure: .deviceNotReady)
        }
        let state = SceneExecutionState(scene: scene, source: source, sessionID: current.sessionID,
            generation: current.state.connectionGeneration, acceptedAt: now())
        let run = SceneRunHandle(state)
        responseStyle = SceneResponseStyle(scene)
        observeForDiagnostics(run)
        active = run
        activeScene = scene
        status = state
        run.cancelAction = { [weak self, weak run] in
            if let run { self?.cancel(run) }
        }
        guard let acquired = service.acquireWriteLease() else { seal(run, failure: .busy); return run }
        lease = acquired
        let work = DispatchWorkItem { [weak self, weak run] in
            MainActor.assumeIsolated {
                guard let self, let run, self.active === run else { return }
                self.seal(run, failure: .readbackTimeout)
            }
        }
        deadlineWork = work
        schedule(max(0, state.deadline - now()), work)
        if case .customSnapshot = scene.eq {
            waitingForEQ = true
            eqRefreshAt = now()
            if !service.refreshCustomEqualizer() { seal(run, failure: .readbackTimeout) }
        } else { installPlan(run, scene: scene, curve: nil) }
        return run
    }

    func cancel() {
        if let active { active.cancel() }
        else if let bindingCommand {
            // Same service semantics: unsent is removed; sent waits for the real
            // confirmation window and retains any already-created curve.
            bindingCommand.cancel()
        } else if bindingPreparation == .refreshing {
            preparationIntent = nil
            preparationDeadline?.cancel()
            bindingPreparation = .failed(.cancelled)
        }
    }

    /// Called only when the app owner is being torn down, never on management-window close.
    func shutdown() {
        if let active { seal(active, failure: .deviceNotReady) }
        preparationDeadline?.cancel()
        preparationID = UUID()
        preparationIntent = nil
        if let bindingCommandToken { bindingCommand?.removeObserver(bindingCommandToken) }
        bindingCommand?.cancel()
        bindingCommand = nil
        bindingCommandToken = nil
        bindingPreparation = .failed(.deviceNotReady)
        if let sessionToken { service.removeObserver(sessionToken) }
        sessionToken = nil
    }

    private func rejected(_ scene: SceneDefinition, source: String, failure: SceneFailure) -> SceneRunHandle {
        var state = SceneExecutionState(scene: scene, source: source,
            sessionID: observation?.sessionID, generation: observation?.state.connectionGeneration, acceptedAt: now())
        state.finish(failure: failure)
        if active == nil { status = state }
        let run = SceneRunHandle(state)
        observeForDiagnostics(run)
        return run
    }

    private func receive(_ current: SessionObservation?) {
        let changed = observation?.sessionID != current?.sessionID
            || observation?.state.connectionGeneration != current?.state.connectionGeneration
        observation = current
        if changed || current?.connectionState != .ready {
            bindings.removeAll()
            if preparationScene != nil { bindingPreparation = .failed(.deviceNotReady) }
        }
        if bindingPreparation == .refreshing, let current {
            if current.sessionID != preparationSession || current.state.connectionGeneration != preparationGeneration
                || current.connectionState != .ready {
                bindingPreparation = .failed(.deviceNotReady)
            } else if case .failed = current.state.customEqualizerFeature {
                bindingPreparation = .failed(.readbackTimeout)
            } else if let curves = fullReadback(current, since: preparationStartedAt),
                      let scene = preparationScene, case .customSnapshot(let snapshot) = scene.eq,
                      let draft = snapshot.draft {
                let candidates = curves.filter { $0.hasSameContent(as: draft) }
                let intent = preparationIntent
                preparationIntent = nil
                if let intent {
                    startBindingCommand(scene: scene, intent: intent, current: current, candidates: candidates)
                } else {
                    bindingPreparation = candidates.isEmpty ? .needsCreation : .candidates(candidates)
                    preparationDeadline?.cancel()
                }
            }
        }
        guard let run = active else { return }
        guard let current, current.connectionState == .ready,
              current.sessionID == run.state.sessionID,
              current.state.connectionGeneration == run.state.generation else {
            seal(run, failure: .deviceNotReady); return
        }
        guard now() < run.state.deadline else { seal(run, failure: .readbackTimeout); return }
        guard waitingForEQ, let scene = activeScene else { return }
        if case .failed = current.state.customEqualizerFeature { seal(run, failure: .readbackTimeout); return }
        guard let curves = fullReadback(current, since: eqRefreshAt) else { return }
        waitingForEQ = false
        guard case .customSnapshot(let snapshot) = scene.eq,
              let binding = bindings[scene.id],
              let curve = binding.resolve(snapshot: snapshot, observation: current, curves: curves) else {
            seal(run, failure: .eqBindingStale); return
        }
        bindings[scene.id] = RemoteEQBinding(sessionID: current.sessionID,
            generation: current.state.connectionGeneration, curve: curve, verifiedAt: now())
        installPlan(run, scene: scene, curve: curve)
    }

    private func startBindingCommand(scene: SceneDefinition, intent: BindingIntent,
                                     current: SessionObservation,
                                     candidates: [CustomEqualizer]) {
        guard active == nil, now() < preparationStartedAt + ScenePlanner.overallTimeout,
              case .customSnapshot(let snapshot) = scene.eq, let draft = snapshot.draft else {
            bindingPreparation = .failed(.readbackTimeout); return
        }
        let command: BudsCommand
        switch intent {
        case .activate(let id):
            guard let chosen = candidates.first(where: { $0.id == id }) else {
                bindingPreparation = .failed(.eqBindingStale)
                preparationDeadline?.cancel()
                return
            }
            if chosen.isSelected {
                bindConfirmed(scene, curve: chosen, observation: current)
                return
            }
            bindingPreparation = .activating
            command = .manageCustomEqualizer(.update, baseline: chosen, target: chosen)
        case .create:
            guard candidates.isEmpty else {
                bindingPreparation = .candidates(candidates)
                preparationDeadline?.cancel()
                return
            }
            bindingPreparation = .creating
            command = .createAndActivate(draft)
        }
        let handle = service.submit(command, source: "scene-preconfiguration",
            overallTimeout: preparationStartedAt + ScenePlanner.overallTimeout - now())
        bindingCommand = handle
        let id = preparationID
        let token = handle.observe { [weak self, weak handle] receipt in
            guard let self, let handle, self.bindingCommand === handle,
                  self.preparationID == id else { return }
            self.bindingReceipt = receipt
            guard receipt.stage == .terminal else { return }
            self.bindingCommand = nil
            self.bindingCommandToken = nil
            self.preparationDeadline?.cancel()
            // A timeout/session change already sealed this preparation.
            guard self.bindingPreparation == .activating || self.bindingPreparation == .creating else { return }
            guard receipt.result == .confirmed, receipt.activationConfirmed,
                  let observation = self.service.observation,
                  observation.connectionState == .ready,
                  observation.sessionID == self.preparationSession,
                  observation.state.connectionGeneration == self.preparationGeneration,
                  case .ready(let latest) = observation.state.customEqualizerFeature else {
                self.bindingPreparation = .failed(self.failureFor(receipt.errorCode)); return
            }
            let targetID: UInt8?
            switch intent {
            case .activate(let chosenID): targetID = chosenID
            case .create: targetID = receipt.createdCurve?.id
            }
            guard let targetID, let selected = latest.first(where: { $0.id == targetID && $0.isSelected }),
                  selected.hasSameContent(as: draft) else {
                self.bindingPreparation = .failed(.eqBindingStale); return
            }
            self.bindConfirmed(scene, curve: selected, observation: observation)
        }
        if bindingCommand === handle { bindingCommandToken = token }
        else { handle.removeObserver(token) }
    }

    private func bindConfirmed(_ scene: SceneDefinition, curve: CustomEqualizer,
                               observation: SessionObservation) {
        let binding = RemoteEQBinding(sessionID: observation.sessionID,
            generation: observation.state.connectionGeneration, curve: curve, verifiedAt: now())
        bindings[scene.id] = binding
        bindingPreparation = .bound(binding)
        preparationDeadline?.cancel()
    }

    private func fullReadback(_ current: SessionObservation, since: TimeInterval) -> [CustomEqualizer]? {
        guard case .ready(let curves) = current.state.customEqualizerFeature,
              let evidence = current.features[.equalizer], evidence.source == .readback,
              evidence.sessionID == current.sessionID, evidence.generation == current.state.connectionGeneration,
              evidence.observedAt >= since, case .customEqualizers(let read) = evidence.value,
              read == curves else { return nil }
        return curves
    }

    private func installPlan(_ run: SceneRunHandle, scene: SceneDefinition, curve: CustomEqualizer?) {
        guard active === run, let current = service.observation else { return }
        do {
            let plan = try ScenePlanner.plan(scene, observation: current, boundCurve: curve, now: now())
            var state = run.state
            state.install(plan)
            publish(run, state)
            advance(run)
        } catch { seal(run, failure: .eqBindingStale) }
    }

    private func advance(_ run: SceneRunHandle) {
        guard active === run, !run.state.phase.isTerminal else { return }
        guard now() < run.state.deadline else { seal(run, failure: .readbackTimeout); return }
        if run.state.cancelRequested { seal(run, cancelled: true); return }
        guard let index = run.state.nextStep else {
            if let scene = activeScene,
               ScenePlanner.match(scene, observation: service.observation, binding: bindings[scene.id]) != .matching {
                seal(run, failure: .differentState)
            } else { seal(run) }
            return
        }
        guard let current = service.observation, current.connectionState == .ready,
              current.sessionID == run.state.sessionID,
              current.state.connectionGeneration == run.state.generation else {
            seal(run, failure: .deviceNotReady); return
        }
        var state = run.state
        state.update(step: index, phase: .queued)
        publish(run, state)
        // An observer may synchronously cancel after seeing queued.
        guard active === run, !run.state.cancelRequested else { return }
        let handle = service.submit(commandFor(state.steps[index].action), source: state.source,
            lease: lease, overallTimeout: state.deadline - now())
        command = handle
        let token = handle.observe { [weak self, weak run, weak handle] receipt in
            guard let self, let run, let handle, self.active === run, self.command === handle else { return }
            self.receive(receipt, run: run, index: index)
        }
        if command === handle, !run.state.phase.isTerminal { commandToken = token }
        else { handle.removeObserver(token) }
    }

    private func receive(_ receipt: CommandReceipt, run: SceneRunHandle, index: Int) {
        guard !run.state.phase.isTerminal else { return }
        var state = run.state
        switch receipt.stage {
        case .accepted, .queued: state.update(step: index, phase: .queued)
        case .sent: state.update(step: index, phase: .sent, wasSent: true)
        case .terminal:
            let outcome = receipt.executionResult ?? receipt.result
            let phase: SceneStepPhase
            switch outcome {
            case .confirmed, .alreadySatisfied: phase = .confirmed
            case .unconfirmed: phase = .unconfirmed
            case .cancelled where !receipt.wasSent: phase = .skipped
            default: phase = .failed
            }
            state.update(step: index, phase: phase, wasSent: receipt.wasSent,
                failure: phase == .confirmed ? nil : failureFor(receipt.errorCode))
        }
        publish(run, state)
        guard active === run, receipt.stage == .terminal else { return }
        if let commandToken { command?.removeObserver(commandToken) }
        command = nil
        commandToken = nil
        if state.cancelRequested || receipt.result == .cancelled { seal(run, cancelled: true) }
        else if state.steps[index].isSatisfied { advance(run) }
        else { seal(run, failure: failureFor(receipt.errorCode)) }
    }

    private func cancel(_ run: SceneRunHandle) {
        guard active === run else { return }
        var state = run.state
        state.requestCancel()
        publish(run, state)
        if let command { command.cancel() }
        else { seal(run, cancelled: true) }
    }

    private func seal(_ run: SceneRunHandle, failure: SceneFailure? = nil, cancelled: Bool = false) {
        guard active === run, !run.state.phase.isTerminal else { return }
        var state = run.state
        if case .running(let index) = state.phase, state.steps[index].phase == .sent {
            state.update(step: index, phase: .unconfirmed, wasSent: true, failure: failure)
        }
        let finalFailure = cancelled ? (state.wasSent ? SceneFailure.cancelledAfterSend : .cancelled) : failure
        state.finish(failure: finalFailure, cancelled: cancelled)
        let pending = command
        let heldLease = lease
        if let commandToken { pending?.removeObserver(commandToken) }
        deadlineWork?.cancel()
        deadlineWork = nil
        command = nil
        commandToken = nil
        lease = nil
        waitingForEQ = false
        activeScene = nil
        active = nil
        // Seal first: synchronous cancellation and delayed receipts cannot revive the run.
        status = state
        run.publish(state)
        pending?.cancel()
        if let heldLease {
            if let pending, pending.receipt.stage != .terminal {
                let service = service
                pending.observe { receipt in
                    if receipt.stage == .terminal { service.releaseWriteLease(heldLease) }
                }
            } else { service.releaseWriteLease(heldLease) }
        }
    }

    private func publish(_ run: SceneRunHandle, _ state: SceneExecutionState) {
        status = state
        run.publish(state)
    }

    private func commandFor(_ action: SceneAction) -> BudsCommand {
        switch action {
        case .equalizer(let preset): return .equalizer(preset)
        case .customEqualizer(let curve): return .customEqualizer(curve, gains: curve.gains)
        case .noise(let mode): return .noise(mode)
        case .ancLevel(let level): return .ancLevel(level)
        case .gameMode(let enabled): return .gameMode(enabled)
        }
    }

    private func failureFor(_ code: CommandErrorCode?) -> SceneFailure {
        switch code {
        case .deviceNotReady, .userDisconnected: return .deviceNotReady
        case .busy: return .busy
        case .unsupported: return .unsupported
        case .eqBindingStale: return .eqBindingStale
        case .differentState: return .differentState
        case .sendFailed: return .sendFailed
        case .cancelled: return .cancelled
        case .cancelledAfterSend: return .cancelledAfterSend
        default: return .readbackTimeout
        }
    }
}
