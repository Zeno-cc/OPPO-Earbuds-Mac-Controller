import BudsCore
import AppKit
import SwiftUI

struct SceneStatusRow: View {
    let state: SceneExecutionState
    let cancel: () -> Void
    let retry: () -> Void
    @State private var showsDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Text(ScenePresentation.status(state))
                .font(.caption)
                .foregroundStyle(state.failure == nil ? Color.secondary : Color.orange)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(ScenePresentation.status(state))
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
                    SectionHeader(ScenePresentation.status(state))
                    Text(ScenePresentation.detail(state))
                        .font(PanelDesignTokens.bodyFont)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(PanelDesignTokens.contentInset).frame(width: 300, alignment: .leading)
            }
        }
        .frame(height: 42)
        .animation(MotionTokens.state(reduceMotion: reduceMotion), value: state.phase)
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
                HStack {
                    Menu("选择场景") {
                        let favorites = ScenePresentation.favorites(coordinator.scenes)
                        let others = ScenePresentation.overflow(coordinator.scenes)
                        sceneItems(favorites)
                        if !favorites.isEmpty && !others.isEmpty { Divider() }
                        sceneItems(others)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(coordinator.isRunning || buds.isDeviceWriteBusy)

                    Spacer()
                    Button("管理", action: manage)
                        .buttonStyle(.borderless)
                        .accessibilityLabel("管理场景")
                        .help("管理场景")
                }
                .frame(minHeight: 26)
            } else {
                Button(action: manage) { Label("管理 Mac 场景", systemImage: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
                    .help("连接 Air5 Pro 后可应用；其他型号保留原有控制")
            }
            if let state = coordinator.status {
                SceneStatusRow(state: state, cancel: coordinator.cancel, retry: retry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: coordinator.status) { previous, current in
            guard ScenePresentation.shouldAnnounce(previous: previous, current: current, source: "panel"),
                  let state = current else { return }
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: ScenePresentation.status(state),
                           .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private func sceneItems(_ scenes: [SceneDefinition]) -> some View {
        ForEach(scenes) { scene in
            Button {
                select(scene)
            } label: {
                if coordinator.match(scene) == .matching {
                    Label(scene.name, systemImage: "checkmark")
                } else {
                    Text(scene.name)
                }
            }
            .accessibilityLabel("\(scene.name)，\(ScenePresentation.summary(scene))")
            .help(help(scene))
        }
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
