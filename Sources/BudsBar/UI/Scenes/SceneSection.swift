import BudsCore
import AppKit
import SwiftUI

struct SceneStatusRow: View {
    let state: SceneExecutionState?
    let idleMessage: String
    let cancel: () -> Void
    let retry: () -> Void
    let announcementSource: String?
    @State private var showsDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: SceneExecutionState?, idleMessage: String, cancel: @escaping () -> Void,
         retry: @escaping () -> Void, announcementSource: String? = nil) {
        self.state = state
        self.idleMessage = idleMessage
        self.cancel = cancel
        self.retry = retry
        self.announcementSource = announcementSource
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(state.map(ScenePresentation.status) ?? idleMessage)
                .font(.caption)
                .foregroundStyle(state?.failure == nil ? Color.secondary : Color.orange)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(state.map(ScenePresentation.status) ?? idleMessage)
            if let state {
                if !state.phase.isTerminal {
                    Button("取消", action: cancel).buttonStyle(.borderless)
                } else if state.phase != .completed {
                    Button("重试", action: retry).buttonStyle(.borderless)
                }
                Button { showsDetails.toggle() } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("场景执行详情")
                .popover(isPresented: $showsDetails) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ScenePresentation.status(state)).font(.callout.weight(.medium))
                        Text(ScenePresentation.detail(state)).font(.caption).textSelection(.enabled)
                    }
                    .padding(16).frame(width: 300, alignment: .leading)
                }
            }
        }
        .frame(height: 42)
        .animation(MotionTokens.state(reduceMotion: reduceMotion), value: state?.phase)
        .onChange(of: state) { previous, current in
            guard ScenePresentation.shouldAnnounce(previous: previous, current: current, source: announcementSource),
                  let state = current else { return }
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: ScenePresentation.status(state),
                           .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }
}

struct SceneSection: View {
    @Bindable var buds: Buds
    @Bindable var coordinator: SceneCoordinator
    let manage: () -> Void
    let apply: (SceneDefinition) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if coordinator.scenes.isEmpty {
                Button(action: manage) { Label("创建场景", systemImage: "plus.circle") }
                    .buttonStyle(.borderless)
            } else if buds.supportsCustomEqualizer {
                HStack(spacing: 8) {
                    ForEach(ScenePresentation.favorites(coordinator.scenes)) { scene in
                        Button { select(scene) } label: {
                            Text(scene.name).font(.caption.weight(.medium)).lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(coordinator.match(scene) == .matching ? .accentColor : .secondary)
                        .disabled(coordinator.isRunning || buds.isDeviceWriteBusy)
                        .accessibilityLabel("\(scene.name)，\(ScenePresentation.summary(scene))")
                        .help(help(scene))
                    }
                    if !ScenePresentation.overflow(coordinator.scenes).isEmpty {
                        Menu {
                            ForEach(ScenePresentation.overflow(coordinator.scenes)) { scene in
                                Button(scene.name) { select(scene) }
                                    .disabled(coordinator.isRunning || buds.isDeviceWriteBusy)
                            }
                        } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .accessibilityLabel("更多场景")
                    }
                    Button(action: manage) { Image(systemName: "slider.horizontal.3") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("管理场景")
                }
                SceneStatusRow(state: coordinator.status,
                    idleMessage: buds.isControlChannelOpen ? "选择场景，逐项确认" : "离线 · 可管理场景",
                    cancel: coordinator.cancel, retry: retry, announcementSource: "panel")
            } else {
                Button(action: manage) { Label("管理 Mac 场景", systemImage: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
                    .help("连接 Air5 Pro 后可应用；其他型号保留原有控制")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func select(_ scene: SceneDefinition) {
        if buds.isControlChannelOpen && !coordinator.hasValidBinding(for: scene) { manage() }
        else { apply(scene) }
    }

    private func help(_ scene: SceneDefinition) -> String {
        if !buds.isControlChannelOpen { return "请先连接 Air5 Pro；场景不会排队到重连后执行" }
        if !coordinator.hasValidBinding(for: scene) { return "需要在管理窗口配置 EQ" }
        return ScenePresentation.summary(scene)
    }

    private func retry() {
        guard let id = coordinator.status?.sceneID,
              let scene = coordinator.scenes.first(where: { $0.id == id }) else { return }
        select(scene)
    }
}
