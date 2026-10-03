import AppIntents

struct EarbudsAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ApplyEarbudSceneIntent(),
                    phrases: ["用 \(.applicationName) 应用 \(\.$scene)"],
                    shortTitle: "应用耳机场景", systemImageName: "slider.horizontal.3")
        AppShortcut(intent: SetEarbudNoiseIntent(),
                    phrases: ["用 \(.applicationName) 设置 \(\.$mode)"],
                    shortTitle: "设置降噪", systemImageName: "earbuds")
        AppShortcut(intent: SetEarbudGameModeIntent(),
                    phrases: ["用 \(.applicationName) 设置游戏模式"],
                    shortTitle: "设置游戏模式", systemImageName: "gamecontroller")
        AppShortcut(intent: GetEarbudStatusIntent(),
                    phrases: ["用 \(.applicationName) 获取耳机状态"],
                    shortTitle: "耳机状态", systemImageName: "battery.100")
    }
}
