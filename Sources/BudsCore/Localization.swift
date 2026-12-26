import Foundation
import Observation

public enum ResolvedLanguage: String, CaseIterable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"
    case ru = "ru"
}

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case english = "en"
    case russian = "ru"
    case chineseSimplified = "zh-Hans"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system:
            return L10n.pick(zh: "跟随系统", en: "System", ru: "Системный")
        case .english:
            return "English"
        case .russian:
            return "Русский"
        case .chineseSimplified:
            return "简体中文"
        }
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .english:
            return .en
        case .russian:
            return .ru
        case .chineseSimplified:
            return .zhHans
        case .system:
            for code in preferredLanguages {
                let lower = code.lowercased()
                if lower.hasPrefix("ru") { return .ru }
                if lower.hasPrefix("zh") { return .zhHans }
                if lower.hasPrefix("en") { return .en }
            }
            return .en
        }
    }
}

@Observable
public final class LocalizationStore {
    public static let shared = LocalizationStore()
    public static let defaultsKey = "appLanguage"

    public var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.defaultsKey)
        }
    }

    /// Optional override for deterministic unit testing without mutating UserDefaults.
    public var overrideLanguage: ResolvedLanguage?

    public var resolvedLanguage: ResolvedLanguage {
        if let overrideLanguage { return overrideLanguage }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        {
            return .zhHans
        }
        return language.resolved()
    }

    public init() {
        if let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
           let stored = AppLanguage(rawValue: raw)
        {
            self.language = stored
        } else {
            self.language = .system
        }
    }
}

public enum L10n {
    public static var currentLanguage: ResolvedLanguage {
        LocalizationStore.shared.resolvedLanguage
    }

    public static func pick(zh: String, en: String, ru: String) -> String {
        switch currentLanguage {
        case .zhHans: return zh
        case .en: return en
        case .ru: return ru
        }
    }

    public static func t(_ zh: String) -> String {
        guard let entry = translations[zh] ?? v18Translations[zh] else { return zh }
        switch currentLanguage {
        case .zhHans: return zh
        case .en: return entry.en
        case .ru: return entry.ru
        }
    }

    public static let translations: [String: (en: String, ru: String)] = [
        // Common / Shared
        "耳机": ("Earbuds", "Наушники"),
        "左耳": ("Left", "Левый"),
        "右耳": ("Right", "Правый"),
        "充电盒": ("Case", "Кейс"),
        "盒": ("Case", "Кейс"),
        "重试": ("Retry", "Повторить"),
        "取消": ("Cancel", "Отмена"),
        "删除": ("Delete", "Удалить"),
        "确认删除": ("Confirm Delete", "Подтвердить удаление"),
        "退出": ("Quit", "Выйти"),
        "关于": ("About", "О приложении"),
        "详情": ("Details", "Подробнее"),
        "设备": ("Device", "Устройство"),
        "连接": ("Connect", "Подключить"),
        "断开连接": ("Disconnect", "Отключить"),
        "连接耳机": ("Connect Earbuds", "Подключить наушники"),
        "已连接": ("Connected", "Подключено"),
        "未连接": ("Disconnected", "Не подключено"),
        "正在连接": ("Connecting", "Подключение"),
        "正在断开": ("Disconnecting", "Отключение"),
        "未配对": ("Not Paired", "Не сопряжено"),
        "请选择设备": ("Select Device", "Выберите устройство"),
        "耳机控制": ("Earbuds Control", "Управление наушниками"),
        "正在同步": ("Syncing", "Синхронизация"),
        "已选中": ("Selected", "Выбрано"),
        "正常": ("OK", "ОК"),

        // Noise Control & Protocol
        "降噪": ("ANC", "Шумоподавление"),
        "关闭": ("Off", "Выкл"),
        "通透": ("Transparency", "Прозрачность"),
        "轻度": ("Mild", "Лёгкое"),
        "中度": ("Moderate", "Умеренное"),
        "深度": ("Deep", "Глубокое"),
        "智能": ("Smart", "Умное"),
        "适合家庭和办公室等安静场所": (
            "Best for quiet places like home or office",
            "Для тихих мест: дома или в офисе"
        ),
        "适合街道和商场等嘈杂场所": (
            "Best for noisy places like streets or malls",
            "Для шумных мест: улиц и торговых центров"
        ),
        "适合飞机和火车等非常嘈杂的场所": (
            "Best for very loud places like planes or trains",
            "Для очень шумных мест: самолётов и поездов"
        ),
        "耳机自动选择降噪强度": (
            "Automatically adjusts noise cancellation depth",
            "Наушники автоматически подбирают уровень"
        ),
        "降噪模式": ("Noise Control Mode", "Режим шумоподавления"),
        "降噪强度": ("ANC Depth", "Уровень шумоподавления"),
        "降噪强度未知": ("ANC depth unknown", "Уровень шумоподавления неизвестен"),
        "降噪说明": ("Noise Control Guide", "О режимах шумоподавления"),
        "降低环境噪声。": ("Reduces ambient noise.", "Снижает окружающий шум."),
        "让周围声音自然进入。": ("Lets surrounding sounds in naturally.", "Естественно пропускает звуки окружения."),
        "关闭主动降噪与通透模式。": ("Turns off ANC and Transparency mode.", "Отключает шумоподавление и прозрачность."),
        "切换降噪 / 通透": ("Toggle ANC / Transparency", "Переключить ANC / Прозрачность"),
        "正在等待控制通道…": ("Waiting for control channel…", "Ожидание канала управления…"),

        // Sound & Equalizer
        "音效": ("Sound", "Звук"),
        "大师调音": ("Enco Master", "Эквалайзер"),
        "至臻原音": ("Original", "Оригинал"),
        "纯享人声": ("Vocals", "Вокал"),
        "澎湃低音": ("Bass", "Басы"),
        "均衡器预设": ("Equalizer Presets", "Пресеты эквалайзера"),
        "正在读取均衡器…": ("Reading equalizer…", "Чтение эквалайзера…"),
        "当前均衡器模式暂未识别": ("Current equalizer mode not recognized", "Текущий режим эквалайзера не распознан"),
        "自定义均衡器": ("Custom Equalizer", "Пользовательский эквалайзер"),
        "编辑耳机曲线或 Mac 本地方案": (
            "Edit earbud curves or local Mac presets",
            "Редактировать кривые наушников или локальные пресеты Mac"
        ),
        "游戏模式": ("Game Mode", "Игровой режим"),
        "降低游戏声音延迟": ("Reduces audio latency for gaming", "Снижает задержку звука в играх"),
        "正在读取游戏模式…": ("Reading game mode…", "Чтение игрового режима…"),
        "正在同步游戏模式": ("Syncing game mode", "Синхронизация игрового режима"),

        // Custom Equalizer Window
        "自定义 EQ": ("Custom EQ", "Пользовательский EQ"),
        "草稿未应用": ("Draft not applied", "Черновик не применён"),
        "耳机状态待更新": ("Earbuds state outdated", "Данные наушников устарели"),
        "使用中": ("Active", "Активно"),
        "未启用": ("Inactive", "Неактивно"),
        "已从耳机删除": ("Deleted from earbuds", "Удалено из наушников"),
        "耳机读回已确认": ("Confirmed by earbuds", "Подтверждено наушниками"),
        "自定义曲线": ("Custom Curves", "Пользовательские кривые"),
        "保存在耳机中": ("Saved on earbuds", "Сохранены в наушниках"),
        "新曲线 · 草稿": ("New Curve · Draft", "Новая кривая · Черновик"),
        "Mac 本地方案": ("Local Mac Presets", "Локальные пресеты Mac"),
        "Mac 本地 EQ 方案": ("Local Mac EQ Presets", "Локальные пресеты EQ на Mac"),
        "离线编辑和保存方案；连接 Air5 Pro 后再应用": (
            "Edit and save presets offline; apply when Air5 Pro is connected",
            "Редактируйте и сохраняйте пресеты офлайн; примените после подключения Air5 Pro"
        ),
        "载入为新增草稿，不会写入耳机": (
            "Load as a new draft without writing to earbuds",
            "Загрузить как черновик без записи в наушники"
        ),
        "仅删除 Mac 上的方案，保留当前草稿": (
            "Delete only the local preset on Mac, keeping current draft",
            "Удалить только пресет на Mac, сохранив текущий черновик"
        ),
        "重读本地方案": ("Reload Local Presets", "Обновить локальные пресеты"),
        "应用或放弃草稿后，可切换曲线。本地保存不会应用到耳机。": (
            "Apply or discard the draft to switch curves. Saving locally does not apply to earbuds.",
            "Примените или отмените черновик для смены кривой. Локальное сохранение не записывается в наушники."
        ),
        "新增曲线": ("New Curve", "Новая кривая"),
        "重新读取": ("Reload", "Перечитать"),
        "曲线名称": ("Curve Name", "Название кривой"),
        "例如：日常听歌": ("e.g. Daily Listening", "Например: На каждый день"),
        "本地已保存": ("Saved Locally", "Сохранено на Mac"),
        "保存到 Mac": ("Save to Mac", "Сохранить на Mac"),
        "十段均衡器": ("10-Band Equalizer", "10-полосный эквалайзер"),
        "±6 dB · 每步 1 dB": ("±6 dB · 1 dB step", "±6 дБ · шаг 1 дБ"),
        "全部归零": ("Reset All", "Сбросить всё"),
        "增益曲线预览": ("Gain curve preview", "Предпросмотр кривой"),
        "点击将此频段归零": ("Click to reset this band to 0 dB", "Нажмите, чтобы сбросить полосу в 0 дБ"),
        "低频": ("Bass", "Низкие"),
        "中频": ("Mid", "Средние"),
        "高频 · Hz": ("Treble · Hz", "Высокие · Гц"),
        "从一条平直曲线开始": ("Start from a flat curve", "Начните с ровной кривой"),
        "十个频段，按你的听感调整。": ("Ten bands, tuned to your ears.", "Десять полос — настройте звук под себя."),
        "新增本地草稿": ("New Local Draft", "Новый локальный черновик"),
        "正在同步，等待耳机确认…": ("Syncing, waiting for earbuds…", "Синхронизация, ожидание ответа наушников…"),
        "耳机已断开；可在 Mac 保存和载入方案，连接后再应用。": (
            "Earbuds disconnected; you can save/load presets on Mac and apply when connected.",
            "Наушники отключены; можно сохранять и загружать пресеты на Mac и применить после подключения."
        ),
        "正在读取耳机曲线…": ("Reading earbud curves…", "Чтение кривых из наушников…"),
        "耳机曲线已变化，请放弃草稿后重新选择。": (
            "Earbud curves changed; discard draft and select again.",
            "Кривые наушников изменились; отмените черновик и выберите заново."
        ),
        "请输入曲线名称（UTF-8 最多 212 字节）。": (
            "Enter a curve name (up to 212 UTF-8 bytes).",
            "Введите название кривой (до 212 байт UTF-8)."
        ),
        "已保存到 Mac；草稿尚未应用到耳机。": (
            "Saved to Mac; draft has not been applied to earbuds yet.",
            "Сохранено на Mac; черновик ещё не применён к наушникам."
        ),
        "草稿尚未应用；可保存到 Mac，关闭会丢弃未保存的草稿。": (
            "Draft not applied; save to Mac or closing will discard unsaved changes.",
            "Черновик не применён; сохраните на Mac, иначе закрытие удалит изменения."
        ),
        "拖动推子调节，方向键微调；点击数值归零。": (
            "Drag sliders or use arrow keys; click value to reset to 0.",
            "Перетаскивайте ползунки или используйте стрелки; нажмите на значение для сброса."
        ),
        "放弃修改": ("Discard", "Отменить"),
        "新增并启用": ("Create & Apply", "Создать и применить"),
        "保存并启用": ("Save & Apply", "Сохранить и применить"),
        "已启用": ("Applied", "Применено"),
        "启用曲线": ("Apply Curve", "Применить кривую"),
        "提交未被接受，请重新读取并核对曲线": (
            "Submission rejected; please reload and verify the curve.",
            "Изменение отклонено; перечитайте и проверьте кривую."
        ),
        "方案无效：名称不能为空且最多 212 字节，十段增益须在 ±6 dB 内。": (
            "Invalid preset: name must be non-empty (max 212 bytes) and all 10 bands within ±6 dB.",
            "Некорректный пресет: имя не должно быть пустым (макс. 212 байт), а полосы — в пределах ±6 дБ."
        ),
        "本地方案数据无法读取，原数据已保留，未覆盖或删除。": (
            "Failed to read local presets; original data was preserved.",
            "Не удалось прочитать локальные пресеты; исходные данные сохранены."
        ),

        // Settings & Inspector
        "偏好": ("Preferences", "Настройки"),
        "显示 Dock 图标": ("Show Dock Icon", "Показывать иконку в Dock"),
        "关闭后仍可从菜单栏打开设置": (
            "You can still open settings from the menu bar when disabled",
            "Настройки останутся доступны из строки меню"
        ),
        "开机自动启动": ("Launch at Login", "Запускать при входе"),
        "低电量通知": ("Low Battery Alerts", "Уведомления о низком заряде"),
        "连接体验": ("Connection HUD", "Уведомления о подключении"),
        "连接状态浮窗": ("Connected HUD", "Всплывающее окно подключения"),
        "重新连接浮窗": ("Reconnected HUD", "Окно повторного подключения"),
        "意外断开浮窗": ("Unexpected Disconnect HUD", "Окно внезапного отключения"),
        "菜单栏": ("Menu Bar", "Строка меню"),
        "显示 L / R / C 电量": ("Show L / R / C Battery", "Показывать заряд L / R / C"),
        "耳机电量固定显示左右耳与充电盒；未读到的槽位显示 “—”，不会用合并电量推断。": (
            "Always displays Left, Right, and Case slots; unread slots show “—”.",
            "Всегда показывает левый, правый наушник и кейс; неизвестные значения показаны как «—»."
        ),
        "快速控制": ("Quick Control", "Быстрое управление"),
        "Option + 点击菜单栏图标始终可用；右键可打开完整菜单。": (
            "Option-click the menu bar icon anytime; right-click for the full menu.",
            "Option + клик по иконке в строке меню работает всегда; правый клик открывает меню."
        ),
        "型号": ("Model", "Модель"),
        "固件": ("Firmware", "Прошивка"),
        "正在读取设备信息…": ("Reading device info…", "Чтение данных устройства…"),
        "设备信息尚未读取": ("Device info not read yet", "Данные устройства ещё не прочитаны"),
        "重新读取型号和固件；不会清除已有信息": (
            "Re-read model and firmware without clearing existing info",
            "Перечитать модель и прошивку без сброса текущих данных"
        ),
        "读取已取消": ("Read cancelled", "Чтение отменено"),
        "正在刷新设备信息…": ("Refreshing device info…", "Обновление данных устройства…"),
        "设备信息已刷新": ("Device info refreshed", "Данные устройства обновлены"),
        "刷新设备信息": ("Refresh device info", "Обновить данные устройства"),
        "请在系统设置 > 通用 > 登录项中允许耳机控制启动。": (
            "Please allow Earbuds Control in System Settings > General > Login Items.",
            "Разрешите запуск в «Системные настройки → Основные → Объекты входа»."
        ),
        "低电量通知未开启，请在系统设置 > 通知中允许耳机控制发送通知。": (
            "Low battery notifications are disabled. Enable them in System Settings > Notifications.",
            "Уведомления о низком заряде отключены. Разрешите их в «Системные настройки → Уведомления»."
        ),

        // Hotkey Recorder
        "按下组合键…": ("Press shortcut…", "Нажмите клавиши…"),
        "未设置": ("Not Set", "Не задано"),
        "按 Esc 取消，按 Delete 清除": ("Press Esc to cancel, Delete to clear", "Esc — отмена, Delete — очистить"),
        "点击后按下新的组合键": ("Click and press a new shortcut", "Нажмите и введите новое сочетание"),
        "清除快捷键": ("Clear shortcut", "Очистить сочетание"),
        "需要 Command、Option 或 Control": ("Requires Command, Option, or Control", "Нужна клавиша Command, Option или Control"),
        "在任意应用中切换降噪与通透": ("Toggle ANC & Transparency from any app", "Переключайте ANC и Прозрачность из любого приложения"),
        "至少需要一个 Command、Option 或 Control 修饰键": (
            "Requires at least one Command, Option, or Control modifier",
            "Требуется хотя бы один модификатор: Command, Option или Control"
        ),
        "该组合已被系统或其他应用占用，请换一个": (
            "This shortcut is already in use by the system or another app",
            "Это сочетание уже занято системой или другим приложением"
        ),
        "无法注册该组合键": ("Unable to register this shortcut", "Не удалось зарегистрировать сочетание"),

        // Battery & Ear State
        "左耳 · 状态待确认": ("Left · Pending", "Левый · уточняется"),
        "右耳 · 状态待确认": ("Right · Pending", "Правый · уточняется"),
        "正在读取电量…": ("Reading battery…", "Чтение заряда…"),

        // Panel notes
        "此型号尚未适配控制功能": ("Controls not yet supported for this model", "Управление для этой модели ещё не поддерживается"),
        "当前仍会显示耳机能够上报的电量，但不会发送降噪等型号专用命令。": (
            "Reported battery levels are still shown, but model-specific commands like ANC are disabled.",
            "Уровень заряда отображается, но команды шумоподавления для этой модели отключены."
        ),
        "检测到多副兼容耳机，请从上方列表选择要控制的设备。": (
            "Multiple compatible earbuds detected. Select one from the list above.",
            "Найдено несколько совместимых наушников. Выберите нужные в списке выше."
        ),
        "请将耳机从充电盒中取出，然后点击连接。": (
            "Take the earbuds out of the case, then click Connect.",
            "Достаньте наушники из кейса и нажмите «Подключить»."
        ),
        "没有找到支持此协议的已配对耳机。请先在蓝牙设置中配对 OPPO 耳机。": (
            "No paired compatible earbuds found. Pair your OPPO earbuds in Bluetooth Settings first.",
            "Совместимые наушники не найдены. Сначала подключите наушники OPPO в настройках Bluetooth."
        ),

        // Quick Action HUD & Connection HUD
        "正在读取当前模式…": ("Reading current mode…", "Чтение текущего режима…"),
        "正在切换降噪模式…": ("Switching noise mode…", "Переключение режима шумоподавления…"),
        "已重新连接": ("Reconnected", "Переподключено"),
        "连接已断开": ("Disconnected", "Соединение разорвано"),

        // Repository Footer
        "查看项目源码与更新": ("View source code and releases", "Открыть исходный код и релизы"),
        "在浏览器打开 GitHub 仓库": ("Open GitHub repository in browser", "Открыть репозиторий GitHub в браузере"),
        "打开失败，请重试": ("Failed to open, please retry", "Не удалось открыть, попробуйте снова"),
        "在 GitHub 上支持这个项目": ("Support this project on GitHub", "Поддержать проект на GitHub"),
        "前往 GitHub 为项目 Star": ("Star this project on GitHub", "Поставить звёздочку на GitHub"),

        // Updates
        "点击查询最新版本；右键可设置自动检查更新": (
            "Click to check for updates; right-click for automatic update settings",
            "Нажмите для проверки обновлений; правый клик — настройки автопроверки"
        ),
        "点击查看并安装更新；右键可设置自动检查更新": (
            "Click to view and install update; right-click for automatic update settings",
            "Нажмите для просмотра и установки; правый клик — настройки автопроверки"
        ),
        "自动检查更新": ("Automatically Check for Updates", "Автоматически проверять обновления"),
        "在 GitHub 查看发布记录": ("View Releases on GitHub", "Посмотреть релизы на GitHub"),
        "检查更新失败，点击重试": ("Update check failed, click to retry", "Ошибка проверки обновлений, нажмите для повтора"),
        "随时保持最新": ("Stay up to date", "Всегда актуальная версия"),
        "正在检查更新…": ("Checking for updates…", "Проверка обновлений…"),
        "暂无可安装的更新": ("No updates available", "Обновлений нет"),
        "正在验证更新…": ("Verifying update…", "Проверка подписи обновления…"),
        "正在安装更新…": ("Installing update…", "Установка обновления…"),
        "更新未完成": ("Update incomplete", "Обновление не завершено"),
        "此构建未启用安全更新": ("Secure updates disabled in this build", "Обновления отключены в этой сборке"),
        "请稍后重试。当前版本仍可正常使用。": (
            "Please try again later. You can keep using the current version.",
            "Попробуйте позже. Текущая версия продолжает работать."
        ),
        "正在连接官方更新源，不影响耳机控制。": (
            "Connecting to update server; earbud controls remain available.",
            "Подключение к серверу обновлений; управление наушниками доступно."
        ),
        "请在更新窗口中继续；设置和 Mac 本地 EQ 方案会保留。": (
            "Continue in the update window; your settings and local Mac EQ presets are preserved.",
            "Продолжите в окне обновления; настройки и локальные пресеты EQ сохранятся."
        ),
        "更新包经签名验证，确认后再安装并重启。": (
            "Updates are cryptographically signed and only installed after confirmation.",
            "Обновления проверяются подписью и устанавливаются после подтверждения."
        ),
        "版本未知": ("Unknown version", "Неизвестная версия"),
        "请使用已打包的 App，命令行构建不启动更新。": (
            "Use the packaged app; CLI builds do not run the updater.",
            "Используйте собранный .app; консольная сборка не поддерживает обновления."
        ),
        "发布者需要配置更新公钥。当前构建不会下载或安装未验证的更新。": (
            "Update public key is not configured. Unverified updates will not be installed.",
            "Публичный ключ обновлений не настроен. Непроверенные обновления не устанавливаются."
        ),
        "无法启动安全更新，请使用官方安装包。": (
            "Unable to start secure updater. Please use the official package.",
            "Не удалось запустить обновление. Используйте официальный пакет."
        ),

        // What's New
        "反馈更清楚，操作更连贯": ("Clearer feedback, smoother experience", "Чёткая обратная связь и плавная работа"),
        "清楚的操作反馈": ("Clear Operation Feedback", "Понятная обратная связь"),
        "等待、成功和失败分别提示；耳机确认后才更新选中状态。": (
            "Distinct states for pending, success, and failure; selection updates after earbud confirmation.",
            "Отдельные индикаторы ожидания, успеха и ошибки; выбор обновляется после подтверждения наушниками."
        ),
        "连贯的连接浮窗": ("Continuous Connection HUD", "Плавные уведомления о подключении"),
        "连续事件原位衔接，鼠标悬停可继续阅读；过时提示及时撤下。": (
            "Consecutive events transition in place, hover to pause dismissal, stale notices clear automatically.",
            "Последовательные события плавно сменяют друг друга, наведение удерживает окно."
        ),
        "EQ 触觉刻度": ("Haptic EQ Ticks", "Тактильный отклик EQ"),
        "支持的触控板上，拖动跨过刻度会有触觉反馈，归零使用不同触感。": (
            "Supported trackpads provide haptic ticks across steps, with a distinct feel at 0 dB.",
            "На поддерживаемых трекпадах есть тактильный отклик по шагам и отдельный щелчок на 0 дБ."
        ),
        "减少动态效果": ("Reduce Motion Support", "Поддержка «Уменьшения движения»"),
        "跟随系统设置，以简短淡入淡出替代自定义移动、缩放和弹性形变。": (
            "Follows macOS Accessibility settings, replacing spring motion with subtle fades.",
            "Следует системным настройкам macOS, заменяя сложные анимации плавным появлением."
        ),
        "知道了": ("Got It", "Понятно"),

        // Errors & Session / Transport
        "降噪切换未能发送": ("Failed to send noise control change", "Не удалось отправить переключение шумоподавления"),
        "未收到当前模式，未执行切换": ("Current mode not received; toggle skipped", "Текущий режим не получен; переключение отменено"),
        "此耳机型号尚未适配降噪控制": ("Noise control is not yet supported for this model", "Шумоподавление для этой модели ещё не поддерживается"),
        "控制通道尚未就绪": ("Control channel not ready", "Канал управления не готов"),
        "控制通道尚未就绪，请先连接耳机": ("Control channel not ready; please connect earbuds first", "Канал управления не готов; сначала подключите наушники"),
        "上一项降噪操作尚未结束，请稍候": ("Previous noise control action is still in progress", "Предыдущее действие шумоподавления ещё выполняется"),
        "降噪切换未确认": ("Noise control change unconfirmed", "Переключение шумоподавления не подтверждено"),
        "此耳机型号尚未适配均衡器控制": ("Equalizer control is not yet supported for this model", "Эквалайзер для этой модели ещё не поддерживается"),
        "此耳机型号尚未适配游戏模式": ("Game mode is not yet supported for this model", "Игровой режим для этой модели ещё не поддерживается"),
        "控制会话不存在，请重新连接耳机": ("Control session unavailable; please reconnect earbuds", "Сессия управления недоступна; переподключите наушники"),
        "连接超时——耳机可能处于休眠、充电盒内或超出范围": (
            "Connection timed out — earbuds may be asleep, in the case, or out of range",
            "Время подключения истекло — возможно, наушники в кейсе, спят или вне зоны действия"
        ),
        "未找到设备": ("Device not found", "Устройство не найдено"),
        "设备忙": ("Device busy", "Устройство занято"),
        "设备已被其他应用占用": ("Device is in use by another app", "Устройство занято другим приложением"),
        "设备未打开": ("Device not open", "Устройство не открыто"),
        "未找到耳机控制服务": ("Earbuds control service not found", "Служба управления наушниками не найдена"),
        "耳机控制通道不可用": ("Earbuds control channel unavailable", "Канал управления наушниками недоступен"),
        "发送握手失败": ("Handshake send failed", "Ошибка отправки рукопожатия"),
        "暂不支持这份自定义曲线数据": ("This custom curve format is not supported yet", "Этот формат пользовательской кривой пока не поддерживается"),
        "读取自定义曲线失败": ("Failed to read custom curves", "Не удалось прочитать пользовательские кривые"),
        "控制连接未就绪，请等待连接完成": ("Control connection not ready; wait for connection", "Канал управления не готов; дождитесь подключения"),
        "当前型号不支持自定义 EQ 写入": ("This model does not support writing custom EQ", "Эта модель не поддерживает запись пользовательского EQ"),
        "上一项 EQ 操作尚未结束，请稍候": ("Previous EQ operation is still in progress", "Предыдущая операция EQ ещё выполняется"),
        "耳机曲线已变化或尚未读完，请重新读取并核对草稿": (
            "Earbud curves changed or incomplete; reload and check draft",
            "Кривые наушников изменились или не дочитаны; перечитайте и проверьте черновик"
        ),
        "需要 10 个频段，每段必须在 −6～+6 dB 内": (
            "Requires 10 bands, each within −6 to +6 dB",
            "Требуется 10 полос в диапазоне от −6 до +6 дБ"
        ),
        "电量响应格式异常": ("Unexpected battery response format", "Некорректный формат ответа заряда"),
        "读取电量失败": ("Failed to read battery", "Не удалось прочитать заряд"),
        "设备信息响应格式异常": ("Unexpected device info response format", "Некорректный формат данных устройства"),
        "读取设备信息失败": ("Failed to read device info", "Не удалось прочитать данные устройства"),
        "均衡器响应格式异常": ("Unexpected equalizer response format", "Некорректный формат ответа эквалайзера"),
        "读取均衡器失败": ("Failed to read equalizer", "Не удалось прочитать эквалайзер"),
        "游戏模式响应格式异常": ("Unexpected game mode response format", "Некорректный формат ответа игрового режима"),
        "读取游戏模式失败": ("Failed to read game mode", "Не удалось прочитать игровой режим"),
        "耳机返回的状态与请求不同，请重新读取后确认": (
            "Earbuds returned a different state than requested; please reload to verify",
            "Наушники вернули другое состояние; перечитайте для проверки"
        ),
        "未能确认设置结果，请重新读取或手动重试": (
            "Could not confirm the setting; please reload or retry manually",
            "Не удалось подтвердить настройку; перечитайте или повторите вручную"
        ),
        "设置未能发送": ("Failed to send setting", "Не удалось отправить настройку"),
        "连接已中断，设置结果未确认": (
            "Connection interrupted; setting result unconfirmed",
            "Соединение прервано; результат настройки не подтверждён"
        ),
    ]
}
