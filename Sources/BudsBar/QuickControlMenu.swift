import AppKit
import BudsCore

@MainActor
final class QuickControlMenu: NSObject {
    private let buds: Buds
    private let scenes: SceneCoordinator?
    private let applyScene: (SceneDefinition) -> Void
    private let manageScenes: () -> Void

    init(buds: Buds, scenes: SceneCoordinator? = nil,
         applyScene: @escaping (SceneDefinition) -> Void = { _ in },
         manageScenes: @escaping () -> Void = {}) {
        self.buds = buds
        self.scenes = scenes
        self.applyScene = applyScene
        self.manageScenes = manageScenes
        super.init()
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let scenes {
            if buds.supportsCustomEqualizer {
                for scene in ScenePresentation.ordered(scenes.scenes) {
                    let configured = scenes.hasValidBinding(for: scene)
                    let item = NSMenuItem(
                    title: configured
                        ? scene.name
                        : L10n.pick(zh: "\(scene.name) · 需配置 EQ", en: "\(scene.name) · Configure EQ", ru: "\(scene.name) · Настройте EQ"),
                        action: #selector(chooseScene(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = scene.id
                    item.state = scenes.match(scene) == .matching ? .on : .off
                    item.isEnabled = !scenes.isRunning && !buds.isDeviceWriteBusy
                        && (!buds.isControlChannelOpen || configured)
                    menu.addItem(item)
                }
            }
            let manage = NSMenuItem(title: scenes.scenes.isEmpty ? L10n.t("创建场景…") : L10n.t("管理场景…"),
                action: #selector(openSceneEditor), keyEquivalent: "")
            manage.target = self
            menu.addItem(manage)
            menu.addItem(.separator())
        }
        // Fails loudly, succeeds quietly: the menu itself already shows the resulting state.
        let toggle = NSMenuItem(title: L10n.t("切换降噪 / 通透"), action: #selector(Buds.quickToggleFromMenu), keyEquivalent: "")
        toggle.target = buds
        toggle.isEnabled = buds.canQuickNoiseControl
        menu.addItem(toggle)
        menu.addItem(.separator())
        for mode in NoiseMode.allCases {
            let item = NSMenuItem(title: mode.label, action: #selector(Buds.chooseNoiseMode(_:)), keyEquivalent: "")
            item.target = buds
            item.representedObject = mode.rawValue
            item.state = buds.mode == mode ? NSControl.StateValue.on : NSControl.StateValue.off
            item.isEnabled = buds.canQuickNoiseControl
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for level in ANCLevel.allCases {
            let item = NSMenuItem(
                title: L10n.pick(zh: "降噪强度：\(level.label)", en: "ANC Depth: \(level.label)", ru: "Уровень ANC: \(level.label)"),
                action: #selector(Buds.chooseANCLevel(_:)),
                keyEquivalent: "")
            item.target = buds
            item.representedObject = level.rawValue
            item.state = buds.mode == .noiseCancellation && buds.ancLevel == level
                ? NSControl.StateValue.on : NSControl.StateValue.off
            item.isEnabled = buds.canQuickNoiseControl && buds.mode == .noiseCancellation
            menu.addItem(item)
        }
        return menu
    }

    @objc private func chooseScene(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let scene = scenes?.scenes.first(where: { $0.id == id }) else { return }
        applyScene(scene)
    }
    @objc private func openSceneEditor() { manageScenes() }
}
