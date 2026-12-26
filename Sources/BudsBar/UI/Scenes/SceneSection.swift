import BudsCore
import AppKit
import SwiftUI

struct SceneStatusRow: View {
    let state: SceneExecutionState
    var response = SceneResponse()
    let cancel: () -> Void
    let retry: () -> Void
    @State private var showsDetails = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ScenePresentation.status(state))
                    .font(.caption)
                    .foregroundStyle(state.failure == nil ? Color.secondary : Color.orange)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(ScenePresentation.status(state))
                if !state.steps.isEmpty {
                    SceneResponseStrip(run: state, response: response)
                }
            }
            if !state.phase.isTerminal {
                Button(L10n.t("取消"), action: cancel).buttonStyle(.borderless)
            } else if state.phase != .completed {
                Button(L10n.t("重试"), action: retry).buttonStyle(.borderless)
            }
            Button { showsDetails.toggle() } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.t("场景执行详情"))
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
    }
}

struct SceneSection: View {
    @Bindable var buds: Buds
    @Bindable var coordinator: SceneCoordinator
    @State private var response = SceneResponse()
    @State private var observer: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let manage: () -> Void
    let apply: (SceneDefinition) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if coordinator.scenes.isEmpty {
                Button(action: manage) { Label(L10n.t("创建场景"), systemImage: "plus.circle") }
                    .buttonStyle(.borderless)
            } else if buds.supportsCustomEqualizer {
                HStack {
                    Menu(L10n.t("选择场景")) {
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
                    Button(L10n.t("管理"), action: manage)
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L10n.t("管理场景"))
                        .help(L10n.t("管理场景"))
                }
                .frame(minHeight: 26)
            } else {
                Button(action: manage) { Label(L10n.t("管理 Mac 场景"), systemImage: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
                    .help(L10n.t("连接 Air5 Pro 后可应用；其他型号保留原有控制"))
            }
            if let state = coordinator.status {
                SceneStatusRow(state: state, response: response, cancel: coordinator.cancel, retry: retry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { subscribe() }
        .onDisappear { unsubscribe() }
        .onChange(of: session) { subscribe() }
        .onChange(of: reduceMotion) {
            response.setReduced(reduceMotion, now: ProcessInfo.processInfo.systemUptime)
        }
        .onChange(of: coordinator.status) { previous, current in
            guard ScenePresentation.shouldAnnounce(previous: previous, current: current, source: "panel"),
                  let state = current else { return }
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: ScenePresentation.status(state),
                           .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private struct Session: Equatable {
        let id: UUID
        let generation: UInt64
    }

    private var session: Session? {
        guard let current = coordinator.observation, current.connectionState == .ready else { return nil }
        return Session(id: current.sessionID, generation: current.state.connectionGeneration)
    }

    private func unsubscribe() {
        if let observer { coordinator.removeRunObserver(observer) }
        observer = nil
        response = SceneResponse()
    }

    private func subscribe() {
        unsubscribe()
        guard let session else { return }
        response.baseline(coordinator.status, style: coordinator.responseStyle, reduced: reduceMotion)
        observer = coordinator.observeRuns { run in
            guard run.sessionID == session.id, run.generation == session.generation else { return }
            response.receive(run, style: coordinator.responseStyle, now: ProcessInfo.processInfo.systemUptime)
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
        if !buds.isControlChannelOpen { return L10n.t("请先连接 Air5 Pro；场景不会排队到重连后执行") }
        if !coordinator.hasValidBinding(for: scene) { return L10n.t("需要在管理窗口配置 EQ") }
        return ScenePresentation.summary(scene)
    }

    private func retry() {
        guard let id = coordinator.status?.sceneID,
              let scene = coordinator.scenes.first(where: { $0.id == id }) else { return }
        select(scene)
    }
}
