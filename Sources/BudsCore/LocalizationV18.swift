import Foundation

extension L10n {
    public static let v18Translations: [String: (en: String, ru: String)] = [
        // HUD & Styles
        "自动": ("Auto", "Авто"),
        "始终悬浮": ("Always Floating", "Всегда поверх"),
        "经典右上角": ("Classic Top-Right", "Классический (справа сверху)"),
        "按下以录制快捷键": ("Press to record shortcut", "Нажмите для записи сочетания"),
        "等": ("etc.", "и др."),
        "提示样式": ("HUD Style", "Стиль уведомлений"),
        "自动模式在刘海屏贴顶显示，在其他屏幕顶部悬浮。": (
            "Auto anchors to the notch on notched screens and floats at top on others.",
            "Авто прикрепляется к «чёлке» на экранах с вырезом и парит сверху на остальных."
        ),

        // Local Library & EQ Exchange
        "无场景引用。": ("Not used by any scenes.", "Не используется в сценах."),
        "本地库无法读取；原数据已保留，请导出恢复副本。": (
            "Local library unreadable; original data preserved — export a recovery copy.",
            "Локальная библиотека нечитаема; данные сохранены, экспортируйте резервную копию."
        ),
        "方案或场景已删除，请重新载入。": (
            "Preset or scene was deleted; please reload.",
            "Пресет или сцена удалены; обновите список."
        ),
        "本地库已变化，请重新载入或重新预览后保存。": (
            "Local library changed; reload or preview again before saving.",
            "Библиотека изменилась; обновите или повторите предпросмотр перед сохранением."
        ),
        "文件超过 256 KiB，未导入。": ("File exceeds 256 KiB; not imported.", "Файл превышает 256 КиБ; импорт отменён."),
        "文件必须使用 UTF-8 编码。": ("File must use UTF-8 encoding.", "Файл должен быть в кодировке UTF-8."),
        "JSON 无法读取，请修正文件后重试。": ("Invalid JSON; fix the file and retry.", "Некорректный JSON; исправьте файл и повторите."),
        "不支持此格式、版本或耳机 Profile。": ("Unsupported format, version, or earbud profile.", "Неподдерживаемый формат, версия или профиль наушников."),
        "schemes 必须是数组且最多 100 条，未导入。": ("schemes must be an array of up to 100 items.", "schemes должен быть массивом (до 100 записей)."),
        "存在无效方案，整批未导入。": ("Invalid preset found; batch not imported.", "Найден некорректный пресет; импорт отменён."),
        "所选方案无效或超过 100 条，未导出。": ("Selected presets invalid or exceed 100; not exported.", "Выбранные пресеты некорректны или их больше 100."),
        "导出内容超过 256 KiB，请减少所选方案。": ("Export exceeds 256 KiB; select fewer presets.", "Экспорт превышает 256 КиБ; выберите меньше пресетов."),
        "主库缺失；已保留恢复数据，未用旧版方案覆盖新版库。": (
            "Primary library missing; recovery data preserved without overwriting.",
            "Основная библиотека отсутствует; резервные данные сохранены."
        ),
        " 当前显示最后可读备份。": (" Showing last readable backup.", " Показана последняя читаемая копия."),
        " 当前显示保留的旧版方案。": (" Showing preserved legacy presets.", " Показаны сохранённые прежние пресеты."),
        "请选择本地库之外的导出位置。": ("Choose an export location outside the local library.", "Выберите папку для экспорта вне библиотеки."),

        // Command & Execution Status
        "正在设置": ("Applying", "Применение"),
        "正在等待耳机确认": ("Waiting for earbuds", "Ожидание ответа наушников"),
        "已确认": ("Confirmed", "Подтверждено"),
        "已是目标状态": ("Already set", "Уже установлено"),
        "未确认": ("Unconfirmed", "Не подтверждено"),
        "控制连接未就绪，请先连接耳机": ("Control channel not ready; connect earbuds first", "Канал управления не готов; подключите наушники"),
        "已断开连接，请重新连接后再试": ("Disconnected; reconnect and try again", "Соединение разорвано; переподключите и повторите"),
        "另一项设置正在执行，请稍候": ("Another setting is in progress; please wait", "Выполняется другая настройка; подождите"),
        "当前耳机不支持此操作": ("Not supported by current earbuds", "Не поддерживается этими наушниками"),
        "耳机曲线已变化，请重新读取并核对": ("Earbud curves changed; reload and verify", "Кривые наушников изменились; перечитайте и проверьте"),
        "已取消，未发送设置": ("Cancelled; no setting sent", "Отменено; настройка не отправлена"),
        "已停止后续设置，已发送项可能生效": ("Stopped remaining steps; sent items may still apply", "Остальные шаги остановлены; отправленные могут примениться"),
        "设置未能发送，请重试": ("Failed to send setting; please retry", "Не удалось отправить настройку; повторите"),

        // Audio Route (Mac Audio)
        "Mac 工作流": ("Mac Workflows", "Инструменты Mac"),
        "Mac 音频": ("Mac Audio", "Аудио Mac"),
        "连接诊断": ("Diagnostics", "Диагностика"),
        "语言": ("Language", "Язык"),
        "读取": ("Read", "Чтение"),
        "输入": ("Input", "Ввод (микрофон)"),
        "输出": ("Output", "Вывод (звук)"),
        "应用": ("Apply", "Применить"),
        "恢复": ("Restore", "Восстановить"),
        "监听": ("Observe", "Отслеживание"),
        "解析设备": ("Resolve Device", "Определение устройства"),
        "读取方向": ("Read Direction", "Чтение направления"),
        "读取通道": ("Read Channels", "Чтение каналов"),
        "枚举设备": ("List Devices", "Список устройств"),
        "读取名称或标识": ("Read Name/UID", "Чтение имени/UID"),
        "读取设备属性": ("Read Device Property", "Чтение свойств устройства"),
        "检查可设置状态": ("Check Writable", "Проверка доступности"),
        "Mac 音频功能已关闭，未继续设置。": ("Mac Audio routing is disabled.", "Маршрутизация аудио Mac отключена."),
        "正在处理另一个音频请求。": ("Another audio request is in progress.", "Выполняется другой аудиозапрос."),
        "请明确选择当前可用的输入和输出设备。": ("Select available input and output devices.", "Выберите доступные устройства ввода и вывода."),
        "请先确认所选输出对应你的耳机。": ("Confirm that the selected output is your earbuds.", "Подтвердите, что выбранный вывод — ваши наушники."),
        "音频请求已取消，已发送的设置可能生效。": ("Audio request cancelled; sent changes may apply.", "Запрос отменён; отправленные изменения могли примениться."),
        "音频协调器已释放，未继续设置。": ("Audio coordinator released.", "Координатор аудио освобождён."),
        "正在检查音频设备…": ("Checking audio devices…", "Проверка аудиоустройств…"),
        "请查看各项结果。": ("Check each item result.", "Проверьте результаты ниже."),
        "音频搭配未完成。": ("Audio route incomplete.", "Маршрутизация не завершена."),
        "音频请求已停止。": ("Audio request stopped.", "Аудиозапрос остановлен."),
        "功能已关闭；开启后只展示和监听设备。": (
            "Feature is off; enabling only lists and observes devices.",
            "Функция выключена; при включении только отслеживает устройства."
        ),
        "选择输入和输出，确认耳机对应项后应用。": (
            "Choose input and output, confirm your earbuds output, then apply.",
            "Выберите микрофон и вывод, подтвердите наушники и примените."
        ),
        "启用音频搭配": ("Enable Audio Routing", "Включить маршрутизацию аудио"),
        "系统默认设备（最近观测）": ("System Default Devices (Observed)", "Системные устройства по умолчанию"),
        "选择搭配": ("Select Route", "Выбор устройств"),
        "已确认此 UID 对应你的耳机": ("Confirmed this UID is your earbuds", "Подтверждено: этот UID — ваши наушники"),
        "确认此输出是我的耳机": ("Confirm this output is my earbuds", "Подтвердить, что этот вывод — мои наушники"),
        "请通过系统设备列表核对所选项；确认会保存这个 UID，不按名称猜测。": (
            "Verify against macOS Sound settings; saves exact UID rather than guessing by name.",
            "Проверьте в настройках звука macOS; сохраняется точный UID устройства."
        ),
        "应用结果": ("Apply Result", "Результат применения"),
        "恢复结果": ("Restore Result", "Результат восстановления"),
        "部分应用会固定自己的输入设备。应用搭配后，请在目标应用内核对音频设置。这里不改变系统提示音输出，也不停止会议或录音。": (
            "Some apps pin their own input device. Verify audio settings inside your app; system alerts and active calls are not interrupted.",
            "Некоторые программы фиксируют свой микрофон — проверьте настройки в самом приложении. Системные звуки и звонки не прерываются."
        ),
        "若结果未确认，请先核对系统音频设置，再决定是否重新应用。": (
            "If unconfirmed, check macOS Sound settings before reapplying.",
            "Если результат не подтверждён, проверьте «Звук» в настройках macOS."
        ),
        "停止后续设置": ("Stop Remaining", "Остановить"),
        "恢复上次搭配": ("Restore Previous Route", "Вернуть как было"),
        "只恢复本次实际改过、当前仍是本次结果且原设备可用的字段。": (
            "Restores only fields changed by this route whose original devices are still available.",
            "Восстанавливает только изменённые этим маршрутом устройства, если прежние доступны."
        ),
        "应用搭配": ("Apply Route", "Применить маршрут"),
        "未知或不可用": ("Unknown or unavailable", "Неизвестно или недоступно"),
        "未读取（功能关闭）": ("Not read (feature off)", "Не читается (отключено)"),
        "没有可用的系统观测": ("No system observation available", "Нет данных от системы"),
        "已保存的设备不可用，请重新选择": ("Saved device unavailable; select another", "Сохранённое устройство недоступно; выберите другое"),
        "，设备标识 ": (", UID ", ", UID "),
        "等待前一步": ("Waiting for previous step", "Ожидание предыдущего шага"),
        "正在发送设置": ("Sending setting", "Отправка настройки"),
        "已发送，等待监听与读回": ("Sent; waiting for confirmation", "Отправлено; ожидание подтверждения"),
        "已发送但未确认": ("Sent but unconfirmed", "Отправлено, не подтверждено"),
        "设置失败": ("Failed", "Ошибка"),
        "未修改": ("Unchanged", "Без изменений"),

        // Diagnostics
        "普通导出仅含脱敏诊断，不含原始追踪": ("Standard export contains redacted diagnostics only", "Экспорт содержит только обезличенную диагностику"),
        "正在生成诊断预览": ("Generating diagnostic preview", "Создание предпросмотра диагностики"),
        "请核对下方 JSON；保存将使用完全相同的内容": ("Review the JSON below; the saved file will match exactly", "Проверьте JSON ниже; сохранённый файл будет идентичным"),
        "请选择诊断文件去向": ("Choose where to save diagnostics", "Выберите место сохранения файла"),
        "正在保存本地诊断文件": ("Saving diagnostics file", "Сохранение файла диагностики"),
        "本地诊断文件已保存": ("Diagnostics file saved", "Файл диагностики сохранён"),
        "已取消保存，未写入诊断文件": ("Save cancelled; nothing written", "Сохранение отменено"),
        "诊断文件未保存，请重试或重新选择去向": ("Failed to save diagnostics; please retry", "Не удалось сохранить файл; попробуйте снова"),
        "未知": ("Unknown", "Неизвестно"),
        "面板": ("Panel", "Панель"),
        "快捷入口": ("Quick Action", "Быстрое действие"),
        "EQ 编辑器": ("EQ Editor", "Редактор EQ"),
        "场景管理": ("Scene Manager", "Менеджер сцен"),
        "场景预配置": ("Scene Preflight", "Подготовка сцены"),
        "快捷指令": ("Shortcuts", "Быстрые команды"),
        "耳机主动报告": ("Earbuds Push", "Событие наушников"),
        "耳机读回": ("Earbuds Readback", "Чтение с наушников"),
        "系统蓝牙": ("System Bluetooth", "Системный Bluetooth"),
        "系统电量": ("System Battery", "Системный заряд"),
        "协议型号资料": ("Profile Spec", "Профиль модели"),
        "耳机信息查询": ("Device Info Query", "Запрос данных"),
        "诊断": ("Diagnostics", "Диагностика"),
        "厂商控制通道": ("Control Channel", "Канал управления"),
        "均衡器": ("Equalizer", "Эквалайзер"),
        "耳机场景": ("Earbuds Scene", "Сцена наушников"),
        "电量": ("Battery", "Заряд"),
        "设备信息": ("Device Info", "Данные устройства"),
        "Mac 音频路由": ("Mac Audio Route", "Маршрут аудио Mac"),
        "已接受，尚未发送": ("Accepted, not yet sent", "Принято, не отправлено"),
        "预检中": ("Preflighting", "Проверка"),
        "排队中": ("Queued", "В очереди"),
        "已发送，等待确认": ("Sent, awaiting confirmation", "Отправлено, ожидание ответа"),
        "请求已结束": ("Finished", "Завершено"),
        "已观测": ("Observed", "Получено"),
        "等待真实结果": ("Awaiting result", "Ожидание результата"),
        "无需修改": ("No change needed", "Изменения не требуются"),
        "部分完成": ("Partially completed", "Выполнено частично"),
        "未确认，可手动重试": ("Unconfirmed; retry manually", "Не подтверждено; повторите вручную"),
        "已停止后续，已发送项可能生效": ("Stopped remaining; sent items may apply", "Остановлено; отправленное могло примениться"),
        "已取消": ("Cancelled", "Отменено"),
        "另一项请求正在执行": ("Another request is running", "Выполняется другой запрос"),
        "控制通道未就绪": ("Control channel not ready", "Канал управления не готов"),
        "用户已主动断开": ("Disconnected by user", "Отключено пользователем"),
        "不支持": ("Unsupported", "Не поддерживается"),
        "返回状态与请求不同": ("Returned state differs from request", "Ответ отличается от запроса"),
        "耳机曲线已变化": ("Earbud curves changed", "Кривые наушников изменились"),
        "场景已删除": ("Scene deleted", "Сцена удалена"),
        "本地数据无效": ("Local data invalid", "Некорректные локальные данные"),
        "发送失败": ("Send failed", "Ошибка отправки"),
        "已由外部修改": ("Changed externally", "Изменено извне"),
        "设备不可用": ("Device unavailable", "Устройство недоступно"),
        "模块已关闭": ("Module disabled", "Модуль отключён"),
        "失败": ("Failed", "Ошибка"),
        "已就绪": ("Ready", "Готово"),
        "连接失败": ("Connection failed", "Ошибка подключения"),
        "耳机（合计）": ("Earbuds (Combined)", "Наушники (общий)"),
        "未刷新": ("Not refreshed", "Не обновлялось"),
        "正在读取": ("Reading", "Чтение"),
        "读取成功": ("Read succeeded", "Прочитано"),
        "读取失败；保留已有信息": ("Read failed; keeping existing info", "Ошибка чтения; сохранены прежние данные"),
        "读取已取消；保留已有信息": ("Read cancelled; keeping existing info", "Чтение отменено; сохранены прежние данные"),
        "不支持读取": ("Read not supported", "Чтение не поддерживается"),
        "蓝牙播放、耳机控制和有效数据分别显示；Mac 音频路由有独立结果。": (
            "Bluetooth audio, control channel, and latest readings are shown separately; Mac Audio has its own results.",
            "Аудио Bluetooth, канал управления и последние данные показаны отдельно; у аудио Mac — свои результаты."
        ),
        "连接与数据": ("Connection & Data", "Подключение и данные"),
        "最近有效数据": ("Latest Observed Data", "Последние данные"),
        "能播放声音不代表控制通道可用。历史观测不代表此刻实时状态。": (
            "Playing audio does not guarantee the control channel is open; cached readings may be older.",
            "Воспроизведение звука не означает готовность канала управления; прошлые данные могут устареть."
        ),
        "重试控制连接": ("Retry Control Channel", "Переподключить канал"),
        "仅重试厂商控制通道，不默认断开蓝牙音频": (
            "Retries only the vendor control channel without dropping Bluetooth audio",
            "Переподключает только канал управления без разрыва аудио Bluetooth"
        ),
        "最后观测到的电量": ("Last Observed Battery", "Последний заряд"),
        " · 充电中": (" · Charging", " · Заряжается"),
        " · 未充电": (" · Not charging", " · Не заряжается"),
        " · 充电状态未知": (" · Charging unknown", " · Статус зарядки неизвестен"),
        "已知设备信息": ("Known Device Info", "Информация об устройстве"),
        "实际固件": ("Firmware", "Прошивка"),
        "刷新结果": ("Refresh Status", "Статус обновления"),
        "最近请求（耳机与音频结果分开）": ("Recent Requests (Earbuds & Audio Separate)", "Последние запросы"),
        "尚无请求记录": ("No requests yet", "Запросов пока нет"),
        "明确重新提交一次；不会自动再发送设置": ("Explicitly retry once; never resends automatically", "Повторить один раз вручную"),
        "将保存的完整 JSON": ("Full JSON to Save", "Полный JSON для сохранения"),
        "此预览已冻结。导出只保存下方内容；不含地址、路径、曲线名、原始追踪，也不会上传。": (
            "Preview is frozen. Export saves only the redacted content below locally; nothing is uploaded.",
            "Предпросмотр зафиксирован. Экспорт сохраняет только обезличенные данные ниже локально."
        ),
        "将保存的脱敏诊断 JSON": ("Redacted Diagnostics JSON", "Обезличенный JSON диагностики"),
        "返回诊断": ("Back", "Назад"),
        "保存 JSON…": ("Save JSON…", "Сохранить JSON…"),
        "导出诊断…": ("Export Diagnostics…", "Экспорт диагностики…"),
        "诊断开始前 %.1f 秒": ("%.1fs before diagnostics", "за %.1f с до диагностики"),
        "诊断开始后 %.1f 秒": ("%.1fs after diagnostics", "через %.1f с после диагностики"),

        // Custom EQ v1.7/v1.8 additions
        "耳机会话已变化或控制通道未就绪；草稿已保留。": ("Session changed or control channel not ready; draft kept.", "Сессия изменилась или канал не готов; черновик сохранён."),
        "最新曲线读取失败；未发送设置，草稿已保留。": ("Failed to read latest curves; nothing sent, draft kept.", "Не удалось прочитать кривые; черновик сохранён."),
        "最新曲线读取超时；未发送设置，草稿已保留。": ("Timed out reading latest curves; nothing sent, draft kept.", "Таймаут чтения кривых; черновик сохранён."),
        "盒 —": ("Case —", "Кейс —"),
        "充电盒电量未知": ("Case battery unknown", "Заряд кейса неизвестен"),
        "，正在充电": (", charging", ", заряжается"),
        "，位于充电盒内": (", in case", ", в кейсе"),
        "（充电中）": (" (Charging)", " (заряжается)"),
        "正在同步，当前": ("Syncing, currently ", "Синхронизация, сейчас "),
        "已开启": ("On", "Вкл."),
        "已关闭": ("Off", "Выкл."),
        "保存草稿后离开？": ("Save draft before leaving?", "Сохранить черновик перед выходом?"),
        "放弃草稿": ("Discard Draft", "Отменить черновик"),
        "继续编辑": ("Keep Editing", "Продолжить"),
        "保存只写入 Mac；已开始的耳机请求会继续等待真实结果。": (
            "Saves to Mac only; any in-flight earbud request will still finish.",
            "Сохраняет только на Mac; текущий запрос к наушникам завершится как обычно."
        ),
        "放弃草稿并载入耳机版本？": ("Discard draft and load earbud version?", "Отменить черновик и загрузить с наушников?"),
        "放弃并载入": ("Discard & Load", "Отменить и загрузить"),
        "本地未保存的修改将被放弃。": ("Unsaved local changes will be discarded.", "Несохранённые локальные изменения будут потеряны."),
        "已核对最新耳机版本？": ("Reviewed latest earbud version?", "Проверили последнюю версию с наушников?"),
        "保留草稿，准备覆盖": ("Keep Draft to Overwrite", "Оставить черновик для перезаписи"),
        "已按最新版本准备草稿；请再次点击保存并启用，提交前仍会重读。": (
            "Draft rebased on latest version; click Save & Apply again to submit.",
            "Черновик обновлён; нажмите «Сохранить и применить» ещё раз."
        ),
        "继续核对": ("Keep Reviewing", "Проверить ещё"),
        "重命名本地方案": ("Rename Local Preset", "Переименовать локальный пресет"),
        "方案名称": ("Preset Name", "Название пресета"),
        "保存": ("Save", "Сохранить"),
        "只修改 Mac 本地方案；场景保留原快照并显示可更新。": (
            "Modifies local Mac preset only; scenes keep their snapshot and offer an update.",
            "Меняет только локальный пресет на Mac; сцены сохраняют свой снимок."
        ),
        "耳机曲线": ("Earbud Curves", "Кривые наушников"),
        "导入": ("Import", "Импорт"),
        "导出所选方案…": ("Export Selected…", "Экспорт выбранных…"),
        "选择并导出本地方案": ("Select and export local presets", "Выбрать и экспортировать локальные пресеты"),
        "回退到 v1.6 前，请先导出 EQ 备份。旧版只读取保留的旧方案，不读取新场景；新旧方案不会双向同步。": (
            "Export an EQ backup before rolling back to v1.6.",
            "Сделайте экспорт резервной копии EQ перед откатом на v1.6."
        ),
        "另存副本": ("Save Copy", "Сохранить копию"),
        "重命名": ("Rename", "Переименовать"),
        "导出…": ("Export…", "Экспорт…"),
        "导出恢复数据": ("Export Recovery Data", "Экспорт восстановления"),
        "原库文件": ("Original Library", "Исходная библиотека"),
        "最后可读备份": ("Last Readable Backup", "Последняя копия"),
        "保留的旧版数据": ("Preserved Legacy Data", "Прежние данные"),
        "切换或关闭前可保存、放弃或继续编辑；本地保存不会应用到耳机。": (
            "Save, discard, or keep editing before switching; local saves do not write to earbuds.",
            "Сохраните или отмените черновик перед переключением; локальное сохранение не пишется в наушники."
        ),
        "正在保存或读取 Mac 本地库…": ("Reading or saving local Mac library…", "Чтение или сохранение локальной библиотеки…"),
        "耳机曲线已变化；草稿已保留，请选择冲突处理方式。": (
            "Earbud curve changed; draft preserved — choose how to resolve.",
            "Кривая наушников изменилась; черновик сохранён — выберите действие."
        ),
        "草稿尚未应用；关闭或切换时请选择保存、放弃或继续编辑。": (
            "Draft not applied; choose to save, discard, or keep editing.",
            "Черновик не применён; сохраните, отмените или продолжите редактирование."
        ),
        "更新此方案": ("Update Preset", "Обновить пресет"),
        "控制通道未就绪或有其他写入，请稍后重试；草稿已保留。": (
            "Control channel busy or not ready; try again later — draft kept.",
            "Канал управления занят или не готов; повторите позже — черновик сохранён."
        ),
        "正在重新读取最新耳机版本，尚未发送设置…": ("Re-reading latest earbud version before sending…", "Повторное чтение кривой с наушников…"),
        "耳机中的曲线已变化或删除；未发送设置，草稿已保留。": (
            "Curve on earbuds changed or deleted; nothing sent, draft kept.",
            "Кривая в наушниках изменена или удалена; черновик сохранён."
        ),
        "已从耳机删除，完整读回已确认": ("Deleted from earbuds (confirmed)", "Удалено из наушников (подтверждено)"),
        "耳机完整读回已确认": ("Confirmed by earbuds", "Подтверждено наушниками"),
        "写后读回未确认；手机可能在预检后再次修改，请核对最新版本。": (
            "Readback unconfirmed; phone may have modified it — check latest version.",
            "Чтение после записи не подтверждено; проверьте актуальную версию."
        ),
        "已保存到 Mac；尚未应用到耳机。": ("Saved to Mac; not yet applied to earbuds.", "Сохранено на Mac; ещё не применено к наушникам."),
        "本地库已变化，请重新选择。": ("Local library changed; select again.", "Библиотека изменилась; выберите заново."),
        "本地库已变化，未删除。请重新选择。": ("Local library changed; not deleted. Select again.", "Библиотека изменилась; не удалено."),
        "已保存副本到 Mac；尚未应用到耳机。": ("Copy saved to Mac; not yet applied to earbuds.", "Копия сохранена на Mac; ещё не применена к наушникам."),
        "已重命名本地方案；场景仍使用保存时快照。": ("Local preset renamed; scenes keep their saved snapshot.", "Пресет переименован; сцены используют прежний снимок."),
        "仅删除 Mac 本地方案，保留当前草稿。": ("Deletes local Mac preset only; keeps current draft.", "Удаляет только локальный пресет на Mac."),
        "本地文件操作尚未结束，请稍后关闭或切换。": ("Local file operation in progress; wait a moment.", "Идёт сохранение файла; подождите."),
        "耳机曲线已删除；请保存本地副本，再显式新增到耳机。": (
            "Earbud curve deleted; save a local copy and create it again on earbuds.",
            "Кривая удалена с наушников; сохраните копию и создайте заново."
        ),
        "核对后仍需再次提交。手机在预检后还可能更改，最终以写后完整读回为准。": (
            "Submit again after reviewing; final state is confirmed by readback.",
            "Отправьте ещё раз после проверки; итог подтверждается чтением."
        ),
        "耳机曲线已删除，草稿已保留": ("Earbud curve deleted; draft kept", "Кривая удалена; черновик сохранён"),
        "耳机中的曲线已变化，草稿已保留": ("Earbud curve changed; draft kept", "Кривая изменилась; черновик сохранён"),
        "载入耳机版本": ("Load Earbud Version", "Загрузить с наушников"),
        "保留草稿为本地副本": ("Save Draft as Local Copy", "Сохранить как копию на Mac"),
        "核对后按最新版本覆盖": ("Review & Overwrite Latest", "Проверить и перезаписать"),
        "导入预览": ("Import Preview", "Предпросмотр импорта"),
        "确认后只保存到 Mac，尚未应用到耳机。": ("Saves to Mac only; does not write to earbuds.", "Сохраняет только на Mac, без записи в наушники."),
        "任一条无效，整批均不写入；请修正文件后重试。": ("Any invalid entry cancels the batch; fix the file and retry.", "Ошибка в любой записи отменяет импорт."),
        "确认导入": ("Confirm Import", "Импортировать"),
        "取消预览": ("Cancel Preview", "Отмена"),
        "选择 UTF-8 .air5eq.json 文件；先预览，确认后只保存到 Mac。": (
            "Choose a UTF-8 .air5eq.json file to preview and save to Mac.",
            "Выберите файл .air5eq.json (UTF-8) для предпросмотра и импорта."
        ),
        "本地库已变化，已重新计算预览，请核对后再次确认。": (
            "Library changed; preview refreshed — review and confirm again.",
            "Библиотека изменилась; предпросмотр обновлён — подтвердите снова."
        ),
        "仅导出所选方案的名称、UUID、频点和增益。": ("Exports only name, UUID, frequencies, and gains.", "Экспортирует только имя, UUID, частоты и усиление."),
        "恢复副本已导出；本地库仍为只读。": ("Recovery copy exported; library remains read-only.", "Резервная копия экспортирована; библиотека только для чтения."),
        "已新增并启用，耳机读回已确认": ("Created and applied (confirmed)", "Создано и применено (подтверждено)"),
        "未能确认启用，请重新读取后核对。": ("Could not confirm activation; reload to verify.", "Не удалось подтвердить; перечитайте для проверки."),
        "选择": ("Select", "Выбрать"),
        "取消全选": ("Deselect All", "Снять всё"),
        "全选": ("Select All", "Выбрать все"),
        "通勤": ("Commute", "Дорога"),
        "夜间低音": ("Late-Night Bass", "Ночной бас"),
        "人声增强与长名称截断预览": ("Vocal Boost Preview", "Усиление вокала"),

        // What's New v1.8.0
        "声音有回应": ("Sound That Responds", "Отзывчивый звук"),
        "降噪与通透": ("ANC & Transparency", "ANC и Прозрачность"),
        "耳机确认切换后，降噪波纹向内收，通透波纹向外展开。": (
            "Inward ripples for ANC and outward ripples for Transparency once earbuds confirm.",
            "Волны внутрь для шумоподавления и наружу для прозрачности после подтверждения."
        ),
        "重连与电量": ("Reconnect & Battery", "Переподключение и заряд"),
        "重新连上时，双耳图标轻轻靠拢。电量条随读数填充，充电时闪过一道亮光。": (
            "Earbuds gently converge on reconnect; battery bars fill smoothly with a charging shimmer.",
            "Иконки наушников плавно сходятся при переподключении, полосы заряда подсвечиваются при зарядке."
        ),
        "调整 EQ": ("EQ Curve Motion", "Анимация кривой EQ"),
        "拖动滑块，曲线跟着变化。松手时，曲线像琴弦一样轻颤。": (
            "The EQ curve follows sliders in real time and settles with a subtle spring on release.",
            "Кривая EQ плавно следует за ползунками и мягко пружинит при отпускании."
        ),
        "场景进度": ("Scene Progress", "Прогресс сцен"),
        "逐项查看执行结果。全部满足后才显示勾号。选择床形图标可指定睡眠动效。": (
            "Tracks each step until confirmed; choose the bed icon for Sleep motion.",
            "Пошаговое отображение выполнения сцены; иконка кровати включает анимацию «Сон»."
        ),

        // Scenes
        "场景": ("Scenes", "Сцены"),
        "创建场景…": ("Create Scene…", "Создать сцену…"),
        "管理场景…": ("Manage Scenes…", "Управление сценами…"),
        "创建场景": ("Create Scene", "Создать сцену"),
        "选择场景": ("Select Scene", "Выбрать сцену"),
        "管理": ("Manage", "Управлять"),
        "管理场景": ("Manage Scenes", "Управление сценами"),
        "管理 Mac 场景": ("Manage Mac Scenes", "Управление сценами Mac"),
        "新建场景": ("New Scene", "Новая сцена"),
        "编辑场景": ("Edit Scene", "Редактировать сцену"),
        "空白场景": ("Blank Scene", "Пустая сцена"),
        "新建场景或选择模板": ("Create a scene or pick a template", "Создайте сцену или выберите шаблон"),
        "创建你的场景": ("Create Your Scenes", "Создайте свои сцены"),
        "从空白或模板开始；模板不会自动应用到耳机。": (
            "Start blank or from a template; templates never auto-apply to earbuds.",
            "Начните с пустой сцены или шаблона; шаблоны не применяются автоматически."
        ),
        "专注": ("Focus", "Фокус"),
        "听歌（先选择 EQ）": ("Music (Pick EQ First)", "Музыка (выберите EQ)"),
        "游戏": ("Gaming", "Игры"),
        "交流": ("Chat", "Общение"),
        "听歌": ("Music", "Музыка"),
        "音乐": ("Music", "Музыка"),
        "睡眠（使用睡眠动效）": ("Sleep (Sleep Motion)", "Сон (анимация сна)"),
        "设置": ("Settings", "Настройки"),
        "保持不变": ("Keep Current", "Не менять"),
        "仅进入降噪（不指定强度）": ("ANC (Keep Current Depth)", "ANC (текущий уровень)"),
        "开启": ("On", "Вкл"),
        "草稿有未保存的更改；保存只写入 Mac，不应用耳机。": (
            "Unsaved changes; saving writes to Mac only without applying to earbuds.",
            "Есть несохранённые изменения; сохранение записывает только на Mac."
        ),
        "听歌模板请先选择预设或本地 EQ 方案。": ("Select a preset or local EQ for the Music template.", "Выберите пресет или локальный EQ для шаблона «Музыка»."),
        "名称去除首尾空白后须为 1–24 个字符。": ("Name must be 1–24 characters after trimming.", "Название должно быть от 1 до 24 символов."),
        "至少选择一项设置，不能全部保持不变。": ("Choose at least one setting to change.", "Выберите хотя бы один параметр для изменения."),
        "EQ 快照无效，请重新选择本地方案。": ("Invalid EQ snapshot; select a local preset again.", "Некорректный снимок EQ; выберите локальный пресет заново."),
        "请选择图标，并重新载入场景版本。": ("Choose an icon and reload the scene.", "Выберите иконку и обновите сцену."),
        "场景仅支持 Air5 Pro。": ("Scenes are supported on Air5 Pro & Enco X4.", "Сцены поддерживаются на Air5 Pro и Enco X4."),
        "正在保存本地更改，请稍候。": ("Saving local changes…", "Сохранение локальных изменений…"),
        " 副本": (" Copy", " (копия)"),
        "副本尚未保存；保存只写入 Mac。": ("Copy not saved yet; saves to Mac only.", "Копия ещё не сохранена; сохранение только на Mac."),
        "请先连接 Air5 Pro，并完成自定义 EQ 预配置。": (
            "Connect supported earbuds and configure Custom EQ first.",
            "Сначала подключите наушники и настройте пользовательский EQ."
        ),
        "已保存到 Mac。": ("Saved to Mac.", "Сохранено на Mac."),
        "已保存到 Mac；连接或 EQ 绑定已变化，未应用到耳机。": (
            "Saved to Mac; connection or EQ binding changed, not applied.",
            "Сохранено на Mac; подключение или EQ изменились, не применено."
        ),
        "场景已从 Mac 删除，耳机曲线保留。": ("Scene deleted from Mac; earbud curves kept.", "Сцена удалена с Mac; кривые наушников сохранены."),
        "列表已保存到 Mac。": ("List saved to Mac.", "Список сохранён на Mac."),
        "草稿已载入来源方案的新内容；保存后才更新场景。": (
            "Draft updated from source preset; save to update the scene.",
            "Черновик обновлён из исходного пресета; сохраните сцену."
        ),
        "预配置已变化，请重新读取候选曲线。": ("Preflight changed; reload candidate curves.", "Состояние изменилось; перечитайте кривые."),
        "请重新读取后再新增并启用。": ("Reload before creating and activating.", "Перечитайте список перед созданием."),
        "已创建的曲线 ID 不在当前列表中；请核对耳机曲线，不会再次创建。": (
            "Created curve ID not found in list; verify curves without creating a duplicate.",
            "ID созданной кривой не найден; проверьте список без дублирования."
        ),
        "已选择": ("Selected", "Выбрано"),
        "未选择": ("Not selected", "Не выбрано"),
        "取消收藏": ("Unfavorite", "Убрать из избранного"),
        "收藏场景": ("Favorite Scene", "В избранное"),
        "上移": ("Move Up", "Выше"),
        "下移": ("Move Down", "Ниже"),
        "刷新本地库": ("Refresh Library", "Обновить библиотеку"),
        "离线管理可用；应用场景请先连接 Air5 Pro。": (
            "Offline editing available; connect earbuds to apply scenes.",
            "Редактирование доступно офлайн; для применения подключите наушники."
        ),
        "场景名称（1–24 个字符）": ("Scene Name (1–24 chars)", "Название сцены (1–24 симв.)"),
        "图标": ("Icon", "Иконка"),
        "睡眠图标优先使用睡眠动效。换回其他图标后，依次按游戏、EQ、通勤、专注和听歌模板选择动效。": (
            "The bed icon uses Sleep motion; other icons infer motion from scene settings.",
            "Иконка кровати включает анимацию «Сон»; остальные подбирают анимацию автоматически."
        ),
        "复制为新场景": ("Duplicate Scene", "Дублировать сцену"),
        "删除场景": ("Delete Scene", "Удалить сцену"),
        "本地：": ("Local: ", "Локальный: "),
        "选择 EQ 目标，当前": ("Select EQ target, current ", "Выбор цели EQ, сейчас "),
        "使用保存时快照：": ("Saved snapshot: ", "Сохранённый снимок: "),
        "来源方案已更新。": ("Source preset was updated.", "Исходный пресет обновился."),
        "更新草稿快照": ("Update Snapshot", "Обновить снимок"),
        "来源方案已删除；本场景的快照仍保留。": ("Source preset deleted; scene snapshot preserved.", "Исходный пресет удалён; снимок сцены сохранён."),
        "当前会话的 EQ 已就绪": ("EQ ready for this session", "EQ готов для этой сессии"),
        "需先配置到耳机；本地保存不会自动新增曲线。": (
            "Configure on earbuds first; local saves do not auto-create curves.",
            "Сначала настройте на наушниках; локальное сохранение не создаёт кривую."
        ),
        "读取耳机曲线并配置": ("Read & Configure Earbud Curves", "Прочитать и настроить кривые"),
        "正在读取完整曲线列表…": ("Reading curve list…", "Чтение списка кривых…"),
        "正在启用所选曲线，等待读回确认…": ("Activating selected curve…", "Включение выбранной кривой…"),
        "正在新增并确认启用…": ("Creating and activating curve…", "Создание и включение кривой…"),
        "选择要使用的耳机曲线 ID；相同内容也需明确选择。": (
            "Pick which earbud curve ID to bind.",
            "Выберите ID кривой на наушниках."
        ),
        "已选中，确认使用": ("Selected — Confirm", "Выбрано — подтвердить"),
        "选择并启用": ("Select & Apply", "Выбрать и включить"),
        "新增并启用到耳机": ("Create & Apply to Earbuds", "Создать и включить на наушниках"),
        "已创建曲线未在当前列表中，先核对曲线；不会重复新增。": (
            "Created curve not in list; review without duplicating.",
            "Созданной кривой нет в списке; проверьте без повтора."
        ),
        "绑定或当前会话已变化，请重新配置。": ("Binding or session changed; configure again.", "Привязка или сессия изменилась; настройте заново."),
        "重新读取并启用已创建曲线": ("Reload & Activate Created Curve", "Перечитать и включить"),
        "停止后续配置": ("Stop Configuration", "Остановить настройку"),
        "取消后续设置": ("Cancel Remaining", "Отменить остальные"),
        "重新应用": ("Reapply", "Повторить"),
        "收起执行详情": ("Hide Details", "Скрыть детали"),
        "查看执行详情": ("Show Details", "Показать детали"),
        "草稿有未保存的更改。保存只写入 Mac，不应用耳机。": (
            "Draft has unsaved changes. Saving writes to Mac only.",
            "Есть несохранённые изменения. Сохранение записывает только на Mac."
        ),
        "保存更改": ("Save Changes", "Сохранить"),
        "放弃更改": ("Discard Changes", "Отменить"),
        "保留场景": ("Keep Scene", "Оставить сцену"),
        "正在处理本地库…": ("Updating local library…", "Обновление библиотеки…"),
        "保存并应用": ("Save & Apply", "Сохранить и применить"),
        "EQ：本地快照 ": ("EQ: Local Snapshot ", "EQ: локальный снимок "),
        "EQ：保持不变": ("EQ: Keep Current", "EQ: не менять"),
        "待执行": ("Pending", "Ожидает"),
        "新鲜观测已满足，无需修改": ("Already matches current state", "Уже соответствует текущему состоянию"),
        "等待发送": ("Waiting to send", "Ожидание отправки"),
        "未执行": ("Skipped", "Пропущено"),
        "正在读取当前场景的耳机 EQ 曲线。": ("Reading earbud EQ curves for scene.", "Чтение кривых EQ для сцены."),
        "正在提交所选 EQ 的启用，等待耳机确认。": ("Activating selected EQ, waiting for earbuds.", "Включение выбранного EQ…"),
        "正在提交 EQ 新增并启用，等待耳机确认。": ("Creating and activating EQ, waiting for earbuds.", "Создание и включение EQ…"),
        "未找到可用曲线，请明确选择新增并启用。": ("No matching curve found; create and activate one.", "Подходящая кривая не найдена; создайте новую."),
        "已创建的曲线不在当前列表中，请核对；不会重复新增。": (
            "Created curve missing from list; verify without duplicating.",
            "Созданная кривая не найдена; проверьте список."
        ),
        "当前场景的 EQ 绑定已确认。": ("Scene EQ binding confirmed.", "Привязка EQ для сцены подтверждена."),
        "当前场景 EQ 预配置失败。": ("Scene EQ configuration failed.", "Ошибка настройки EQ для сцены."),
        "降噪保持": ("Keep ANC", "ANC без изменений"),
        "EQ 保持": ("Keep EQ", "EQ без изменений"),
        "游戏保持": ("Keep Game", "Игры без изменений"),
        "游戏开启": ("Game On", "Игры вкл."),
        "游戏关闭": ("Game Off", "Игры выкл."),
        "请检查场景目标": ("Check scene targets", "Проверьте параметры сцены"),
        "请先连接 Air5 Pro": ("Connect earbuds first", "Сначала подключите наушники"),
        "当前型号不支持场景": ("Scenes not supported on this model", "Сцены не поддерживаются на этой модели"),
        "其他设置正在处理，请稍后重试": ("Another setting is busy; retry shortly", "Выполняется другая настройка; повторите позже"),
        "EQ 绑定已失效，请重新配置": ("EQ binding expired; reconfigure", "Привязка EQ устарела; настройте заново"),
        "等待确认超时": ("Confirmation timed out", "Таймаут подтверждения"),
        "耳机回报与目标不同": ("Earbuds reported a different state", "Наушники вернули другое состояние"),
        "已取消未发送的设置": ("Cancelled unsent steps", "Неотправленные шаги отменены"),
        "已停止后续步骤，当前设置可能已生效": ("Stopped remaining steps; current step may apply", "Остальные шаги остановлены"),
        "尚未应用": ("Not applied", "Не применено"),
        "正在检查场景…": ("Checking scene…", "Проверка сцены…"),
        "正在应用场景…": ("Applying scene…", "Применение сцены…"),
        "请查看详情": ("See details", "См. подробности"),
        "场景未完成": ("Scene incomplete", "Сцена не завершена"),
        "尚未发送": ("Not sent", "Не отправлено"),
        "新鲜观测已符合，无需设置": ("Already matches; no change sent", "Уже соответствует; не отправлялось"),
        "未确认，设置可能已生效": ("Unconfirmed; setting may have applied", "Не подтверждено; настройка могла примениться"),
        "场景执行详情": ("Scene Execution Details", "Подробности выполнения сцены"),
        "连接 Air5 Pro 后可应用；其他型号保留原有控制": (
            "Connect supported earbuds to apply scenes.",
            "Подключите наушники для применения сцен."
        ),
        "请先连接 Air5 Pro；场景不会排队到重连后执行": (
            "Connect earbuds first; scenes do not queue across reconnects.",
            "Сначала подключите наушники; сцены не откладываются до переподключения."
        ),
        "需要在管理窗口配置 EQ": ("Configure EQ in Scene Manager", "Настройте EQ в менеджере сцен"),
    ]
}
