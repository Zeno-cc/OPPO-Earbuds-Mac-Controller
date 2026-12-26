import AppKit
import BudsCore
import Observation
import SwiftUI

enum SceneEditorTemplate: String, CaseIterable, Identifiable {
    case focus, music, game, conversation
    var id: String { rawValue }
    var title: String {
        switch self {
        case .focus: return L10n.t("专注")
        case .music: return L10n.t("听歌（先选择 EQ）")
        case .game: return L10n.t("游戏")
        case .conversation: return L10n.t("交流")
        }
    }
    func make(order: Int) -> SceneDefinition {
        switch self {
        case .focus: return SceneDefinition(name: L10n.t("专注"), icon: "moon.fill", order: order,
            noise: .ancLevel(.max), gameMode: .enabled(false))
        case .music: return SceneDefinition(name: L10n.t("听歌"), icon: "music.note", order: order, gameMode: .enabled(false))
        case .game: return SceneDefinition(name: L10n.t("游戏"), icon: "gamecontroller", order: order, gameMode: .enabled(true))
        case .conversation: return SceneDefinition(name: L10n.t("交流"), icon: "person.2", order: order, noise: .mode(.transparency))
        }
    }
}

enum SceneEditorDestination: Equatable {
    case scene(UUID), new(SceneEditorTemplate?), copy(UUID), delete(UUID), close
}
enum SceneEditorUnsavedChoice { case save, discard, keepEditing }

/// Hashable selection projects the existing persisted target without changing its model.
enum SceneEditorNoiseChoice: String, CaseIterable, Identifiable {
    case keep, off, transparency, anc, max, moderate, mild, smart
    var id: String { rawValue }
    var target: SceneNoiseTarget {
        switch self {
        case .keep: return .keep
        case .off: return .mode(.off)
        case .transparency: return .mode(.transparency)
        case .anc: return .mode(.noiseCancellation)
        case .max: return .ancLevel(.max)
        case .moderate: return .ancLevel(.moderate)
        case .mild: return .ancLevel(.mild)
        case .smart: return .ancLevel(.smart)
        }
    }
    var title: String {
        switch target {
        case .keep: return L10n.t("保持不变")
        case .mode(let mode): return mode == .noiseCancellation ? L10n.t("仅进入降噪（不指定强度）") : mode.label
        case .ancLevel(let level): return level.label
        }
    }
    init(target: SceneNoiseTarget) { self = Self.allCases.first(where: { $0.target == target }) ?? .keep }
}

enum SceneEditorGameChoice: String, CaseIterable, Identifiable {
    case keep, on, off
    var id: String { rawValue }
    var title: String { self == .keep ? L10n.t("保持不变") : self == .on ? L10n.t("开启") : L10n.t("关闭") }
    var target: SceneGameModeTarget { self == .keep ? .keep : .enabled(self == .on) }
    init(target: SceneGameModeTarget) { self = Self.allCases.first(where: { $0.target == target }) ?? .keep }
}

/// Only local drafts and management workflow live here. Device truth stays in the coordinator.
@Observable @MainActor
final class SceneEditorModel {
    let coordinator: SceneCoordinator
    private(set) var baseline: SceneDefinition?
    var draft: SceneDefinition?
    private(set) var schemes: [LocalEqualizerScheme] = []
    private(set) var readOnlyReason: String?
    private(set) var localBusy = false
    private(set) var message: String?
    private(set) var error: String?
    private(set) var pendingDestination: SceneEditorDestination?
    private(set) var deleteCandidate: UUID?
    private(set) var requiresMusicEQ = false
    private(set) var preparationTarget: SceneDefinition?
    @ObservationIgnored private let library: LocalEqualizerStore
    @ObservationIgnored private let deviceWriteBusy: () -> Bool
    @ObservationIgnored var closeWindow: (() -> Void)?
    @ObservationIgnored private var recoveryID: UInt8?
    private var createdResults: [UUID: CreatedResult] = [:]

    private struct CreatedResult {
        let eq: SceneEQTarget
        let curve: CustomEqualizer
    }

    init(coordinator: SceneCoordinator, library: LocalEqualizerStore = LocalEqualizerStore(),
         deviceWriteBusy: @escaping () -> Bool) {
        self.coordinator = coordinator
        self.library = library
        self.deviceWriteBusy = deviceWriteBusy
    }

    var scenes: [SceneDefinition] {
        coordinator.scenes.sorted { $0.order == $1.order ? $0.id.uuidString < $1.id.uuidString : $0.order < $1.order }
    }
    var isDirty: Bool { draft != nil && draft != baseline }
    var localFeedback: String? {
        isDirty ? L10n.t("草稿有未保存的更改；保存只写入 Mac，不应用耳机。") : message
    }
    var connected: Bool { coordinator.observation?.connectionState == .ready }
    var preparationBusy: Bool {
        switch coordinator.bindingPreparation {
        case .refreshing, .activating, .creating: return true
        default: return false
        }
    }
    var validationMessage: String? {
        guard let draft else { return nil }
        if requiresMusicEQ && draft.eq == .keep { return L10n.t("听歌模板请先选择预设或本地 EQ 方案。") }
        switch draft.validationError {
        case .invalidName: return L10n.t("名称去除首尾空白后须为 1–24 个字符。")
        case .allKeep: return L10n.t("至少选择一项设置，不能全部保持不变。")
        case .invalidEQSnapshot: return L10n.t("EQ 快照无效，请重新选择本地方案。")
        case .invalidMetadata: return L10n.t("请选择图标，并重新载入场景版本。")
        case .unsupportedProfile: return L10n.t("场景仅支持 Air5 Pro。")
        case nil: return nil
        }
    }
    var canSave: Bool { draft != nil && validationMessage == nil && readOnlyReason == nil && !localBusy }
    var customEQReady: Bool {
        guard let draft else { return false }
        if case .customSnapshot = draft.eq { return coordinator.hasValidBinding(for: draft) }
        return true
    }
    var deviceWriteBlocked: Bool { deviceWriteBusy() }
    var canApply: Bool {
        canSave && connected && customEQReady && !coordinator.isRunning && !preparationBusy && !deviceWriteBlocked
    }
    var currentPreparation: Bool { preparationTarget == draft && draft != nil }
    var createdCurve: CustomEqualizer? {
        guard let draft, let result = createdResults[draft.id], result.eq == draft.eq else { return nil }
        return result.curve
    }
    var sourceStatus: SceneStore.SourceStatus? {
        guard let draft, case .customSnapshot(let snapshot) = draft.eq else { return nil }
        return SceneStore.sourceStatus(snapshot, schemes: schemes)
    }

    func load() async {
        guard !localBusy else { return }
        localBusy = true
        defer { localBusy = false }
        do {
            let snapshot = try await library.snapshot()
            schemes = snapshot.library.schemes
            readOnlyReason = snapshot.readOnlyReason
            try await coordinator.reload()
            if draft == nil, let first = scenes.first { select(first) }
        } catch { self.error = error.localizedDescription }
    }

    func request(_ destination: SceneEditorDestination) {
        guard !localBusy else { error = L10n.t("正在保存本地更改，请稍候。"); return }
        if case .scene(let id) = destination, draft?.id == id { return }
        if isDirty { pendingDestination = destination }
        else { perform(destination) }
    }

    func resolveUnsaved(_ choice: SceneEditorUnsavedChoice) async {
        guard let destination = pendingDestination else { return }
        switch choice {
        case .keepEditing: pendingDestination = nil
        case .discard:
            pendingDestination = nil
            draft = baseline
            perform(destination)
        case .save:
            guard await save(), pendingDestination == destination else { return }
            pendingDestination = nil
            perform(destination)
        }
    }

    func escape() {
        if pendingDestination != nil { pendingDestination = nil }
        else if deleteCandidate != nil { deleteCandidate = nil }
        else { request(.close) }
    }
    func saveShortcut() async {
        if pendingDestination != nil { await resolveUnsaved(.save) }
        else { _ = await save() }
    }

    private func perform(_ destination: SceneEditorDestination) {
        error = nil
        message = nil
        switch destination {
        case .scene(let id):
            if let scene = scenes.first(where: { $0.id == id }) { select(scene) }
        case .new(let template):
            baseline = nil
            let order = (scenes.map(\.order).max() ?? -1) + 1
            draft = template?.make(order: order) ?? SceneDefinition(name: "", order: order)
            requiresMusicEQ = template == .music
            preparationTarget = nil
        case .copy(let id):
            guard let scene = scenes.first(where: { $0.id == id }) else { return }
            baseline = nil
            draft = SceneDefinition(name: String(scene.name.prefix(21)) + L10n.t(" 副本"), icon: scene.icon,
                order: (scenes.map(\.order).max() ?? -1) + 1, noise: scene.noise, eq: scene.eq, gameMode: scene.gameMode)
            requiresMusicEQ = false
            preparationTarget = nil
            message = L10n.t("副本尚未保存；保存只写入 Mac。")
        case .delete(let id): deleteCandidate = id
        case .close: closeWindow?()
        }
    }

    private func select(_ scene: SceneDefinition) {
        baseline = scene
        draft = scene
        requiresMusicEQ = false
        preparationTarget = nil
    }

    @discardableResult
    func save(apply: Bool = false) async -> Bool {
        guard canSave, let submitted = draft else { error = validationMessage ?? readOnlyReason; return false }
        if apply && !canApply { error = L10n.t("请先连接 Air5 Pro，并完成自定义 EQ 预配置。"); return false }
        localBusy = true
        error = nil
        defer { localBusy = false }
        do {
            let saved = try await coordinator.save(submitted, expectedRevision: baseline?.revision)
            baseline = saved
            draft = saved
            requiresMusicEQ = false
            message = L10n.t("已保存到 Mac。")
            if apply {
                guard connected, customEQReady else {
                    error = L10n.t("已保存到 Mac；连接或 EQ 绑定已变化，未应用到耳机。")
                    return true
                }
                let run = coordinator.apply(saved, source: "scene-manager")
                if let failure = run.state.failure { error = ScenePresentation.failure(failure) }
            }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func cancelDeletion() { deleteCandidate = nil }
    func deleteConfirmed() async {
        guard let id = deleteCandidate, !localBusy, readOnlyReason == nil else { return }
        localBusy = true
        defer { localBusy = false }
        do {
            try await coordinator.delete(id: id)
            createdResults.removeValue(forKey: id)
            deleteCandidate = nil
            if draft?.id == id {
                baseline = nil
                draft = nil
                if let first = scenes.first { select(first) }
            }
            message = L10n.t("场景已从 Mac 删除，耳机曲线保留。")
        } catch { self.error = error.localizedDescription }
    }

    func setFavorite(_ id: UUID, _ favorite: Bool) async {
        guard !localBusy, readOnlyReason == nil, var scene = scenes.first(where: { $0.id == id }) else { return }
        scene.isFavorite = favorite
        await saveMetadata([scene])
    }

    func move(_ id: UUID, by offset: Int) async {
        var ordered = scenes
        guard !localBusy, readOnlyReason == nil, let index = ordered.firstIndex(where: { $0.id == id }),
              ordered.indices.contains(index + offset) else { return }
        ordered.swapAt(index, index + offset)
        let edits = ordered.enumerated().compactMap { index, scene -> SceneDefinition? in
            guard scene.order != index else { return nil }
            var value = scene
            value.order = index
            return value
        }
        await saveMetadata(edits)
    }

    private func saveMetadata(_ values: [SceneDefinition]) async {
        localBusy = true
        defer { localBusy = false }
        do {
            for value in values {
                let saved = try await coordinator.save(value, expectedRevision: value.revision)
                if draft?.id == saved.id {
                    draft?.order = saved.order
                    draft?.isFavorite = saved.isFavorite
                    // Metadata has committed a new revision. Rebase that version
                    // while retaining any genuinely unsaved content in the draft.
                    draft?.revision = saved.revision
                    baseline = saved
                }
            }
            message = L10n.t("列表已保存到 Mac。")
        } catch { self.error = error.localizedDescription }
    }

    func chooseScheme(_ id: UUID) {
        guard let scheme = schemes.first(where: { $0.id == id }) else { return }
        draft?.eq = .customSnapshot(scheme.snapshot)
        preparationTarget = nil
    }
    func updateSourceSnapshot() {
        guard let draft, case .customSnapshot(let snapshot) = draft.eq, let id = snapshot.sourceSchemeID else { return }
        chooseScheme(id)
        message = L10n.t("草稿已载入来源方案的新内容；保存后才更新场景。")
    }

    func prepareEQ() {
        readEQ(recovering: nil)
    }
    private func readEQ(recovering id: UInt8?) {
        // A normal read never inherits an earlier, rejected activation request.
        recoveryID = nil
        guard let draft, validationMessage == nil, connected, !preparationBusy, !coordinator.isRunning else { return }
        preparationTarget = draft
        error = nil
        recoveryID = id
        coordinator.prepareBinding(for: draft)
        if case .failed = coordinator.bindingPreparation { recoveryID = nil }
    }
    func activateEQ(_ id: UInt8) {
        guard let draft, currentPreparation, !deviceWriteBlocked else { return }
        if !coordinator.selectAndActivateBinding(for: draft, curveID: id) {
            error = L10n.t("预配置已变化，请重新读取候选曲线。")
        }
    }
    func createEQ() {
        guard let draft, currentPreparation, createdCurve == nil, !deviceWriteBlocked else { return }
        if !coordinator.createAndActivateBinding(for: draft) { error = L10n.t("请重新读取后再新增并启用。") }
    }
    func retryCreatedActivation() {
        guard let curve = createdCurve, !deviceWriteBlocked else { recoveryID = nil; return }
        readEQ(recovering: curve.id)
    }
    func preparationChanged() {
        guard let target = preparationTarget else { recoveryID = nil; return }
        if let receipt = coordinator.bindingReceipt, let curve = receipt.createdCurve,
           !receipt.activationConfirmed {
            createdResults[target.id] = CreatedResult(eq: target.eq, curve: curve)
        }
        guard target == draft else { recoveryID = nil; return }
        if coordinator.hasValidBinding(for: target) { createdResults.removeValue(forKey: target.id) }
        if let recoveryID, case .candidates(let candidates) = coordinator.bindingPreparation {
            self.recoveryID = nil
            if candidates.contains(where: { $0.id == recoveryID }) { activateEQ(recoveryID) }
            else { error = L10n.t("已创建的曲线 ID 不在当前列表中；请核对耳机曲线，不会再次创建。") }
        }
    }
}

@MainActor
struct SceneEditorView: View {
    @Bindable var buds: Buds
    @Bindable var coordinator: SceneCoordinator
    @Bindable var model: SceneEditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var nameFocused: Bool
    @State private var showDetails = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                sidebar.frame(width: 188).background(.regularMaterial)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
                        if model.draft != nil { form.disabled(model.localBusy) }
                        else {
                            ContentUnavailableView(L10n.t("创建你的场景"), systemImage: "slider.horizontal.3",
                                description: Text(L10n.t("从空白或模板开始；模板不会自动应用到耳机。")))
                        }
                    }
                    .padding(PanelDesignTokens.contentInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PanelDivider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await model.load() }
        .onExitCommand { model.escape() }
        .onChange(of: coordinator.status) { previous, current in
            guard ScenePresentation.shouldAnnounce(previous: previous, current: current, source: "scene-manager"),
                  let current else { return }
            announce(ScenePresentation.status(current))
        }
        .onChange(of: coordinator.bindingPreparation) { previous, current in
            model.preparationChanged()
            guard model.currentPreparation, current == coordinator.bindingPreparation,
                  let message = preparationAnnouncement(current),
                  message != preparationAnnouncement(previous) else { return }
            announce(message)
        }
        .onChange(of: coordinator.bindingReceipt) { _, _ in model.preparationChanged() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            HStack {
                Text(L10n.t("场景")).font(PanelDesignTokens.sectionTitleFont)
                Spacer()
                Menu {
                    Button(L10n.t("空白场景")) { model.request(.new(nil)) }
                    Divider()
                    ForEach(SceneEditorTemplate.allCases) { template in
                        Button(template.title) { model.request(.new(template)) }
                    }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel(L10n.t("新建场景或选择模板"))
                .disabled(model.localBusy || model.readOnlyReason != nil)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
                    ForEach(model.scenes) { scene in
                        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing4) {
                            Button {
                                model.request(.scene(scene.id))
                            } label: {
                                HStack {
                                    Image(systemName: scene.icon)
                                    Text(scene.name).lineLimit(2)
                                    Spacer(minLength: 0)
                                    if model.draft?.id == scene.id { Image(systemName: "checkmark") }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(scene.name + L10n.t("场景"))
                            .accessibilityValue(model.draft?.id == scene.id ? L10n.t("已选择") : L10n.t("未选择"))
                            .help(scene.name)
                            HStack(spacing: PanelDesignTokens.spacing8) {
                                Button { Task { await model.setFavorite(scene.id, !scene.isFavorite) } } label: {
                                    Image(systemName: scene.isFavorite ? "star.fill" : "star")
                                }.accessibilityLabel(scene.isFavorite ? L10n.t("取消收藏") : L10n.t("收藏场景"))
                                Button { Task { await model.move(scene.id, by: -1) } } label: { Image(systemName: "arrow.up") }
                                    .accessibilityLabel(L10n.t("上移") + scene.name)
                                    .disabled(model.scenes.first?.id == scene.id)
                                Button { Task { await model.move(scene.id, by: 1) } } label: { Image(systemName: "arrow.down") }
                                    .accessibilityLabel(L10n.t("下移") + scene.name)
                                    .disabled(model.scenes.last?.id == scene.id)
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.localBusy || model.readOnlyReason != nil)
                        }
                        .padding(.horizontal, PanelDesignTokens.spacing8)
                        .padding(.vertical, PanelDesignTokens.rowSpacing)
                        .background(model.draft?.id == scene.id ? Color.accentColor.opacity(PanelDesignTokens.selectedFillOpacity) : .clear,
                                    in: RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius))
                    }
                }
            }
            Button(L10n.t("刷新本地库")) { Task { await model.load() } }.disabled(model.localBusy)
        }
        .padding(PanelDesignTokens.spacing12)
        .frame(maxHeight: .infinity)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            Text(model.baseline == nil ? L10n.t("新建场景") : L10n.t("编辑场景"))
                .font(PanelDesignTokens.sectionTitleFont)
            if !model.connected || !buds.supportsCustomEqualizer {
                Label(L10n.t("离线管理可用；应用场景请先连接 Air5 Pro。"), systemImage: "externaldrive.badge.wifi")
                    .foregroundStyle(.secondary)
            }
            if let reason = model.readOnlyReason { Label(reason, systemImage: "lock").foregroundStyle(.red) }
            TextField(L10n.t("场景名称（1–24 个字符）"), text: field(\.name, fallback: ""))
                .textFieldStyle(.roundedBorder).focused($nameFocused)
                .onSubmit { Task { await model.saveShortcut() } }
            Picker(L10n.t("图标"), selection: field(\.icon, fallback: "slider.horizontal.3")) {
                ForEach(["slider.horizontal.3", "moon.fill", "bed.double.fill", "music.note", "gamecontroller", "person.2", "headphones"], id: \.self) {
                    Label(iconTitle($0), systemImage: $0).tag($0)
                }
            }
            .help(L10n.t("睡眠图标优先使用睡眠动效。换回其他图标后，依次按游戏、EQ、通勤、专注和听歌模板选择动效。"))
            PanelDivider()
            Picker(L10n.t("降噪"), selection: Binding(
                get: { SceneEditorNoiseChoice(target: model.draft?.noise ?? .keep) },
                set: { model.draft?.noise = $0.target })) {
                ForEach(SceneEditorNoiseChoice.allCases) { Text($0.title).tag($0) }
            }
            eqEditor
            Picker(L10n.t("游戏模式"), selection: Binding(
                get: { SceneEditorGameChoice(target: model.draft?.gameMode ?? .keep) },
                set: { model.draft?.gameMode = $0.target })) {
                ForEach(SceneEditorGameChoice.allCases) { Text($0.title).tag($0) }
            }
            if let draft = model.draft {
                Text(ScenePresentation.summary(draft))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L10n.t("复制为新场景")) { model.request(.copy(draft.id)) }.disabled(model.baseline == nil)
                    Button(L10n.t("删除场景"), role: .destructive) { model.request(.delete(draft.id)) }.disabled(model.baseline == nil)
                }
                .disabled(model.localBusy || model.readOnlyReason != nil)
            }
            runDetails
        }
    }

    private var eqEditor: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
            Menu {
                Button(L10n.t("保持不变")) { model.draft?.eq = .keep }
                ForEach(EQPreset.allCases) { preset in
                    Button(preset.label) { model.draft?.eq = .preset(preset) }
                }
                Divider()
                ForEach(model.schemes) { scheme in Button(L10n.t("本地：") + scheme.name) { model.chooseScheme(scheme.id) } }
            } label: { Label(eqTitle, systemImage: "slider.horizontal.3") }
            .accessibilityLabel(L10n.t("选择 EQ 目标，当前") + eqTitle)
            if let draft = model.draft, case .customSnapshot(let snapshot) = draft.eq {
                Text(L10n.t("使用保存时快照：") + snapshot.name).font(.callout)
                switch model.sourceStatus {
                case .updateAvailable:
                    HStack { Text(L10n.t("来源方案已更新。")); Button(L10n.t("更新草稿快照")) { model.updateSourceSnapshot() } }
                case .deleted: Text(L10n.t("来源方案已删除；本场景的快照仍保留。")).foregroundStyle(.secondary)
                default: EmptyView()
                }
                if model.customEQReady {
                    Label(L10n.t("当前会话的 EQ 已就绪"), systemImage: "checkmark.circle")
                } else { Text(L10n.t("需先配置到耳机；本地保存不会自动新增曲线。")).foregroundStyle(.secondary) }
                Button(L10n.t("读取耳机曲线并配置")) { model.prepareEQ() }
                    .disabled(!model.connected || !buds.supportsCustomEqualizer || model.validationMessage != nil
                              || model.preparationBusy || coordinator.isRunning)
                if model.currentPreparation { bindingControls }
            }
        }
    }

    @ViewBuilder private var bindingControls: some View {
        switch coordinator.bindingPreparation {
        case .refreshing: Label(L10n.t("正在读取完整曲线列表…"), systemImage: "arrow.triangle.2.circlepath")
        case .activating: Label(L10n.t("正在启用所选曲线，等待读回确认…"), systemImage: "hourglass")
        case .creating: Label(L10n.t("正在新增并确认启用…"), systemImage: "hourglass")
        case .candidates(let curves):
            Text(L10n.t("选择要使用的耳机曲线 ID；相同内容也需明确选择。")).font(.callout)
            ForEach(curves, id: \.id) { curve in
                Button("ID \(curve.id) · \(curve.name) · \(curve.isSelected ? L10n.t("已选中，确认使用") : L10n.t("选择并启用"))") {
                    model.activateEQ(curve.id)
                }
                .disabled(model.deviceWriteBlocked)
                .accessibilityLabel("曲线 ID \(curve.id)，\(curve.name)，" + (curve.isSelected ? "已选中" : "启用并确认"))
            }
        case .needsCreation:
            if model.createdCurve == nil {
                Button(L10n.t("新增并启用到耳机")) { model.createEQ() }.disabled(model.deviceWriteBlocked)
            }
            else { Text(L10n.t("已创建曲线未在当前列表中，先核对曲线；不会重复新增。")).foregroundStyle(.red) }
        case .failed(let failure): Text(ScenePresentation.failure(failure)).foregroundStyle(.red)
        case .bound:
            if !model.customEQReady { Text(L10n.t("绑定或当前会话已变化，请重新配置。")).foregroundStyle(.secondary) }
        case .idle: EmptyView()
        }
        if let curve = model.createdCurve {
            Text("已创建 ID \(curve.id)，启用尚未确认。").foregroundStyle(.secondary)
            Button(L10n.t("重新读取并启用已创建曲线")) { model.retryCreatedActivation() }
                .disabled(!model.connected || model.validationMessage != nil || model.preparationBusy
                          || coordinator.isRunning || model.deviceWriteBlocked)
        }
        if model.preparationBusy { Button(L10n.t("停止后续配置")) { coordinator.cancel() } }
    }

    @ViewBuilder private var runDetails: some View {
        if let state = coordinator.status {
            PanelDivider()
            // The editor owns its source-filtered announcement above. Embedding
            // an announcing SceneStatusRow would narrate this same change twice.
            HStack(spacing: PanelDesignTokens.spacing8) {
                Text(ScenePresentation.status(state)).font(.callout).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !state.phase.isTerminal {
                    Button(L10n.t("取消后续设置")) { coordinator.cancel() }
                } else if state.phase != .completed, state.sceneID == model.draft?.id {
                    Button(L10n.t("重新应用")) { Task { await model.save(apply: true) } }.disabled(!model.canApply)
                }
            }
            .frame(height: 42)
            .animation(MotionTokens.state(reduceMotion: reduceMotion), value: state.phase)
            Button(showDetails ? L10n.t("收起执行详情") : L10n.t("查看执行详情")) { showDetails.toggle() }
            if showDetails {
                ForEach(Array(state.steps.enumerated()), id: \.offset) { _, step in
                    Text("\(featureTitle(step.action.feature))：\(stepTitle(step.phase))")
                        .font(.callout).accessibilityLabel(featureTitle(step.action.feature) + stepTitle(step.phase))
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
            if model.pendingDestination != nil || model.deleteCandidate != nil {
                if let error = model.error { Text(error).foregroundStyle(.red) }
                else if let validation = model.validationMessage { Text(validation).foregroundStyle(.secondary) }
            }
            if model.pendingDestination != nil {
                Text(L10n.t("草稿有未保存的更改。保存只写入 Mac，不应用耳机。"))
                HStack {
                    Button(L10n.t("保存更改")) { Task { await model.resolveUnsaved(.save) } }
                        .keyboardShortcut(.defaultAction).disabled(!model.canSave)
                    Button(L10n.t("放弃更改")) { Task { await model.resolveUnsaved(.discard) } }.disabled(model.localBusy)
                    Button(L10n.t("继续编辑")) { Task { await model.resolveUnsaved(.keepEditing) } }
                }
            } else if let id = model.deleteCandidate {
                Text("删除“\(model.scenes.first(where: { $0.id == id })?.name ?? L10n.t("场景"))”？耳机曲线不会删除。")
                HStack {
                    Button(L10n.t("删除"), role: .destructive) { Task { await model.deleteConfirmed() } }.disabled(model.localBusy)
                    Button(L10n.t("保留场景")) { model.cancelDeletion() }.keyboardShortcut(.defaultAction)
                }
            } else {
                if let error = model.error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                else if let validation = model.validationMessage { Text(validation).foregroundStyle(.secondary) }
                else if let feedback = model.localFeedback { Text(feedback).foregroundStyle(.secondary) }
                HStack {
                    if model.localBusy { ProgressView().controlSize(.small); Text(L10n.t("正在处理本地库…")) }
                    Spacer(minLength: 0)
                    Button(L10n.t("关闭")) { model.request(.close) }.disabled(model.localBusy)
                    Button(L10n.t("保存到 Mac")) { Task { await model.save() } }
                        .keyboardShortcut("s", modifiers: .command).disabled(!model.canSave)
                    Button(L10n.t("保存并应用")) { Task { await model.save(apply: true) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canApply || !buds.supportsCustomEqualizer)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, PanelDesignTokens.contentInset)
        .padding(.vertical, PanelDesignTokens.spacing8)
    }

    private func field<Value>(_ path: WritableKeyPath<SceneDefinition, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { model.draft?[keyPath: path] ?? fallback }, set: { model.draft?[keyPath: path] = $0 })
    }
    private var eqTitle: String {
        switch model.draft?.eq {
        case .preset(let value): return "EQ：" + value.label
        case .customSnapshot(let value): return L10n.t("EQ：本地快照 ") + value.name
        default: return L10n.t("EQ：保持不变")
        }
    }
    private func iconTitle(_ symbol: String) -> String {
        switch symbol {
        case "bed.double.fill": return L10n.t("睡眠（使用睡眠动效）")
        case "moon.fill": return L10n.t("专注")
        case "music.note": return L10n.t("音乐")
        case "gamecontroller": return L10n.t("游戏")
        case "person.2": return L10n.t("交流")
        case "headphones": return L10n.t("耳机")
        default: return L10n.t("设置")
        }
    }
    private func featureTitle(_ feature: ControlFeature) -> String {
        switch feature { case .equalizer: return "EQ"; case .noise: return L10n.t("降噪"); case .gameMode: return L10n.t("游戏模式") }
    }
    private func stepTitle(_ phase: SceneStepPhase) -> String {
        switch phase {
        case .planned: return L10n.t("待执行")
        case .unchanged: return L10n.t("新鲜观测已满足，无需修改")
        case .queued: return L10n.t("等待发送")
        case .sent: return L10n.t("已发送，等待确认")
        case .confirmed: return L10n.t("已确认")
        case .unconfirmed: return L10n.t("未确认")
        case .failed: return L10n.t("失败")
        case .skipped: return L10n.t("未执行")
        }
    }

    private func preparationAnnouncement(_ phase: SceneBindingPreparation) -> String? {
        switch phase {
        case .idle: return nil
        case .refreshing: return L10n.t("正在读取当前场景的耳机 EQ 曲线。")
        case .activating: return L10n.t("正在提交所选 EQ 的启用，等待耳机确认。")
        case .creating: return L10n.t("正在提交 EQ 新增并启用，等待耳机确认。")
        case .candidates(let curves): return "已读取 \(curves.count) 条同内容候选，请明确选择曲线 ID。"
        case .needsCreation:
            return model.createdCurve == nil ? L10n.t("未找到可用曲线，请明确选择新增并启用。")
                : L10n.t("已创建的曲线不在当前列表中，请核对；不会重复新增。")
        case .bound: return model.customEQReady ? L10n.t("当前场景的 EQ 绑定已确认。") : nil
        case .failed(let failure): return L10n.t("当前场景 EQ 预配置失败。") + ScenePresentation.failure(failure)
        }
    }

    private func announce(_ message: String) {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}
