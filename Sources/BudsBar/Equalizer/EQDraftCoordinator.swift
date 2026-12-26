import BudsCore
import Foundation

/// Content deliberately excludes the earbud's ID and selected presentation metadata.
struct EQDraftContent: Equatable {
    var name: String
    var frequencies: [UInt16]
    var gains: [Int8]
    init(_ curve: CustomEqualizer) {
        name = curve.name; frequencies = curve.frequencies; gains = curve.gains
    }
    var localCurve: CustomEqualizer? {
        guard frequencies == CustomEqualizer.bandFrequencies, EQExchangeCodec.validName(name) else { return nil }
        return CustomEqualizer.newCurve(name: name).replacingGains(gains)
    }
}

struct EQDraftCoordinator {
    private(set) var base: EQDraftContent?
    private(set) var remote: CustomEqualizer?
    var draft: EQDraftContent?
    private(set) var remoteID: UInt8?
    private(set) var isNew = false
    private(set) var conflict = false
    private var savedContent: EQDraftContent?

    var isDirty: Bool { draft != nil && (isNew || draft != base) }
    var needsDepartureDecision: Bool { (isDirty || conflict) && draft != nil && draft != savedContent }
    var target: CustomEqualizer? {
        guard let draft, let local = draft.localCurve else { return nil }
        guard !isNew, let remote else { return local }
        return remote.renamed(local.name).replacingGains(local.gains)
    }

    mutating func load(_ curve: CustomEqualizer?) {
        remote = curve; remoteID = curve?.id; base = curve.map(EQDraftContent.init)
        draft = base; isNew = false; conflict = false; savedContent = nil
    }

    mutating func startLocal(_ curve: CustomEqualizer, alreadySaved: Bool = false) {
        load(nil)
        draft = EQDraftContent(curve); isNew = true
        if alreadySaved { savedContent = draft }
    }

    mutating func markSaved() { savedContent = draft }
    mutating func forgetLocalSave() { savedContent = nil }

    mutating func observe(_ curves: [CustomEqualizer]) {
        guard !isNew, let remoteID else { return }
        let latest = curves.first { $0.id == remoteID }
        remote = latest
        let content = latest.map(EQDraftContent.init)
        if content != base {
            // Once frozen, only an explicit choice may resolve the conflict.
            if isDirty || conflict { conflict = true }
            else { base = content; draft = content }
        }
    }

    /// Called only after the explicit discard confirmation.
    mutating func loadRemoteDiscardingDraft() { load(remote) }

    /// Keep editing as a pure local/new draft when its earbud slot has disappeared.
    mutating func keepAsLocalDraft() {
        let content = draft
        load(nil); draft = content; isNew = content != nil
    }

    /// The UI shows the latest remote content, then asks the user to review it.
    /// This rebases the draft, but does not submit; the next click reads again.
    mutating func approveLatestForOverwrite() -> Bool {
        guard let remote else { return false }
        base = EQDraftContent(remote); conflict = false
        return true
    }

    mutating func prepareSubmission(latest: [CustomEqualizer]) -> (baseline: CustomEqualizer?, target: CustomEqualizer)? {
        observe(latest)
        guard !conflict, let target, isNew || remote != nil else { return nil }
        return (isNew ? nil : remote, target)
    }
}

/// Wait for a full readback in the fixed session, not an unsolicited report or
/// the cached list. Uses the existing query/observer path and bounded waiting.
@MainActor
final class EQDraftReadback {
    enum ReadError: LocalizedError {
        case unavailable, failed, timeout
        var errorDescription: String? {
            switch self {
            case .unavailable: return L10n.t("耳机会话已变化或控制通道未就绪；草稿已保留。")
            case .failed: return L10n.t("最新曲线读取失败；未发送设置，草稿已保留。")
            case .timeout: return L10n.t("最新曲线读取超时；未发送设置，草稿已保留。")
            }
        }
    }
    private let service: BudsCommandService
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var token: UUID?
    private var timeout: DispatchWorkItem?
    private var continuation: CheckedContinuation<[CustomEqualizer], Error>?
    private var sawLoading = false

    init(service: BudsCommandService,
         schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }) { self.service = service; self.schedule = schedule }

    func read() async throws -> [CustomEqualizer] {
        guard let initial = service.observation, initial.connectionState == .ready else { throw ReadError.unavailable }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let token = service.observe { [weak self] snapshot in
                guard let self, self.continuation != nil else { return }
                guard let snapshot, snapshot.sessionID == initial.sessionID,
                      snapshot.state.connectionGeneration == initial.state.connectionGeneration,
                      snapshot.connectionState == .ready else {
                    self.finish(.failure(ReadError.unavailable)); return
                }
                switch snapshot.state.customEqualizerFeature {
                case .loading: self.sawLoading = true
                case .ready(let curves):
                    if self.sawLoading, let observation = snapshot.features[.equalizer],
                       observation.source == .readback,
                       case .customEqualizers(let read) = observation.value, read == curves {
                        self.finish(.success(curves))
                    }
                case .failed: if self.sawLoading { self.finish(.failure(ReadError.failed)) }
                case .unknown, .unsupported: if self.sawLoading { self.finish(.failure(ReadError.unavailable)) }
                }
            }
            self.token = token
            if self.continuation == nil { service.removeObserver(token); self.token = nil; return }
            let work = DispatchWorkItem { [weak self] in self?.finish(.failure(ReadError.timeout)) }
            timeout = work
            schedule(15, work)
            if !service.refreshCustomEqualizer() { finish(.failure(ReadError.unavailable)) }
        }
    }

    private func finish(_ result: Result<[CustomEqualizer], Error>) {
        guard let continuation else { return }
        self.continuation = nil
        if let token { service.removeObserver(token) }
        token = nil; timeout?.cancel(); timeout = nil
        continuation.resume(with: result)
    }
}
