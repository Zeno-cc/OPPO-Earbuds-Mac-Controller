// Hallmark · pre-emit critique: P5 H5 E4 S5 R5 V4
// Component redesign: curve library + horizontal native faders + persistent actions.
// Preserves the application's system typography, semantic colors and panel ownership.
import AppKit
import BudsCore
import SwiftUI
import UniformTypeIdentifiers
import Observation

@MainActor @Observable
final class EQEditorCloseRequest {
    private(set) var revision = 0
    func request() { revision += 1 }
}

/// Owned by AppDelegate, never attached as a modal sheet to the status popover.
@MainActor
final class CustomEqualizerPanelController: NSObject, NSWindowDelegate {
    private let buds: Buds
    private let panel: NSPanel
    private let closeRequest: EQEditorCloseRequest

    init(buds: Buds, closeRequest: EQEditorCloseRequest? = nil) {
        self.buds = buds
        self.closeRequest = closeRequest ?? EQEditorCloseRequest()
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                        styleMask: [.titled, .closable, .utilityWindow],
                        backing: .buffered, defer: true)
        panel.title = L10n.t("自定义 EQ")
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        super.init()
        panel.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeRequest.request()
        return false
    }

    func show() {
        if !panel.isVisible {
            let panel = panel
            let host = Self.makeHost(rootView: CustomEqualizerView(buds: buds, closeRequest: closeRequest) { [weak panel] in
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
    @Bindable var closeRequest: EQEditorCloseRequest
    var localStore = LocalEqualizerStore()
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = EQCurveMotion()
    @State private var inputRevision = 0
    @State private var drawingEpoch = 0

    private func stopMotion() {
        guard !motion.target.isEmpty else { return }
        drawingEpoch += 1
        motion = EQCurveMotion()
    }

    private func resetDrawing() {
        stopMotion()
        inputRevision += 1
    }

    @State private var coordinator = EQDraftCoordinator()
    @State private var preflighting = false
    @State private var confirmDelete = false
    @State private var creatingAndActivating = false
    @State private var rejection: String?
    @State private var localLibrary = EqualizerLibrary()
    private var localSchemes: [LocalEqualizerScheme] { localLibrary.schemes }
    @State private var savedScheme: LocalEqualizerScheme?
    @State private var localError: String?
    @State private var localBusy = false
    @State private var localReadOnly = false
    @State private var renameScheme: LocalEqualizerScheme?
    @State private var renameText = ""
    @State private var deletion: LocalEQDeletion?
    @State private var selection: Set<UUID>?
    @State private var importPreview: EQExchangeCodec.Preview?
    @State private var exportIDs: Set<UUID> = []
    @State private var confirmLoadRemote = false
    @State private var confirmOverwrite = false
    @State private var departure: Departure?
    @State private var departurePrompt = false

    private enum Departure {
        case remote(CustomEqualizer), local(LocalEqualizerScheme), new, close
    }
    private var baseline: CustomEqualizer? { coordinator.remote }
    private var creating: Bool { coordinator.isNew }
    private var draft: [Int8] {
        get { coordinator.draft?.gains ?? [] }
        nonmutating set { coordinator.draft?.gains = newValue }
    }
    private var name: String {
        get { coordinator.draft?.name ?? "" }
        nonmutating set { coordinator.draft?.name = newValue }
    }

    private var savedLocally: Bool {
        savedScheme.map { localSchemes.contains($0) && $0.name == name && $0.gains == draft } ?? false
    }

    private var busy: Bool { preflighting || creatingAndActivating || buds.operations[.equalizer]?.phase.isPending == true }
    private var curves: [CustomEqualizer] {
        if case .ready(let values) = buds.customEqualizerFeature { return values }
        return []
    }
    private var ready: Bool {
        if case .ready = buds.customEqualizerFeature { return buds.isControlChannelOpen && !busy }
        return false
    }
    private var target: CustomEqualizer? { coordinator.target }
    private var stale: Bool { coordinator.conflict }
    private var dirty: Bool { coordinator.isDirty }

    private var feedbackAnimation: Animation {
        .easeOut(duration: reduceMotion ? 0.10 : 0.14)
    }

    private var editorStatusText: String {
        dirty ? L10n.t("草稿未应用") : stale ? L10n.t("耳机状态待更新") : baseline?.isSelected == true ? L10n.t("使用中") : L10n.t("未启用")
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
                    if let importPreview { importPreviewView(importPreview) }
                    if coordinator.draft != nil {
                        if stale { conflictView }
                        editor
                    } else {
                        emptyState
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                PanelDivider()
                footer
            }
            .background(EQEditorDesign.surface)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear(perform: reloadLocalSchemes)
        .onDisappear { resetDrawing() }
        .onChange(of: buds.connectionGeneration) { resetDrawing() }
        .onChange(of: buds.selectedDeviceAddress) { resetDrawing() }
        .onChange(of: buds.isControlChannelOpen) { resetDrawing() }
        .onChange(of: draft) {
            if !motion.target.isEmpty && motion.target != draft { resetDrawing() }
        }
        .onChange(of: reduceMotion) {
            let now = ProcessInfo.processInfo.systemUptime
            guard reduceMotion, motion.target == draft, now - motion.started < motion.duration else { return }
            motion.start(from: draft, to: draft, reduced: true, now: now)
        }
        .onChange(of: closeRequest.revision) { _, _ in requestDeparture(.close) }
        .alert(L10n.t("保存草稿后离开？"), isPresented: $departurePrompt) {
            Button(L10n.t("保存到 Mac")) { saveLocal(update: savedScheme != nil, departing: true) }
                .disabled(localBusy || localReadOnly || target == nil)
            Button(L10n.t("放弃草稿"), role: .destructive) { finishDeparture() }
            Button(L10n.t("继续编辑"), role: .cancel) { departure = nil }
        } message: { Text(L10n.t("保存只写入 Mac；已开始的耳机请求会继续等待真实结果。")) }
        .alert(L10n.t("放弃草稿并载入耳机版本？"), isPresented: $confirmLoadRemote) {
            Button(L10n.t("放弃并载入"), role: .destructive) {
                savedScheme = nil; coordinator.loadRemoteDiscardingDraft()
            }
            Button(L10n.t("继续编辑"), role: .cancel) {}
        } message: { Text(L10n.t("本地未保存的修改将被放弃。")) }
        .alert(L10n.t("已核对最新耳机版本？"), isPresented: $confirmOverwrite) {
            Button(L10n.t("保留草稿，准备覆盖")) {
                if coordinator.approveLatestForOverwrite() {
                    rejection = L10n.t("已按最新版本准备草稿；请再次点击保存并启用，提交前仍会重读。")
                }
            }
            Button(L10n.t("继续核对"), role: .cancel) {}
        } message: { Text(remoteReviewText) }
        .alert(L10n.t("重命名本地方案"), isPresented: Binding(
            get: { renameScheme != nil }, set: { if !$0 { renameScheme = nil } })) {
            TextField(L10n.t("方案名称"), text: $renameText)
            Button(L10n.t("保存")) { if let scheme = renameScheme { renameLocal(scheme, to: renameText) } }
            Button(L10n.t("取消"), role: .cancel) { renameScheme = nil }
        } message: { Text(L10n.t("只修改 Mac 本地方案；场景保留原快照并显示可更新。")) }
        .alert("删除 \(deletion?.ids.count ?? 0) 个 Mac 本地方案？", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { plan in
            Button(L10n.t("删除"), role: .destructive) { deleteLocal(plan) }
            Button(L10n.t("取消"), role: .cancel) {}
        } message: { plan in
            Text(plan.message)
        }
        .onChange(of: buds.customEqualizerFeature, initial: true) { _, state in
            // A create readback is only the first stage of the service request.
            guard !creatingAndActivating else { return }
            if case .ready(let values) = state {
                if coordinator.remoteID != nil {
                    coordinator.observe(values)
                } else if coordinator.draft == nil && !creating && !localBusy && !preflighting {
                    load(values.first { $0.id == baseline?.id } ?? values.first { $0.isSelected } ?? values.first)
                }
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            Text(L10n.t("耳机曲线")).font(PanelDesignTokens.sectionTitleFont)
            HStack {
                Button(L10n.t("导入"), systemImage: "square.and.arrow.down", action: openImport)
                    .disabled(localBusy || localReadOnly)
                Menu {
                    ForEach(localSchemes) { scheme in
                        Toggle(scheme.name, isOn: Binding(
                            get: { exportIDs.contains(scheme.id) },
                            set: { if $0 { exportIDs.insert(scheme.id) } else { exportIDs.remove(scheme.id) } }))
                    }
                    Divider()
                    Button(L10n.t("导出所选方案…")) { export(localSchemes.filter { exportIDs.contains($0.id) }) }
                        .disabled(exportIDs.isEmpty)
                } label: { Image(systemName: "square.and.arrow.up") }
                .disabled(localBusy || localSchemes.isEmpty)
                .accessibilityLabel(L10n.t("选择并导出本地方案"))
            }
            ScrollView {
                VStack(spacing: PanelDesignTokens.rowSpacing) {
                    ForEach(curves, id: \.id) { curve in
                        Button { requestDeparture(.remote(curve)) } label: {
                            HStack(spacing: PanelDesignTokens.spacing8) {
                                Image(systemName: "waveform.path")
                                    .foregroundStyle(curve.id == baseline?.id ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(curve.name).lineLimit(1).truncationMode(.middle)
                                        .font(PanelDesignTokens.bodyFont.weight(.medium))
                                        .contentTransition(.opacity)
                                        .animation(feedbackAnimation, value: curve.name)
                                    if curve.isSelected {
                                        Label(L10n.t("使用中"), systemImage: "checkmark.circle.fill")
                                            .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, PanelDesignTokens.spacing8)
                            .padding(.vertical, PanelDesignTokens.rowSpacing)
                            .frame(maxWidth: .infinity, minHeight: PanelDesignTokens.primaryControlHeight, alignment: .leading)
                            .background(curve.id == baseline?.id ? EQEditorDesign.selection : Color.clear,
                                        in: RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || localBusy || confirmDelete)
                        .help(curve.name)
                        .accessibilityAddTraits(curve.id == baseline?.id ? .isSelected : [])
                    }
                    if creating {
                        Label(L10n.t("新曲线 · 草稿"), systemImage: "plus.circle")
                            .font(.subheadline).foregroundStyle(Color.accentColor)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(EQEditorDesign.selection, in: RoundedRectangle(cornerRadius: PanelDesignTokens.controlRadius))
                    }
                    PanelDivider()
                    LocalEQSelection(schemes: localSchemes, selection: $selection, delete: requestDeleteLocal)
                        .disabled(localBusy || localReadOnly || busy || confirmDelete)
                    if selection == nil {
                        Text(L10n.t("回退到 v1.6 前，请先导出 EQ 备份。旧版只读取保留的旧方案，不读取新场景；新旧方案不会双向同步。"))
                            .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(localSchemes) { scheme in
                            HStack(spacing: 4) {
                                Button { requestDeparture(.local(scheme)) } label: {
                                    Label(scheme.name, systemImage: "internaldrive")
                                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .disabled(busy || localBusy || confirmDelete)
                                .help("\(scheme.name)：载入为草稿，不会写入耳机")
                                Menu {
                                    Button(L10n.t("另存副本")) { duplicateLocal(scheme) }
                                        .disabled(localReadOnly)
                                    Button(L10n.t("重命名")) { renameText = scheme.name; renameScheme = scheme }
                                        .disabled(localReadOnly)
                                    Button(L10n.t("删除"), role: .destructive) { requestDeleteLocal([scheme.id]) }
                                        .disabled(localReadOnly)
                                    Button(L10n.t("导出…")) { export([scheme]) }
                                } label: {
                                    Image(systemName: "ellipsis")
                                }
                                .menuStyle(.borderlessButton).fixedSize()
                                .disabled(busy || localBusy || confirmDelete)
                                .accessibilityLabel("管理本地方案：\(scheme.name)")
                                .help(referenceMessage(for: scheme))
                            }
                            .buttonStyle(.borderless).padding(.vertical, 5)
                        }
                    }
                    if let localError {
                        Text(localError).font(PanelDesignTokens.captionFont).foregroundStyle(.red)
                        Button(L10n.t("重读本地方案"), action: reloadLocalSchemes)
                            .disabled(localBusy)
                    }
                    if localReadOnly {
                        Menu(L10n.t("导出恢复数据")) {
                            Button(L10n.t("原库文件")) { exportRecovery(.library) }
                            Button(L10n.t("最后可读备份")) { exportRecovery(.backup) }
                            Button(L10n.t("保留的旧版数据")) { exportRecovery(.legacy) }
                        }.disabled(localBusy)
                    }
                }
            }
            if dirty {
                Text(L10n.t("切换或关闭前可保存、放弃或继续编辑；本地保存不会应用到耳机。"))
                    .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
            }
            Button { requestDeparture(.new) } label: {
                Label(L10n.t("新增曲线"), systemImage: "plus").frame(maxWidth: .infinity)
            }
            .controlSize(.regular).disabled(busy || localBusy || confirmDelete)
            Button { buds.refreshCustomEqualizer() } label: {
                Label(L10n.t("重新读取"), systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
            }
            .disabled(busy || !buds.isControlChannelOpen || buds.customEqualizerFeature == .loading)
        }
        .padding(PanelDesignTokens.spacing12).frame(width: 188)
        .background(.regularMaterial)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: PanelDesignTokens.rowSpacing) {
                    Text(L10n.t("曲线名称")).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                    TextField(L10n.t("例如：日常听歌"), text: Binding(get: { name }, set: { name = $0 }))
                        .font(PanelDesignTokens.sectionTitleFont)
                        .textFieldStyle(.roundedBorder).disabled(busy || localBusy || confirmDelete)
                        .accessibilityLabel(L10n.t("曲线名称"))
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
                        Text(L10n.t("本地已保存")).foregroundStyle(Color.accentColor)
                            .allowsHitTesting(false)
                            .accessibilityHidden(!savedLocally)
                            .transition(.opacity.animation(feedbackAnimation))
                    }
                }
                .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary).fixedSize()
            }
            PanelDivider()
            HStack {
                Text(L10n.t("十段均衡器")).font(PanelDesignTokens.sectionTitleFont)
                Text(L10n.t("±6 dB · 每步 1 dB")).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("全部归零")) { draft = Array(repeating: 0, count: 10) }
                    .disabled(busy || localBusy || confirmDelete || draft.allSatisfy { $0 == 0 })
            }
            EQCurvePreview(gains: draft, motion: motion)
                .id(drawingEpoch)
                .frame(height: 40)
                .accessibilityLabel(L10n.t("增益曲线预览"))
            HStack(alignment: .top, spacing: 0) {
                VStack {
                    Text("dB")
                    Text("+6").padding(.top, 24)
                    Spacer()
                    Text("0")
                    Spacer()
                    Text("−6")
                }
                .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                .frame(width: 24, height: 180)
                ForEach(CustomEqualizer.bandFrequencies.indices, id: \.self) { index in
                    VStack(spacing: PanelDesignTokens.spacing8) {
                        Button { draft[index] = 0 } label: {
                            Text(EQEditorDesign.gainLabel(draft[index]))
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .foregroundStyle(draft[index] == 0 ? Color.primary : Color.accentColor)
                                .frame(width: 38, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .help(L10n.t("点击将此频段归零"))
                        .accessibilityLabel("\(CustomEqualizer.bandFrequencies[index]) Hz 归零")
                        EQBandSlider(value: Binding(get: { draft[index] }, set: { draft[index] = $0 }), frequency: CustomEqualizer.bandFrequencies[index],
                            revision: inputRevision, begin: stopMotion,
                            release: { direction in
                                motion.start(from: draft, to: draft, band: index,
                                             direction: direction, reduced: reduceMotion)
                            })
                            .frame(width: 36, height: 150)
                        Text(EQEditorDesign.frequencyLabel(CustomEqualizer.bandFrequencies[index]))
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(busy || localBusy || confirmDelete)
                }
            }
            HStack {
                Text(L10n.t("低频")); Spacer(); Text(L10n.t("中频")); Spacer(); Text(L10n.t("高频 · Hz"))
            }
            .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary).padding(.leading, 24)
        }
        .padding(PanelDesignTokens.contentInset)
    }

    private var emptyState: some View {
        VStack(spacing: PanelDesignTokens.sectionSpacing) {
            Image(systemName: "slider.vertical.3").font(.system(size: 32)).foregroundStyle(.secondary)
            Text(L10n.t("从一条平直曲线开始")).font(.title3.weight(.semibold))
            Text(L10n.t("十个频段，按你的听感调整。"))
                .font(.subheadline).foregroundStyle(.secondary)
            Button(L10n.t("新增本地草稿")) { requestDeparture(.new) }.controlSize(.regular).disabled(busy || localBusy)
        }
        .frame(maxWidth: .infinity).padding(.vertical, PanelDesignTokens.spacing24)
    }

    private var statusText: String {
        if localBusy { return L10n.t("正在保存或读取 Mac 本地库…") }
        if let localError { return localError }
        if busy { return L10n.t("正在同步，等待耳机确认…") }
        if let rejection, rejection != L10n.t("已从耳机删除"), rejection != L10n.t("耳机读回已确认") { return rejection }
        if !buds.isControlChannelOpen { return L10n.t("耳机已断开；可在 Mac 保存和载入方案，连接后再应用。") }
        if case .loading = buds.customEqualizerFeature { return L10n.t("正在读取耳机曲线…") }
        if case .failed(let message) = buds.customEqualizerFeature { return message }
        if stale { return L10n.t("耳机曲线已变化；草稿已保留，请选择冲突处理方式。") }
        if (baseline != nil || creating) && target?.writePayload == nil { return L10n.t("请输入曲线名称（UTF-8 最多 212 字节）。") }
        if let message = buds.operations[.equalizer]?.phase.message { return message }
        if dirty { return savedLocally ? L10n.t("已保存到 Mac；草稿尚未应用到耳机。") : L10n.t("草稿尚未应用；关闭或切换时请选择保存、放弃或继续编辑。") }
        return rejection ?? buds.operations[.equalizer]?.phase.message ?? L10n.t("拖动推子调节，方向键微调；点击数值归零。")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.sectionSpacing) {
            HStack(spacing: PanelDesignTokens.spacing8) {
                if busy || localBusy || buds.customEqualizerFeature == .loading { ProgressView().controlSize(.small) }
                Text(footerStatusText)
                    .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary).lineLimit(2)
                    .contentTransition(.opacity)
                    .animation(feedbackAnimation, value: footerStatusText)
            }
            .frame(minHeight: PanelDesignTokens.secondaryControlHeight, alignment: .leading)
            // Action branches switch immediately: fading an outgoing destructive
            // button would retain its hit area and accessibility during removal.
            HStack(spacing: PanelDesignTokens.sectionSpacing) {
                Button(L10n.t("关闭")) { requestDeparture(.close) }
                    .keyboardShortcut(.cancelAction)
                if confirmDelete, let baseline {
                    Button(L10n.t("确认删除"), role: .destructive) { send(.delete, target: baseline); confirmDelete = false }
                        .disabled(!ready || stale)
                    Button(L10n.t("取消")) { confirmDelete = false }
                } else {
                    if baseline != nil && !creating {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label(L10n.t("删除"), systemImage: "trash")
                        }.disabled(!ready || dirty || stale || selection != nil || localBusy)
                    }
                    Spacer()
                    if dirty || stale {
                        Button(L10n.t("放弃修改"), action: discardDraft).disabled(busy || localBusy)
                    }
                    if coordinator.draft != nil {
                        if savedScheme != nil {
                            Button(L10n.t("更新此方案")) { saveLocal(update: true) }
                                .disabled(busy || localBusy || localReadOnly || target?.writePayload == nil || savedLocally)
                            Button(L10n.t("另存副本")) { saveLocal() }
                                .disabled(busy || localBusy || localReadOnly || target?.writePayload == nil)
                        } else {
                            Button(L10n.t("保存到 Mac")) { saveLocal() }
                                .disabled(busy || localBusy || localReadOnly || target?.writePayload == nil)
                        }
                        Button(creating ? L10n.t("新增并启用") : dirty ? L10n.t("保存并启用") : baseline?.isSelected == true ? L10n.t("已启用") : L10n.t("启用曲线")) {
                            guard let target else { return }
                            if creating { submitFresh(.create, target: target) }
                            else { send(.update, target: target) }
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(localBusy || !ready || stale || target?.writePayload == nil || (!creating && !dirty && baseline?.isSelected == true))
                    }
                }
            }
            .controlSize(.regular)
        }
        .padding(.horizontal, PanelDesignTokens.contentInset)
        .padding(.vertical, PanelDesignTokens.spacing8)
    }

    private func newCurve() {
        savedScheme = nil
        coordinator.startLocal(.newCurve(name: "自定义 \(curves.count + 1)"))
        rejection = nil
        confirmDelete = false
    }

    private func send(_ action: CustomEQAction, target: CustomEqualizer) {
        submitFresh(action, target: target)
    }

    @MainActor private func createAndActivate(_ target: CustomEqualizer, lease: DeviceWriteLease) async {
        creatingAndActivating = true
        rejection = nil
        defer { creatingAndActivating = false }
        let handle = buds.commandService.submit(.createAndActivate(target), source: "eqEditor", lease: lease)
        let receipt = await handle.result()
        if let feedback = EQEditorDesign.creationFeedback(receipt, curves: curves) {
            // On activation failure retain the created curve; never submit create again.
            if let curve = feedback.curve { load(curve) }
            rejection = feedback.message
        }
    }

    private func submitFresh(_ action: CustomEQAction, target: CustomEqualizer) {
        guard !busy, !localBusy, !stale else { return }
        let service = buds.commandService
        guard let lease = service.acquireWriteLease() else {
            rejection = L10n.t("控制通道未就绪或有其他写入，请稍后重试；草稿已保留。")
            return
        }
        preflighting = true
        rejection = L10n.t("正在重新读取最新耳机版本，尚未发送设置…")
        Task { @MainActor in
            defer { preflighting = false; service.releaseWriteLease(lease) }
            do {
                let readback = EQDraftReadback(service: service)
                let latest = try await readback.read()
                guard let prepared = coordinator.prepareSubmission(latest: latest) else {
                    rejection = L10n.t("耳机中的曲线已变化或删除；未发送设置，草稿已保留。")
                    return
                }
                if action == .create {
                    await createAndActivate(prepared.target, lease: lease)
                    return
                }
                guard let baseline = prepared.baseline else { return }
                let handle = service.submit(.manageCustomEqualizer(action, baseline: baseline,
                    target: action == .delete ? baseline : prepared.target), source: "eqEditor", lease: lease)
                let receipt = await handle.result()
                if receipt.result == .confirmed {
                    if action == .delete { load(nil); rejection = L10n.t("已从耳机删除，完整读回已确认") }
                    else if let confirmed = curves.first(where: { $0.id == prepared.target.id && $0.hasSameContent(as: prepared.target) }) {
                        load(confirmed); rejection = L10n.t("耳机完整读回已确认")
                    }
                } else {
                    if case .ready(let latest) = buds.customEqualizerFeature { coordinator.observe(latest) }
                    rejection = receipt.message ?? L10n.t("写后读回未确认；手机可能在预检后再次修改，请核对最新版本。")
                }
            } catch {
                rejection = error.localizedDescription
            }
        }
    }

    private func discardDraft() {
        confirmLoadRemote = true
    }

    private func load(_ curve: CustomEqualizer?) {
        savedScheme = nil
        coordinator.load(curve)
        confirmDelete = false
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
        if snapshot.isReadOnly || snapshot.library != localLibrary { selection = nil }
        localLibrary = snapshot.library
        localReadOnly = snapshot.isReadOnly
        localError = snapshot.readOnlyReason
    }

    private func saveLocal(update: Bool = false, departing: Bool = false, conflictCopy: Bool = false) {
        guard !localBusy, !localReadOnly, let target else { return }
        let previous = savedScheme
        let next = departing ? departure : nil
        departure = nil
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do {
                let saved: LocalEqualizerScheme
                if update, let previous {
                    saved = try await localStore.update(id: previous.id, curve: target, expectedRevision: previous.revision)
                } else { saved = try await localStore.save(target) }
                savedScheme = saved
                if conflictCopy { coordinator.keepAsLocalDraft() }
                coordinator.markSaved()
                acceptLocalSnapshot(try await localStore.snapshot())
                rejection = L10n.t("已保存到 Mac；尚未应用到耳机。")
                if let next { performDeparture(next) }
            } catch { await localFailure(error) }
        }
    }

    private func restoreLocal(_ scheme: LocalEqualizerScheme) {
        guard let curve = scheme.draft else { return }
        confirmDelete = false; rejection = nil
        inputRevision += 1
        if draft != curve.gains, coordinator.draft?.frequencies == curve.frequencies,
           curve.frequencies == CustomEqualizer.bandFrequencies,
           draft.count == curve.frequencies.count, curve.gains.count == draft.count {
            motion.start(from: draft, to: curve.gains, reduced: reduceMotion)
        } else {
            stopMotion()
        }
        coordinator.startLocal(curve, alreadySaved: true)
        savedScheme = scheme
    }

    private func requestDeleteLocal(_ ids: Set<UUID>) {
        guard !localBusy, !localReadOnly, !busy, !confirmDelete, !ids.isEmpty else { return }
        let expected = localLibrary
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do {
                let snapshot = try await localStore.reload()
                acceptLocalSnapshot(snapshot)
                guard !snapshot.isReadOnly else { return }
                guard snapshot.library == expected else {
                    localError = L10n.t("本地库已变化，请重新选择。")
                    return
                }
                deletion = LocalEQDeletion(ids: ids, library: expected)
            } catch { await localFailure(error) }
        }
    }

    private func deleteLocal(_ plan: LocalEQDeletion) {
        guard !localBusy, !localReadOnly, !busy, !confirmDelete else { return }
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do {
                try await localStore.delete(plan)
                if let savedScheme, plan.ids.contains(savedScheme.id) {
                    self.savedScheme = nil
                    coordinator.forgetLocalSave()
                }
                exportIDs.subtract(plan.ids)
                acceptLocalSnapshot(try await localStore.snapshot())
                rejection = "已删除 \(plan.ids.count) 个本地方案，场景快照和当前草稿已保留。"
            } catch LocalEqualizerStore.StoreError.staleRevision {
                await localFailure(LocalEqualizerStore.StoreError.staleRevision)
                localError = L10n.t("本地库已变化，未删除。请重新选择。")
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
                rejection = L10n.t("已保存副本到 Mac；尚未应用到耳机。")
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
                if savedScheme?.id == scheme.id {
                    let wasSaved = savedLocally
                    savedScheme = renamed
                    if wasSaved { name = renamed.name; coordinator.markSaved() }
                }
                acceptLocalSnapshot(try await localStore.snapshot())
                rejection = L10n.t("已重命名本地方案；场景仍使用保存时快照。")
            } catch { await localFailure(error) }
        }
    }

    @MainActor private func localFailure(_ error: Error) async {
        if let snapshot = try? await localStore.snapshot() { acceptLocalSnapshot(snapshot) }
        localError = error.localizedDescription
    }

    private func referenceMessage(for scheme: LocalEqualizerScheme) -> String {
        let references = localLibrary.scenes.filter {
            if case .customSnapshot(let snapshot) = $0.eq { return snapshot.sourceSchemeID == scheme.id }
            return false
        }
        return references.isEmpty ? L10n.t("仅删除 Mac 本地方案，保留当前草稿。")
            : "\(references.count) 个场景引用此方案（\(references.map(\.name).joined(separator: "、"))）；删除后保留快照并显示来源已删除。"
    }

    private func requestDeparture(_ next: Departure) {
        guard !localBusy else {
            rejection = L10n.t("本地文件操作尚未结束，请稍后关闭或切换。")
            return
        }
        if coordinator.needsDepartureDecision { departure = next; departurePrompt = true }
        else { performDeparture(next) }
    }

    private func finishDeparture() {
        guard let next = departure else { return }
        departure = nil
        performDeparture(next)
    }

    private func performDeparture(_ next: Departure) {
        switch next {
        case .remote(let curve): load(curves.first { $0.id == curve.id } ?? curve)
        case .local(let scheme): restoreLocal(scheme)
        case .new: newCurve()
        case .close: close()
        }
    }

    private var remoteReviewText: String {
        guard let remote = coordinator.remote else { return L10n.t("耳机曲线已删除；请保存本地副本，再显式新增到耳机。") }
        return "最新耳机版本：\(remote.name)\n增益：\(remote.gains.map { String($0) }.joined(separator: ", ")) dB\n"
            + "草稿：\(name)\n增益：\(draft.map { String($0) }.joined(separator: ", ")) dB\n"
            + L10n.t("核对后仍需再次提交。手机在预检后还可能更改，最终以写后完整读回为准。")
    }

    private var conflictView: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
            Label(coordinator.remote == nil ? L10n.t("耳机曲线已删除，草稿已保留") : L10n.t("耳机中的曲线已变化，草稿已保留"),
                  systemImage: "exclamationmark.triangle")
                .font(PanelDesignTokens.sectionTitleFont)
            Text(remoteReviewText).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
            HStack {
                Button(L10n.t("载入耳机版本")) { confirmLoadRemote = true }
                    .disabled(coordinator.remote == nil)
                Button(L10n.t("保留草稿为本地副本")) { saveLocal(conflictCopy: true) }
                    .disabled(localReadOnly || localBusy || target == nil)
                Button(L10n.t("核对后按最新版本覆盖")) { confirmOverwrite = true }
                    .disabled(coordinator.remote == nil)
            }
        }.padding(PanelDesignTokens.contentInset).disabled(busy || localBusy)
    }

    private func importPreviewView(_ preview: EQExchangeCodec.Preview) -> some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
            Text(L10n.t("导入预览")).font(PanelDesignTokens.sectionTitleFont)
            Text("新增 \(preview.additions.count) · 重复 \(preview.duplicateCount) · 无效 \(preview.invalidCount)")
            if !preview.reassignedIDs.isEmpty {
                Text("\(preview.reassignedIDs.count) 条 UUID 已存在但内容不同；将按下列新 UUID 新建，不覆盖原方案。")
                    .font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
            }
            ForEach(preview.additions) { scheme in
                VStack(alignment: .leading, spacing: 2) {
                    Text(scheme.name)
                    Text(scheme.id.uuidString).font(PanelDesignTokens.captionFont).foregroundStyle(.secondary)
                }
            }
            ForEach(preview.document.invalid, id: \.self) { message in
                Text(message).font(PanelDesignTokens.captionFont).foregroundStyle(.red)
            }
            Text(preview.invalidCount == 0 ? L10n.t("确认后只保存到 Mac，尚未应用到耳机。") : L10n.t("任一条无效，整批均不写入；请修正文件后重试。"))
                .font(PanelDesignTokens.captionFont)
            HStack {
                Button(L10n.t("确认导入"), action: confirmImport)
                    .disabled(!preview.canImport || localBusy || localReadOnly)
                Button(L10n.t("取消预览")) { importPreview = nil }.disabled(localBusy)
            }
        }.padding(PanelDesignTokens.contentInset)
    }

    private func openImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = L10n.t("选择 UTF-8 .air5eq.json 文件；先预览，确认后只保存到 Mac。")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            localBusy = true
            Task { @MainActor in
                defer { localBusy = false }
                do {
                    let document = try await EQExchangeFiles.shared.read(url)
                    let snapshot = try await localStore.snapshot()
                    acceptLocalSnapshot(snapshot)
                    importPreview = EQExchangeCodec.preview(document, library: snapshot.library)
                    rejection = nil
                } catch { localError = error.localizedDescription }
            }
        }
    }

    private func confirmImport() {
        guard let preview = importPreview, preview.canImport, !localBusy, !localReadOnly else { return }
        localBusy = true
        Task { @MainActor in
            defer { localBusy = false }
            do {
                switch try await EQExchangeCodec.confirm(preview, store: localStore) {
                case .previewChanged(let latest):
                    importPreview = latest
                    rejection = L10n.t("本地库已变化，已重新计算预览，请核对后再次确认。")
                case .imported(let schemes):
                    importPreview = nil
                    rejection = "已保存 \(schemes.count) 条到 Mac，尚未应用到耳机。"
                }
                acceptLocalSnapshot(try await localStore.snapshot())
            } catch { await localFailure(error) }
        }
    }

    private func export(_ selected: [LocalEqualizerScheme]) {
        guard !selected.isEmpty, !localBusy else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Equalizer.air5eq.json"
        panel.message = L10n.t("仅导出所选方案的名称、UUID、频点和增益。")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            localBusy = true
            Task { @MainActor in
                defer { localBusy = false }
                do {
                    try await EQExchangeFiles.shared.write(selected, to: url)
                    rejection = "已导出 \(selected.count) 条所选方案。"
                } catch { localError = error.localizedDescription }
            }
        }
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
                    rejection = L10n.t("恢复副本已导出；本地库仍为只读。")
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
            return (curve, L10n.t("已新增并启用，耳机读回已确认"))
        }
        let reason = receipt.message ?? L10n.t("未能确认启用，请重新读取后核对。")
        return (curve, curve == nil ? reason : "曲线已新增；启用未确认。\(reason)")
    }
}

/// Native AppKit slider keeps keyboard navigation, focus and VoiceOver behavior.
struct EQBandSlider: NSViewRepresentable {
    @Binding var value: Int8
    let frequency: UInt16
    var revision = 0
    var begin: () -> Void = {}
    var release: (Int) -> Void = { _ in }
    @Environment(\.isEnabled) private var isEnabled

    static func makeSlider() -> NSSlider {
        let slider = EQHapticSlider(frame: NSRect(x: 0, y: 0, width: 36, height: 180))
        slider.cell = EQTrackingCell()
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
        if let native = slider as? EQHapticSlider {
            if context.coordinator.revision != revision || native.doubleValue != Double(value) || !isEnabled {
                native.cancelInput()
            }
            context.coordinator.revision = revision
            native.beginInput = begin
            native.released = release
        }
        slider.doubleValue = Double(value)
        slider.isEnabled = isEnabled
        slider.setAccessibilityLabel("\(frequency) Hz 增益，单位 dB")
    }

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }
    @MainActor final class Coordinator: NSObject {
        var revision = 0
        var value: Binding<Int8>
        init(value: Binding<Int8>) { self.value = value }
        @objc func changed(_ sender: NSSlider) {
            let gain = Int8(max(-6, min(6, sender.doubleValue.rounded())))
            value.wrappedValue = gain
            (sender as? EQHapticSlider)?.didChangeGain(gain)
        }
    }
}

private struct LocalEQSelection: View {
    let schemes: [LocalEqualizerScheme]
    @Binding var selection: Set<UUID>?
    let delete: (Set<UUID>) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(L10n.t("Mac 本地方案")).foregroundStyle(.secondary)
                Spacer()
                Button(selection == nil ? L10n.t("选择") : L10n.t("取消")) {
                    selection = selection == nil ? [] : nil
                }.disabled(schemes.isEmpty)
            }
            if let selected = selection {
                let all = selected.count == schemes.count
                HStack {
                    Button(all ? L10n.t("取消全选") : L10n.t("全选")) {
                        selection = all ? [] : Set(schemes.map(\.id))
                    }
                    Spacer()
                    Button("删除 (\(selected.count))", role: .destructive) { delete(selected) }
                        .disabled(selected.isEmpty)
                }
                ForEach(schemes) { scheme in
                    Toggle(isOn: Binding(
                        get: { selection?.contains(scheme.id) == true },
                        set: { checked in
                            if checked { selection?.insert(scheme.id) }
                            else { selection?.remove(scheme.id) }
                        })) {
                        Text(scheme.deletionLabel(in: schemes)).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.checkbox).help(scheme.name)
                }
            }
        }
        .controlSize(.small).font(PanelDesignTokens.captionFont)
    }
}

private struct LocalEQSelectionPreview: PreviewProvider {
    static var previews: some View {
        let schemes = [L10n.t("通勤"), L10n.t("夜间低音"), L10n.t("人声增强与长名称截断预览")].map {
            LocalEqualizerScheme(name: $0, gainsDb: Array(repeating: 0, count: 10))
        }
        LocalEQSelection(schemes: schemes, selection: .constant([schemes[0].id, schemes[2].id]),
                         delete: { _ in })
            .padding(12).frame(width: 188)
    }
}
