import Foundation

public enum ControlFeature: Hashable, Sendable { case noise, equalizer, gameMode }

public enum OperationTarget: Equatable, Sendable {
    case noise(NoiseMode, ANCLevel?)
    case equalizer(EQPreset)
    case customEqualizer(CustomEqualizer)
    case customEQManagement(CustomEQAction, CustomEqualizer, Set<UInt8>)
    case gameMode(Bool)
}

public enum OperationPhase: Equatable, Sendable {
    case queued, sent, confirmed, differentState, timedOut, sendFailed, cancelled

    public var isPending: Bool { self == .queued || self == .sent }

    public var message: String? {
        switch self {
        case .differentState: return L10n.t("耳机返回的状态与请求不同，请重新读取后确认")
        case .timedOut: return L10n.t("未能确认设置结果，请重新读取或手动重试")
        case .sendFailed: return L10n.t("设置未能发送")
        case .cancelled: return L10n.t("连接已中断，设置结果未确认")
        default: return nil
        }
    }
}

public struct FeatureOperation: Equatable, Sendable {
    public var requestID: UUID? = nil
    public var queuedCommandID: UInt64? = nil
    public let id: UInt64
    public let generation: UInt64
    public let target: OperationTarget
    public var phase: OperationPhase
    public var sentAt: TimeInterval?
    public var deadline: TimeInterval?
}

public enum ObservationSource: Equatable, Sendable { case report, readback }

public enum FeatureObservationValue: Equatable, Sendable {
    case noise(NoiseMode, ANCLevel?)
    case equalizer(EQPreset)
    case customEqualizers([CustomEqualizer])
    case unknownEqualizer(UInt8)
    case gameMode(Bool)
}

public struct FeatureObservation: Equatable, Sendable {
    public let value: FeatureObservationValue
    public let source: ObservationSource
    public let sessionID: UUID
    public let generation: UInt64
    public let observedAt: TimeInterval
}

public struct SessionObservation: Sendable {
    public let sessionID: UUID
    public let connectionState: SessionState
    public let intent: ConnectionIntent
    public let state: EarbudsState
    public let features: [ControlFeature: FeatureObservation]
}
