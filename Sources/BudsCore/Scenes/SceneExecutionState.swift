import Foundation

public enum SceneRunPhase: Equatable, Sendable {
    case idle, preflight, running(Int), completed, partial, failed, cancelled
    public var isTerminal: Bool {
        switch self {
        case .completed, .partial, .failed, .cancelled: return true
        default: return false
        }
    }
}

public enum SceneStepPhase: Equatable, Sendable {
    case planned, unchanged, queued, sent, confirmed, unconfirmed, failed, skipped
}

public enum SceneFailure: String, Equatable, Sendable {
    case invalidScene = "STORAGE_INVALID"
    case deviceNotReady = "DEVICE_NOT_READY"
    case unsupported = "UNSUPPORTED"
    case busy = "BUSY"
    case eqBindingStale = "EQ_BINDING_STALE"
    case readbackTimeout = "READBACK_TIMEOUT"
    case differentState = "DIFFERENT_STATE"
    case sendFailed = "SEND_FAILED"
    case cancelled = "CANCELLED"
    case cancelledAfterSend = "CANCELLED_AFTER_SEND"
}

public struct SceneStepExecution: Equatable, Sendable {
    public let action: SceneAction
    public var phase: SceneStepPhase
    public var wasSent = false
    public var failure: SceneFailure?
    public var isSatisfied: Bool { phase == .confirmed || phase == .unchanged }
}

/// Pure, one-way state transitions. Transport receipts are mapped by the coordinator.
public struct SceneExecutionState: Equatable, Sendable {
    public let requestID: UUID
    public let sceneID: UUID
    public let sceneRevision: Int
    public let source: String
    public let sessionID: UUID?
    public let generation: UInt64?
    public let acceptedAt: TimeInterval
    public let deadline: TimeInterval
    public private(set) var phase: SceneRunPhase = .preflight
    public private(set) var steps: [SceneStepExecution] = []
    public private(set) var failure: SceneFailure?
    public private(set) var cancelRequested = false

    public init(requestID: UUID = UUID(), scene: SceneDefinition, source: String,
                sessionID: UUID?, generation: UInt64?, acceptedAt: TimeInterval) {
        self.requestID = requestID
        self.sceneID = scene.id
        self.sceneRevision = scene.revision
        self.source = source
        self.sessionID = sessionID
        self.generation = generation
        self.acceptedAt = acceptedAt
        self.deadline = acceptedAt + ScenePlanner.overallTimeout
    }

    public var completedCount: Int { steps.filter(\.isSatisfied).count }
    public var wasSent: Bool { steps.contains(where: \.wasSent) }
    public var nextStep: Int? { steps.firstIndex(where: { $0.phase == .planned }) }

    public mutating func install(_ plan: [ScenePlannedStep]) {
        guard phase == .preflight else { return }
        steps = plan.map { SceneStepExecution(action: $0.action, phase: $0.unchanged ? .unchanged : .planned) }
    }

    public mutating func update(step index: Int, phase stepPhase: SceneStepPhase,
                                wasSent: Bool = false, failure: SceneFailure? = nil) {
        guard !phase.isTerminal, steps.indices.contains(index),
              !steps[index].isSatisfied, steps[index].phase != .skipped else { return }
        phase = .running(index)
        steps[index].phase = stepPhase
        steps[index].wasSent = steps[index].wasSent || wasSent
        steps[index].failure = failure
    }

    public mutating func requestCancel() { if !phase.isTerminal { cancelRequested = true } }

    public mutating func finish(failure: SceneFailure? = nil, cancelled: Bool = false) {
        guard !phase.isTerminal else { return }
        self.failure = failure
        for index in steps.indices where steps[index].phase == .planned || steps[index].phase == .queued {
            steps[index].phase = .skipped
        }
        if cancelled { phase = .cancelled }
        else if failure != nil { phase = completedCount > 0 ? .partial : .failed }
        else { phase = .completed }
    }
}
