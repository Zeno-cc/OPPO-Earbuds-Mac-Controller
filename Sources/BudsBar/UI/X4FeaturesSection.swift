import BudsCore
import SwiftUI

struct X4FeaturesSection: View {
    @Bindable var buds: Buds
    @State private var showAdvanced = false
    @State private var showSpineHealth = false
    @State private var showGestures = false
    @State private var showDevices = false
    @State private var confirmFindEarbuds = false

    private var x4: X4FeatureState { buds.x4Features }
    private var canControl: Bool { buds.isControlChannelOpen && buds.supportsX4Features }

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesignTokens.spacing12) {
            // Adaptive ANC
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(L10n.pick(zh: "自适应降噪", en: "Adaptive ANC", ru: "Адаптивный ANC"))
                CompactSegmentedControl(
                    values: AdaptiveANCLevel.allCases,
                    selection: x4.adaptiveLevel,
                    size: .secondary,
                    isEnabled: canControl,
                    accessibilityLabel: L10n.pick(zh: "自适应降噪", en: "Adaptive ANC", ru: "Адаптивный ANC"),
                    label: { $0.label },
                    action: { buds.set(adaptiveLevel: $0) })
            }

            // Dynaudio EQ Presets (Enco X4)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.pick(zh: "丹拿调音预设", en: "Dynaudio EQ Presets", ru: "Пресеты Dynaudio"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let codec = x4.codec {
                        Text(codec.label)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Picker("", selection: Binding(
                    get: { x4.x4EqualizerPreset ?? .dynaudioOriginal },
                    set: { buds.set(x4Equalizer: $0) }))
                {
                    ForEach(X4EQPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .disabled(!canControl)
            }

            // Spatial Audio
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(L10n.pick(zh: "空间音频", en: "Spatial Audio", ru: "Пространственное аудио"))
                CompactSegmentedControl(
                    values: SpatialAudioMode.allCases,
                    selection: x4.spatialAudio,
                    size: .secondary,
                    isEnabled: canControl,
                    accessibilityLabel: L10n.pick(zh: "空间音频", en: "Spatial Audio", ru: "Пространственное аудио"),
                    label: { $0.label },
                    action: { buds.set(spatialAudio: $0) })
            }

            // Dynamic Bass (BassWave)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.pick(zh: "动态低音 (BassWave)", en: "Dynamic Bass (BassWave)", ru: "Динамический бас (BassWave)"))
                        .font(.callout.weight(.medium))
                    Spacer()
                    if let bass = x4.bassWave {
                        Text("\(bass.current > 0 ? "+" : "")\(bass.current)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Toggle("", isOn: Binding(
                        get: { x4.bassWaveEnabled ?? false },
                        set: { buds.set(featureFlag: .bassWave, enabled: $0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(!canControl)
                }
                if x4.bassWaveEnabled == true, let bass = x4.bassWave {
                    Slider(
                        value: Binding(
                            get: { Double(bass.current) },
                            set: { buds.set(bassWaveCurrent: Int8($0.rounded())) }),
                        in: Double(bass.min)...Double(bass.max),
                        step: 1)
                    .controlSize(.small)
                    .disabled(!canControl)
                }
            }

            // Golden Sound (saved profile toggle)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.pick(zh: "黄金听感", en: "Golden Sound", ru: "Golden Sound"))
                        .font(.callout.weight(.medium))
                    Text(x4.goldenSoundProfileName.map {
                        L10n.pick(zh: "当前方案：\($0)", en: "Profile: \($0)", ru: "Профиль: \($0)")
                    } ?? L10n.pick(
                        zh: "个性化听感补偿",
                        en: "Personalized audio profile",
                        ru: "Персональный профиль слуха"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { x4.goldenSoundEnabled ?? false },
                    set: { buds.set(featureFlag: .goldenSound, enabled: $0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(!canControl)
            }

            // Game Sound Enhancement
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.pick(zh: "游戏音效强化", en: "Game Sound Enhancement", ru: "Усиление игрового звука"))
                        .font(.callout.weight(.medium))
                    Text(L10n.pick(zh: "增强脚步声与枪声细节", en: "Boosts footsteps and game audio cues", ru: "Усиливает шаги и звуковые эффекты в играх"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { x4.gameSoundEnabled ?? false },
                    set: { buds.set(gameSoundEnabled: $0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(!canControl)
            }

            Divider().opacity(PanelDesignTokens.dividerOpacity)

            // Expandable Device Settings & Tools
            DisclosureGroup(
                isExpanded: $showAdvanced,
                content: {
                    VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
                        featureToggle(
                            title: L10n.pick(zh: "独立防风噪", en: "Wind Noise Reduction", ru: "Подавление шума ветра"),
                            isOn: x4.windNoiseReduction ?? false,
                            flag: .windNoiseReduction)

                        featureToggle(
                            title: L10n.pick(zh: "佩戴检测 / 自动暂停", en: "In-Ear Detection / Auto-Pause", ru: "Автопауза (датчик ношения)"),
                            isOn: x4.wearDetection ?? false,
                            flag: .wearDetection)

                        featureToggle(
                            title: L10n.pick(zh: "双设备连接 (Multipoint)", en: "Dual Connection (Multipoint)", ru: "Двойное подключение (Multipoint)"),
                            isOn: x4.dualConnection ?? false,
                            flag: .dualConnection)

                        featureToggle(
                            title: L10n.pick(zh: "入睡自动暂停", en: "Sleep Auto-Pause", ru: "Автопауза при засыпании"),
                            isOn: x4.sleepDetection ?? false,
                            flag: .sleepDetection)

                        featureToggle(
                            title: L10n.pick(zh: "头部动作接听/拒接", en: "Head Motion Call Gestures", ru: "Жесты головой (звонки)"),
                            isOn: x4.headMotion ?? false,
                            flag: .headMotion)

                        // Prompt Volume (1..10)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(L10n.pick(zh: "提示音音量", en: "Prompt Tone Volume", ru: "Громкость сигналов"))
                                    .font(.callout)
                                Spacer()
                                Text("\(x4.promptVolume ?? 5)/10")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(
                                value: Binding(
                                    get: { Double(x4.promptVolume ?? 5) },
                                    set: { buds.set(promptVolume: Int($0.rounded())) }),
                                in: 1...10,
                                step: 1)
                            .controlSize(.small)
                            .disabled(!canControl)
                        }

                        // Long-press noise cycle
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.pick(zh: "长按切换循环", en: "Long-Press Noise Cycle", ru: "Цикл долгого нажатия"))
                                .font(.callout)
                            HStack(spacing: 8) {
                                cycleChip(.anc, title: L10n.t("降噪"))
                                cycleChip(.transparency, title: L10n.t("通透"))
                                cycleChip(.off, title: L10n.t("关闭"))
                                cycleChip(.adaptive, title: L10n.pick(zh: "自适应", en: "Adaptive", ru: "Адапт."))
                            }
                        }

                        // Find My Earbuds + Fit Test
                        HStack(spacing: 8) {
                            Button {
                                if x4.isFindingEarbuds {
                                    confirmFindEarbuds = false
                                    buds.set(findEarbuds: false)
                                } else {
                                    confirmFindEarbuds = true
                                }
                            } label: {
                                Label(
                                    x4.isFindingEarbuds
                                        ? L10n.pick(zh: "停止响铃", en: "Stop Ring", ru: "Остановить")
                                        : L10n.pick(zh: "查找耳机", en: "Find Earbuds", ru: "Найти наушники"),
                                    systemImage: x4.isFindingEarbuds ? "speaker.slash.fill" : "bell.and.waves.left.and.right")
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(x4.isFindingEarbuds ? .red : .accentColor)
                            .disabled(!canControl || (!x4.isFindingEarbuds && x4.isAnyEarbudInEar))

                            Button {
                                buds.startFitTest()
                            } label: {
                                Label(
                                    x4.fitTest == .running
                                        ? L10n.pick(zh: "检测中…", en: "Testing…", ru: "Проверка…")
                                        : L10n.pick(zh: "贴合度检测", en: "Fit Test", ru: "Тест посадки"),
                                    systemImage: "ear.badge.checkmark")
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!canControl || x4.fitTest == .running)
                        }

                        if x4.isAnyEarbudInEar && !x4.isFindingEarbuds {
                            Label(
                                L10n.pick(
                                    zh: "检测到耳机正在佩戴，已禁用查找响铃以保护听力。",
                                    en: "Earbuds detected in ear — Find Ring disabled to protect your hearing.",
                                    ru: "Наушники в ушах — звуковой поиск заблокирован для защиты слуха."),
                                systemImage: "ear.trianglebadge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        } else if confirmFindEarbuds && !x4.isFindingEarbuds {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(L10n.pick(
                                    zh: "请确认耳机未佩戴在耳中，将播放高音量提示音。",
                                    en: "Make sure earbuds are NOT in your ears — a loud tone will play.",
                                    ru: "Убедитесь, что наушники не в ушах — будет громкий сигнал."))
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 8) {
                                    Button(L10n.pick(zh: "播放提示音", en: "Play Sound", ru: "Включить сигнал")) {
                                        confirmFindEarbuds = false
                                        buds.set(findEarbuds: true)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.orange)
                                    .controlSize(.small)
                                    .disabled(!canControl || x4.isAnyEarbudInEar)

                                    Button(L10n.t("取消")) {
                                        confirmFindEarbuds = false
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(8)
                            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        }

                        if case .result(let left, let right) = x4.fitTest {
                            Text(L10n.pick(
                                zh: "贴合度：左耳 \(left.label) · 右耳 \(right.label)",
                                en: "Fit Test: L \(left.label) · R \(right.label)",
                                ru: "Посадка: Л \(left.label) · П \(right.label)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Divider().opacity(PanelDesignTokens.dividerOpacity)

                        // Cervical / Spine Health
                        DisclosureGroup(
                            isExpanded: $showSpineHealth,
                            content: {
                                VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
                                    featureToggle(
                                        title: L10n.pick(zh: "颈椎健康监测", en: "Neck Posture Monitoring", ru: "Мониторинг осанки"),
                                        isOn: x4.spineMonitoring ?? false,
                                        flag: .spineMonitoring)
                                    featureToggle(
                                        title: L10n.pick(zh: "低头疲劳提醒", en: "Fatigue Reminder", ru: "Напоминание об усталости"),
                                        isOn: x4.spineFatigueReminder ?? false,
                                        flag: .spineFatigueReminder)
                                    featureToggle(
                                        title: L10n.pick(zh: "颈部活动提醒", en: "Stretch Reminder", ru: "Напоминание размяться"),
                                        isOn: x4.spineExerciseReminder ?? false,
                                        flag: .spineExerciseReminder)
                                    featureToggle(
                                        title: L10n.pick(zh: "提醒提示音", en: "Reminder Tone", ru: "Звуковой сигнал"),
                                        isOn: x4.spineReminderTone ?? false,
                                        flag: .spineReminderTone)

                                    HStack {
                                        Text(x4.spineCalibration.label)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        if x4.spineCalibration == .calibrating {
                                            Button(L10n.t("取消")) {
                                                buds.cancelSpineCalibration()
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                        } else {
                                            Button(L10n.pick(zh: "校准", en: "Calibrate", ru: "Калибровать")) {
                                                buds.startSpineCalibration()
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                            .disabled(!canControl || !(x4.leftInEar && x4.rightInEar))
                                        }
                                    }
                                    if !(x4.leftInEar && x4.rightInEar) && x4.spineCalibration != .calibrating {
                                        Text(L10n.pick(
                                            zh: "手动校准需要佩戴双耳。",
                                            en: "Wear both earbuds to calibrate posture.",
                                            ru: "Для калибровки наденьте оба наушника."))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    }

                                    HStack {
                                        if let history = x4.spineHistory, history.totalMinutes > 0 {
                                            Text(L10n.pick(
                                                zh: "近 7 天：良好 \(history.healthyPercent)%（正 \(history.normalMinutes)m · 轻 \(history.mildMinutes)m · 重 \(history.severeMinutes)m）",
                                                en: "7d: \(history.healthyPercent)% upright (\(history.normalMinutes)m ok · \(history.mildMinutes)m mild · \(history.severeMinutes)m bent)",
                                                ru: "7 дн: \(history.healthyPercent)% ровно (\(history.normalMinutes)м норм · \(history.mildMinutes)м лёгк · \(history.severeMinutes)м сильн)"))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        } else {
                                            Text(L10n.pick(zh: "近 7 天姿态统计", en: "7-day posture stats", ru: "Статистика осанки (7 дн.)"))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button(L10n.pick(zh: "同步", en: "Sync", ru: "Обновить")) {
                                            buds.refreshSpineHistory()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(!canControl)
                                    }
                                }
                                .padding(.top, 4)
                            },
                            label: {
                                Text(L10n.pick(zh: "颈椎健康（实验性）", en: "Neck Posture Health (Beta)", ru: "Здоровье шеи и осанка (бета)"))
                                    .font(.callout.weight(.medium))
                            })

                        Divider().opacity(PanelDesignTokens.dividerOpacity)

                        // Multipoint Connected Devices Management
                        DisclosureGroup(
                            isExpanded: $showDevices,
                            content: {
                                VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
                                    if x4.sourceDevices.isEmpty {
                                        Text(L10n.pick(
                                            zh: "未读取到已连接设备列表。",
                                            en: "No paired devices reported yet.",
                                            ru: "Список подключённых устройств пока пуст."))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    } else {
                                        ForEach(x4.sourceDevices) { device in
                                            HStack(spacing: 6) {
                                                VStack(alignment: .leading, spacing: 1) {
                                                    HStack(spacing: 4) {
                                                        Text(device.name)
                                                            .font(.callout)
                                                            .lineLimit(1)
                                                        if device.isThisDevice {
                                                            Text(L10n.pick(zh: "本机", en: "This Mac", ru: "Этот Mac"))
                                                                .font(.caption2)
                                                                .padding(.horizontal, 4)
                                                                .padding(.vertical, 1)
                                                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                                                .foregroundStyle(Color.accentColor)
                                                        }
                                                    }
                                                    Text(device.isConnected
                                                         ? (device.isPlaying
                                                            ? L10n.pick(zh: "播放中", en: "Playing", ru: "Воспроизведение")
                                                            : L10n.t("已连接"))
                                                         : L10n.t("未连接"))
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                if !device.isThisDevice {
                                                    Button(device.isConnected
                                                           ? L10n.pick(zh: "断开", en: "Disconnect", ru: "Откл.")
                                                           : L10n.t("连接")) {
                                                        buds.operateMultiConnect(
                                                            device.isConnected ? .disconnect : .connect,
                                                            addressDisplay: device.addressDisplay)
                                                    }
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.mini)
                                                    .disabled(!canControl)
                                                }
                                            }
                                        }
                                    }
                                    Button(L10n.pick(zh: "刷新设备列表", en: "Refresh Devices", ru: "Обновить список")) {
                                        buds.refreshConnectedDevices()
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                    .disabled(!canControl)
                                }
                                .padding(.top, 4)
                            },
                            label: {
                                Text(L10n.pick(zh: "多设备管理", en: "Multipoint Devices", ru: "Подключённые устройства"))
                                    .font(.callout.weight(.medium))
                            })

                        Divider().opacity(PanelDesignTokens.dividerOpacity)

                        // Touch Gesture Customization
                        DisclosureGroup(
                            isExpanded: $showGestures,
                            content: {
                                VStack(alignment: .leading, spacing: PanelDesignTokens.spacing8) {
                                    if x4.touchGestures.isEmpty {
                                        Text(L10n.pick(
                                            zh: "未读取到触控手势配置。",
                                            en: "No touch gesture mappings reported yet.",
                                            ru: "Настройки жестов пока не прочитаны."))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    } else {
                                        ForEach(x4.touchGestures) { gesture in
                                            HStack {
                                                Text("\(gesture.sideLabel) · \(gesture.actionLabel)")
                                                    .font(.caption)
                                                    .lineLimit(1)
                                                Spacer()
                                                Picker("", selection: Binding(
                                                    get: { gesture.function },
                                                    set: { newFn in
                                                        var updated = gesture
                                                        updated.function = newFn
                                                        buds.set(touchGesture: updated)
                                                    }))
                                                {
                                                    if !X4TouchGesture.selectableFunctions.contains(where: { $0.id == gesture.function }) {
                                                        Text(X4TouchGesture.functionLabel(for: gesture.function)).tag(gesture.function)
                                                    }
                                                    ForEach(X4TouchGesture.selectableFunctions, id: \.id) { opt in
                                                        Text(L10n.pick(zh: opt.zh, en: opt.en, ru: opt.ru)).tag(opt.id)
                                                    }
                                                }
                                                .labelsHidden()
                                                .pickerStyle(.menu)
                                                .controlSize(.mini)
                                                .frame(maxWidth: 135)
                                                .disabled(!canControl)
                                            }
                                        }
                                    }
                                }
                                .padding(.top, 4)
                            },
                            label: {
                                Text(L10n.pick(zh: "触控手势设置", en: "Touch Gestures", ru: "Сенсорные жесты"))
                                    .font(.callout.weight(.medium))
                            })
                    }
                    .padding(.top, 6)
                },
                label: {
                    SectionHeader(L10n.pick(zh: "更多功能与设备设置", en: "Device Features & Tools", ru: "Функции устройства и инструменты"))
                })
        }
    }

    private func featureToggle(title: String, isOn: Bool, flag: X4FeatureFlag) -> some View {
        HStack {
            Text(title).font(.callout)
            Spacer()
            Toggle("", isOn: Binding(
                get: { isOn },
                set: { buds.set(featureFlag: flag, enabled: $0) }))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .disabled(!canControl)
        }
    }

    private func cycleChip(_ option: NoiseCycleMask, title: String) -> some View {
        let mask = x4.noiseCycleMask ?? [.anc, .transparency]
        let selected = mask.contains(option)
        return Button {
            var next = mask
            if selected {
                next.remove(option)
            } else {
                next.insert(option)
            }
            if next.rawValue != 0 {
                buds.set(noiseCycleMask: next)
            }
        } label: {
            Text(title)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(selected ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
        .disabled(!canControl)
    }
}
