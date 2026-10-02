// Hallmark · pre-emit critique: P5 H5 E4 S5 R5 V4
// Component redesign: curve library + horizontal native faders + persistent actions.
// Preserves the application's system typography, semantic colors and panel ownership.
import AppKit
import BudsCore
import SwiftUI

/// Owned by AppDelegate, never attached as a modal sheet to the status popover.
final class CustomEqualizerPanelController {
    private let buds: Buds
    private let panel: NSPanel

    init(buds: Buds) {
        self.buds = buds
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                        styleMask: [.titled, .closable, .utilityWindow],
                        backing: .buffered, defer: true)
        panel.title = "自定义 EQ"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func show() {
        if !panel.isVisible {
            let panel = panel
            let host = Self.makeHost(rootView: CustomEqualizerView(buds: buds) { [weak panel] in
                panel?.close()
            })
            panel.contentViewController = host
            let height = min(560, (NSScreen.main?.visibleFrame.height ?? 740) - 80)
            panel.setContentSize(NSSize(width: 860, height: height))
            panel.center()
            buds.refreshCustomEqualizer()
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    static func makeHost<Content: View>(rootView: Content) -> NSHostingController<Content> {
        let host = NSHostingController(rootView: rootView)
        // The panel owns its size. Dynamic loading/curve/error content must not
        // feed intrinsic/preferred sizing back into NSWindow's constraint passes.
        host.sizingOptions = []
        return host
    }
}

struct CustomEqualizerView: View {
    @Bindable var buds: Buds
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var baseline: CustomEqualizer?
    @State private var draft: [Int8] = []
    @State private var name = ""
    @State private var creating = false
    @State private var confirmDelete = false
    @State private var submitted: (CustomEQAction, CustomEqualizer, Set<UInt8>)?
    @State private var creatingAndActivating = false
    @State private var rejection: String?
    @State private var localSchemes: [LocalEqualizerScheme] = []
    @State private var savedScheme: LocalEqualizerScheme?
    @State private var localError: String?
    @State private var localBusy = false
    @State private var localReadOnly = false
    @State private var localScenes: [SceneDefinition] = []
    @State private var renameScheme: LocalEqualizerScheme?
    @State private var renameText = ""
    @State private var deleteScheme: LocalEqualizerScheme?
    private let localStore = LocalEqualizerStore()

    private var savedLocally: Bool {
        savedScheme.map { localSchemes.contains($0) && $0.name == name && $0.gains == draft } ?? false
    }

    private var busy: Bool { creatingAndActivating || buds.operations[.equalizer]?.phase.isPending == true }
    private var curves: [CustomEqualizer] {
        if case .ready(let values) = buds.customEqualizerFeature { return values }
        return []
    }
    private var ready: Bool {
        if case .ready = buds.customEqualizerFeature { return buds.isControlChannelOpen && !busy }
        return false
    }
    private var target: CustomEqualizer? {
        (baseline ?? (creating ? .newCurve(name: name) : nil))?.renamed(name).replacingGains(draft)
    }
    private var stale: Bool { baseline.map { !curves.contains($0) } ?? false }

    private var dirty: Bool {
        guard let baseline else {
            if let savedScheme { return name != savedScheme.name || draft != savedScheme.gains }
            return creating
        }
        return draft != baseline.gains || name != baseline.name
    }

    private var feedbackAnimation: Animation {
        .easeOut(duration: reduceMotion ? 0.10 : 0.14)
    }

    private var editorStatusText: String {
        dirty ? "草稿未应用" : stale ? "耳机状态待更新" : baseline?.isSelected == true ? "使用中" : "未启用"
    }

    private var footerStatusText: String {
        confirmDelete ? "删除“\(baseline?.name ?? "")”？此操作会移除耳机中的曲线。" : statusText
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    if baseline != nil || creating {
                        editor
                    } else {
                        emptyState
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                footer
            }
            .background(EQEditorDesign.surface)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear(perform: reloadLocalSchemes)
        .alert("重命名本地方案", isPresented: Binding(
            get: { renameScheme != nil }, set: { if !$0 { renameScheme = nil } })) {
            TextField("方案名称", text: $renameText)
            Button("保存") { if let scheme = renameScheme { renameLocal(scheme, to: renameText) } }
            Button("取消", role: .cancel) { renameScheme = nil }
        } message: { Text("只修改 Mac 本地方案；场景保留原快照并显示可更新。") }
        .alert("删除本地方案？", isPresented: Binding(
            get: { deleteScheme != nil }, set: { if !$0 { deleteScheme = nil } })) {
            Button("删除", role: .destructive) { if let scheme = deleteScheme { deleteLocal(scheme) } }
            Button("取消", role: .cancel) { deleteScheme = nil }
        } message: {
            Text(deleteScheme.map { referenceMessage(for: $0) } ?? "仅删除 Mac 本地方案。")
        }
        .onChange(of: buds.customEqualizerFeature, initial: true) { _, state in
            // A create readback is only the first stage of the service request.
            guard !creatingAndActivating else { return }
            if case .ready(let values) = state {
                if let (action, target, ids) = submitted, buds.operations[.equalizer]?.phase == .confirmed {
                    let selected = action == .create
                        ? values.first { !ids.contains($0.id) && $0.hasSameContent(as: target) }
                        : values.first { $0.id == target.id }
                    load(selected ?? values.first { $0.isSelected } ?? values.first)
                    rejection = action == .delete ? "已从耳机删除" : "耳机读回已确认"
                } else if !dirty && !creating && !localBusy {
                    load(values.first { $0.id == baseline?.id } ?? values.first { $0.isSelected } ?? values.first)
                }
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("自定义曲线").font(.headline)
                Text("保存在耳机中").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(curves, id: \.id) { curve in
                        Button { load(curve) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "waveform.path")
                                    .foregroundStyle(curve.id == baseline?.id ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(curve.name).lineLimit(1).truncationMode(.middle)
                                        .font(.system(size: 13, weight: .medium))
                                        .contentTransition(.opacity)
                                        .animation(feedbackAnimation, value: curve.name)
                                    if curve.isSelected {
                                        Label("使用中", systemImage: "checkmark.circle.fill")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                            .background(curve.id == baseline?.id ? EQEditorDesign.selection : Color.clear,
                                        in: RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || localBusy || dirty || confirmDelete)
                        .help(curve.name)
                        .accessibilityAddTraits(curve.id == baseline?.id ? .isSelected : [])
                    }
                    if creating {
                        Label("新曲线 · 草稿", systemImage: "plus.circle")
                            .font(.subheadline).foregroundStyle(Color.accentColor)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(EQEditorDesign.selection, in: RoundedRectangle(cornerRadius: 9))
                    }
                    Divider().padding(.vertical, 6)
                    Text("Mac 本地方案").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(localSchemes) { scheme in
                        HStack(spacing: 4) {
                            Button { restoreLocal(scheme) } label: {
                                Label(scheme.name, systemImage: "internaldrive")
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .disabled(busy || localBusy || dirty || confirmDelete)
                            .help("\(scheme.name)：载入为草稿，不会写入耳机")
                            Menu {
                                Button("另存副本") { duplicateLocal(scheme) }
                                Button("重命名") { renameText = scheme.name; renameScheme = scheme }
                                Button("删除", role: .destructive) { requestDeleteLocal(scheme) }
                            } label: {
                                Image(systemName: "ellipsis")
                            }
                            .menuStyle(.borderlessButton).fixedSize()
                            .disabled(busy || localBusy || localReadOnly || dirty || confirmDelete)
                            .accessibilityLabel("管理本地方案：\(scheme.name)")
                            .help(referenceMessage(for: scheme))
                        }
                        .buttonStyle(.borderless).padding(.vertical, 5)
                    }
                    if let localError {
                        Text(localError).font(.caption).foregroundStyle(.red)
                        Button("重读本地方案", action: reloadLocalSchemes)
                            .disabled(localBusy)
                    }
                    if localReadOnly {
                        Menu("导出恢复数据") {
                            Button("原库文件") { exportRecovery(.library) }
                            Button("最后可读备份") { exportRecovery(.backup) }
                            Button("保留的旧版数据") { exportRecovery(.legacy) }
                        }.disabled(localBusy)
                    }
                }
            }
            if dirty {
                Text("应用或放弃草稿后，可切换曲线。本地保存不会应用到耳机。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button(action: newCurve) {
                Label("新增曲线", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .controlSize(.large).disabled(busy || localBusy || dirty || confirmDelete)
            Button { buds.refreshCustomEqualizer() } label: {
                Label("重新读取", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
            }
            .disabled(busy || !buds.isControlChannelOpen || buds.customEqualizerFeature == .loading)
        }
        .padding(16).frame(width: 184)
        .background(.regularMaterial)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("曲线名称").font(.caption).foregroundStyle(.secondary)
                    TextField("例如：日常听歌", text: $name)
                        .font(.system(size: 20, weight: .semibold))
                        .textFieldStyle(.plain).disabled(busy || localBusy || confirmDelete)
                        .accessibilityLabel("曲线名称")
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Label {
                        Text(editorStatusText)
                            .contentTransition(.opacity)
                            .animation(feedbackAnimation, value: editorStatusText)
                    } icon: {
                        Image(systemName: dirty ? "pencil.circle" : !stale && baseline?.isSelected == true ? "checkmark.circle.fill" : "circle")
                    }
                    if savedLocally {
                        Text("本地已保存").foregroundStyle(Color.accentColor)
                            .allowsHitTesting(false)
                            .accessibilityHidden(!savedLocally)
                            .transition(.opacity.animation(feedbackAnimation))
                    }
                }
                .font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            Divider()
            HStack {
                Text("十段均衡器").font(.headline)
                Text("±6 dB · 每步 1 dB").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("全部归零") { draft = Array(repeating: 0, count: 10) }
                    .disabled(busy || localBusy || confirmDelete || draft.allSatisfy { $0 == 0 })
            }
            EQCurvePreview(gains: draft)
                .frame(height: 40)
                .accessibilityLabel("增益曲线预览")
            HStack(alignment: .top, spacing: 0) {
                VStack {
                    Text("dB")
                    Text("+6").padding(.top, 24)
                    Spacer()
                    Text("0")
                    Spacer()
                    Text("−6")
                }
                .font(.caption2).foregroundStyle(.secondary)
                .frame(width: 24, height: 180)
                ForEach(CustomEqualizer.bandFrequencies.indices, id: \.self) { index in
                    VStack(spacing: 8) {
                        Button { draft[index] = 0 } label: {
                            Text(EQEditorDesign.gainLabel(draft[index]))
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .foregroundStyle(draft[index] == 0 ? Color.primary : Color.accentColor)
                                .frame(width: 38, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .help("点击将此频段归零")
                        .accessibilityLabel("\(CustomEqualizer.bandFrequencies[index]) Hz 归零")
                        EQBandSlider(value: $draft[index], frequency: CustomEqualizer.bandFrequencies[index])
                            .frame(width: 36, height: 150)
                        Text(EQEditorDesign.frequencyLabel(CustomEqualizer.bandFrequencies[index]))
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(busy || localBusy || confirmDelete)
                }
            }
            HStack {
                Text("低频"); Spacer(); Text("中频"); Spacer(); Text("高频 · Hz")
            }
            .font(.caption).foregroundStyle(.secondary).padding(.leading, 24)
        }
        .padding(20)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "slider.vertical.3").font(.system(size: 32)).foregroundStyle(.secondary)
            Text("从一条平直曲线开始").font(.title3.weight(.semibold))
            Text("十个频段，按你的听感调整。")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("新增本地草稿", action: newCurve).controlSize(.large).disabled(busy || localBusy)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 100)
    }

    private var statusText: String {
        if localBusy { return "正在保存或读取 Mac 本地库…" }
        if let localError { return localError }
        if busy { return "正在同步，等待耳机确认…" }
        if let rejection, rejection != "已从耳机删除", rejection != "耳机读回已确认" { return rejection }
        if !buds.isControlChannelOpen { return "耳机已断开；可在 Mac 保存和载入方案，连接后再应用。" }
        if case .loading = buds.customEqualizerFeature { return "正在读取耳机曲线…" }
        if case .failed(let message) = buds.customEqualizerFeature { return message }
        if stale { return "耳机曲线已变化，请放弃草稿后重新选择。" }
        if (baseline != nil || creating) && target?.writePayload == nil { return "请输入曲线名称（UTF-8 最多 212 字节）。" }
        if let message = buds.operations[.equalizer]?.phase.message { return message }
        if dirty { return savedLocally ? "已保存到 Mac；草稿尚未应用到耳机。" : "草稿尚未应用；可保存到 Mac，关闭会丢弃未保存的草稿。" }
        return rejection ?? buds.operations[.equalizer]?.phase.message ?? "拖动推子调节，方向键微调；点击数值归零。"
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if busy || localBusy || buds.customEqualizerFeature == .loading { ProgressView().controlSize(.small) }
                Text(footerStatusText)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .contentTransition(.opacity)
                    .animation(feedbackAnimation, value: footerStatusText)
            }
            .frame(height: 30, alignment: .leading)
            // Action branches switch immediately: fading an outgoing destructive
            // button would retain its hit area and accessibility during removal.
            HStack(spacing: 12) {
                if confirmDelete, let baseline {
                    Button("确认删除", role: .destructive) { send(.delete, target: baseline); confirmDelete = false }
                        .disabled(!ready || stale)
                    Button("取消") { confirmDelete = false }
                } else {
                    if baseline != nil && !creating {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("删除", systemImage: "trash")
                        }.disabled(!ready || dirty || stale)
                    }
                    Spacer()
                    if dirty || stale {
                        Button("放弃修改", action: discardDraft).disabled(busy || localBusy)
                    }
                    if baseline != nil || creating {
                        if savedScheme != nil {
                            Button("更新此方案") { saveLocal(update: true) }
                                .disabled(busy || localBusy || localReadOnly || target?.writePayload == nil || savedLocally)
                            Button("另存副本") { saveLocal() }
                                .disabled(busy || localBusy || localReadOnly || target?.writePayload == nil)
                        } else {
                            Button("保存到 Mac") { saveLocal() }
                                .disabled(busy || localBusy || localReadOnly || target?.writePayload == nil)
                        }
                        Button(creating ? "新增并启用" : dirty ? "保存并启用" : baseline?.isSelected == true ? "已启用" : "启用曲线") {
                            guard let target else { return }
                            if creating { createAndActivate(target) }
                            else { send(.update, target: target) }
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(localBusy || !ready || stale || target?.writePayload == nil || (!creating && !dirty && baseline?.isSelected == true))
                    }
                }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    private func newCurve() {
        savedScheme = nil
        submitted = nil
        baseline = nil
        creating = true
        name = "自定义 \(curves.count + 1)"
        draft = Array(repeating: 0, count: 10)
        rejection = nil
        confirmDelete = false
    }

    private func send(_ action: CustomEQAction, target: CustomEqualizer) {
        submitted = (action, target, Set(curves.map(\.id)))
        if buds.manageCustomEqualizer(action, baseline: baseline, target: target) {
            rejection = nil
        } else {
            submitted = nil
            rejection = "提交未被接受，请重新读取并核对曲线"
        }
    }

    @MainActor private func createAndActivate(_ target: CustomEqualizer) {
        guard !busy, !localBusy else { return }
        creatingAndActivating = true
        submitted = nil
        rejection = nil
        let handle = buds.commandService.submit(.createAndActivate(target), source: "eqEditor")
        Task { @MainActor in
            defer { creatingAndActivating = false }
            let receipt = await handle.result()
            if let feedback = EQEditorDesign.creationFeedback(receipt, curves: curves) {
                // On activation failure retain the created curve; never submit create again.
                if let curve = feedback.curve { load(curve) }
                rejection = feedback.message
            }
        }
    }

    private func discardDraft() {
        load(EQEditorDesign.discardBaseline(currentID: baseline?.id, curves: curves))
    }

    private func load(_ curve: CustomEqualizer?) {
        savedScheme = nil
        baseline = curve
        draft = curve?.gains ?? []
        name = curve?.name ?? ""
        creating = false
        confirmDelete = false
        submitted = nil
        rejection = nil
    }

    private func reloadLocalSchemes() {
        guard !localBusy else { return }
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do { acceptLocalSnapshot(try await localStore.reload()) }
            catch { localError = error.localizedDescription; localReadOnly = true }
        }
    }

    private func acceptLocalSnapshot(_ snapshot: LibrarySnapshot) {
        localSchemes = snapshot.library.schemes
        localScenes = snapshot.library.scenes
        localReadOnly = snapshot.isReadOnly
        localError = snapshot.readOnlyReason
    }

    private func saveLocal(update: Bool = false) {
        guard !localBusy, !localReadOnly, let target else { return }
        let previous = savedScheme
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do {
                let saved: LocalEqualizerScheme
                if update, let previous {
                    saved = try await localStore.update(id: previous.id, curve: target, expectedRevision: previous.revision)
                } else { saved = try await localStore.save(target) }
                savedScheme = saved
                acceptLocalSnapshot(try await localStore.snapshot())
                rejection = "已保存到 Mac；尚未应用到耳机。"
            } catch { await localFailure(error) }
        }
    }

    private func restoreLocal(_ scheme: LocalEqualizerScheme) {
        guard !busy, !localBusy, !dirty, !confirmDelete, let curve = scheme.draft else { return }
        newCurve()
        name = curve.name
        draft = curve.gains
        savedScheme = scheme
    }

    private func deleteLocal(_ scheme: LocalEqualizerScheme) {
        guard !localBusy, !localReadOnly else { return }
        localBusy = true
        deleteScheme = nil
        Task { @MainActor in
            defer { localBusy = false }
            do {
                try await localStore.delete(id: scheme.id)
                if savedScheme?.id == scheme.id { savedScheme = nil }
                acceptLocalSnapshot(try await localStore.snapshot())
                rejection = "已删除本地方案；场景快照和当前草稿已保留。"
            } catch { await localFailure(error) }
        }
    }

    private func requestDeleteLocal(_ scheme: LocalEqualizerScheme) {
        guard !localBusy, !localReadOnly else { return }
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do {
                acceptLocalSnapshot(try await localStore.snapshot())
                if !localReadOnly { deleteScheme = scheme }
            } catch { await localFailure(error) }
        }
    }

    private func duplicateLocal(_ scheme: LocalEqualizerScheme) {
        guard !localBusy, !localReadOnly else { return }
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do {
                _ = try await localStore.duplicate(id: scheme.id)
                acceptLocalSnapshot(try await localStore.snapshot())
                rejection = "已保存副本到 Mac；尚未应用到耳机。"
            } catch { await localFailure(error) }
        }
    }

    private func renameLocal(_ scheme: LocalEqualizerScheme, to newName: String) {
        guard !localBusy, !localReadOnly else { return }
        localBusy = true
        renameScheme = nil
        Task { @MainActor in
            defer { localBusy = false }
            do {
                let renamed = try await localStore.rename(id: scheme.id, name: newName, expectedRevision: scheme.revision)
                if savedScheme?.id == scheme.id { savedScheme = renamed; name = renamed.name }
                acceptLocalSnapshot(try await localStore.snapshot())
                rejection = "已重命名本地方案；场景仍使用保存时快照。"
            } catch { await localFailure(error) }
        }
    }

    @MainActor private func localFailure(_ error: Error) async {
        if let snapshot = try? await localStore.snapshot() { acceptLocalSnapshot(snapshot) }
        localError = error.localizedDescription
    }

    private func referenceMessage(for scheme: LocalEqualizerScheme) -> String {
        let references = localScenes.filter {
            if case .customSnapshot(let snapshot) = $0.eq { return snapshot.sourceSchemeID == scheme.id }
            return false
        }
        return references.isEmpty ? "仅删除 Mac 本地方案，保留当前草稿。"
            : "\(references.count) 个场景引用此方案（\(references.map(\.name).joined(separator: "、"))）；删除后保留快照并显示来源已删除。"
    }

    private func exportRecovery(_ source: LibraryRecoverySource) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "library-\(source.rawValue).json"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            localBusy = true
            Task { @MainActor in
                defer { localBusy = false }
                do {
                    try await localStore.exportRecovery(source: source, to: url)
                    rejection = "恢复副本已导出；本地库仍为只读。"
                } catch { localError = error.localizedDescription }
            }
        }
    }
}

// Hallmark · component: native EQ workbench · theme: existing PanelDesignTokens
// System type, semantic surfaces, no decorative motion or custom window chrome.
enum EQEditorDesign {
    static let surface = Color(nsColor: .windowBackgroundColor)
    static let selection = Color.accentColor.opacity(PanelDesignTokens.selectedFillOpacity)
    static func gainLabel(_ gain: Int8) -> String {
        gain > 0 ? "+\(gain)" : gain < 0 ? "−\(-Int(gain))" : "0"
    }
    static func frequencyLabel(_ frequency: UInt16) -> String {
        frequency >= 1000 ? "\(frequency / 1000)k" : "\(frequency)"
    }

    static func discardBaseline(currentID: UInt8?, curves: [CustomEqualizer]) -> CustomEqualizer? {
        curves.first { $0.id == currentID } ?? curves.first { $0.isSelected } ?? curves.first
    }

    /// The UI consumes only the whole request's terminal result, not create-only confirmation.
    static func creationFeedback(_ receipt: CommandReceipt, curves: [CustomEqualizer])
        -> (curve: CustomEqualizer?, message: String)? {
        guard receipt.stage == .terminal else { return nil }
        let curve = receipt.createdCurve.map { created in
            curves.first { $0.id == created.id && $0.hasSameContent(as: created) } ?? created
        }
        if receipt.result == .confirmed && receipt.activationConfirmed {
            return (curve, "已新增并启用，耳机读回已确认")
        }
        let reason = receipt.message ?? "未能确认启用，请重新读取后核对。"
        return (curve, curve == nil ? reason : "曲线已新增；启用未确认。\(reason)")
    }
}

/// Native AppKit slider keeps keyboard navigation, focus and VoiceOver behavior.
struct EQBandSlider: NSViewRepresentable {
    @Binding var value: Int8
    let frequency: UInt16
    @Environment(\.isEnabled) private var isEnabled

    static func makeSlider() -> NSSlider {
        let slider = EQHapticSlider(frame: NSRect(x: 0, y: 0, width: 36, height: 180))
        slider.isVertical = true
        slider.minValue = -6
        slider.maxValue = 6
        slider.numberOfTickMarks = 13
        slider.allowsTickMarkValuesOnly = true
        slider.isContinuous = true
        slider.controlSize = .regular
        return slider
    }

    func makeNSView(context: Context) -> NSSlider {
        let slider = Self.makeSlider()
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.value = $value
        slider.doubleValue = Double(value)
        slider.isEnabled = isEnabled
        slider.setAccessibilityLabel("\(frequency) Hz 增益，单位 dB")
    }

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }
    final class Coordinator: NSObject {
        var value: Binding<Int8>
        init(value: Binding<Int8>) { self.value = value }
        @objc func changed(_ sender: NSSlider) {
            let gain = Int8(max(-6, min(6, sender.doubleValue.rounded())))
            value.wrappedValue = gain
            (sender as? EQHapticSlider)?.didChangeGain(gain)
        }
    }
}

private struct EQCurvePreview: View {
    let gains: [Int8]
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: geometry.size.height / 2))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height / 2))
                }.stroke(Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                Path { path in
                    for (index, gain) in gains.enumerated() {
                        let point = CGPoint(x: geometry.size.width * CGFloat(index) / CGFloat(max(1, gains.count - 1)),
                                            y: geometry.size.height * (0.5 - CGFloat(gain) / 14))
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .padding(.leading, 42).padding(.trailing, 18)
        .allowsHitTesting(false)
    }
}
