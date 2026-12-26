import Foundation

public enum AdaptiveANCLevel: UInt16, CaseIterable, Identifiable, Equatable, Sendable {
    case lessNoise = 0x1000
    case standard = 0x2000
    case moreNoise = 0x4000

    public var id: UInt16 { rawValue }

    public var label: String {
        switch self {
        case .lessNoise:
            return L10n.pick(zh: "更少噪音", en: "Less Noise", ru: "Меньше шума")
        case .standard:
            return L10n.pick(zh: "标准", en: "Standard", ru: "Стандарт")
        case .moreNoise:
            return L10n.pick(zh: "更多噪音", en: "More Noise", ru: "Больше шума")
        }
    }
}

public enum SpatialAudioMode: UInt8, CaseIterable, Identifiable, Equatable, Sendable {
    case off = 0
    case fixed = 1
    case headTracking = 2

    public var id: UInt8 { rawValue }

    public var label: String {
        switch self {
        case .off:
            return L10n.pick(zh: "关闭", en: "Off", ru: "Выкл")
        case .fixed:
            return L10n.pick(zh: "固定", en: "Fixed", ru: "Фиксир.")
        case .headTracking:
            return L10n.pick(zh: "头部跟踪", en: "Head Tracking", ru: "Отслеживание")
        }
    }
}

public struct BassWaveState: Equatable, Sendable {
    public var min: Int8
    public var max: Int8
    public var current: Int8

    public init(min: Int8 = -5, max: Int8 = 5, current: Int8 = 0) {
        self.min = min
        self.max = max
        self.current = current
    }
}

public enum X4EQPreset: UInt8, CaseIterable, Identifiable, Equatable, Sendable {
    case dynaudioOriginal = 0x00
    case dynaudioHiRes = 0x07
    case vocals = 0x02
    case clearTreble = 0x01
    case deepBass = 0x03

    public var id: UInt8 { rawValue }

    public var label: String {
        switch self {
        case .dynaudioOriginal:
            return L10n.pick(zh: "丹拿原声", en: "Dynaudio Original", ru: "Dynaudio Оригинал")
        case .dynaudioHiRes:
            return L10n.pick(zh: "丹拿高解析", en: "Dynaudio Hi-Res", ru: "Dynaudio Hi-Res")
        case .vocals:
            return L10n.pick(zh: "纯享人声", en: "Vocals", ru: "Вокал")
        case .clearTreble:
            return L10n.pick(zh: "清亮高音", en: "Clear Treble", ru: "Чистые высокие")
        case .deepBass:
            return L10n.pick(zh: "澎湃低音", en: "Deep Bass", ru: "Мощный бас")
        }
    }
}

public enum AudioCodec: UInt8, Equatable, Sendable {
    case sbc = 1
    case aac = 2
    case ldac = 3
    case aptx = 4
    case aptxHD = 5
    case aptxAdaptive = 6
    case lhdc = 7
    case lhdcV5 = 8

    public var label: String {
        switch self {
        case .sbc: return "SBC"
        case .aac: return "AAC"
        case .ldac: return "LDAC"
        case .aptx: return "aptX"
        case .aptxHD: return "aptX HD"
        case .aptxAdaptive: return "aptX Adaptive"
        case .lhdc: return "LHDC"
        case .lhdcV5: return "LHDC 5.0"
        }
    }
}

public enum FitQuality: Equatable, Sendable {
    case unknown
    case good
    case average
    case poor
    case failed

    public var label: String {
        switch self {
        case .unknown: return L10n.pick(zh: "未知", en: "Unknown", ru: "Неизвестно")
        case .good: return L10n.pick(zh: "良好", en: "Good Seal", ru: "Хорошее")
        case .average: return L10n.pick(zh: "一般", en: "Average", ru: "Среднее")
        case .poor: return L10n.pick(zh: "较差", en: "Adjust Fit", ru: "Поправьте")
        case .failed: return L10n.pick(zh: "检测失败", en: "Failed", ru: "Ошибка")
        }
    }
}

public enum FitTestState: Equatable, Sendable {
    case idle
    case running
    case result(left: FitQuality, right: FitQuality)
}

public enum X4FeatureFlag: UInt8, CaseIterable, Sendable {
    case wearDetection = 0x04
    case goldenSound = 0x0B
    case dualConnection = 0x11
    case bassWave = 0x1D
    case spineMonitoring = 0x22
    case spineFatigueReminder = 0x23
    case spineExerciseReminder = 0x24
    case gameModeMaster = 0x28
    case sleepDetection = 0x3A
    case headMotion = 0x3B
    case spineReminderTone = 0x3C
    case windNoiseReduction = 0x3E
}

public struct X4SourceDevice: Identifiable, Equatable, Sendable {
    public var addressDisplay: [UInt8] // 6 bytes in display order (for 0x0429)
    public var name: String
    public var state: UInt8
    public var flags: UInt8

    public var id: String { addressDisplay.map { String(format: "%02X", $0) }.joined(separator: ":") }
    public var isThisDevice: Bool { (flags & 0x01) != 0 }
    public var isPlaying: Bool { (flags & 0x04) != 0 }
    public var isConnected: Bool { state != 0 && state != 3 }

    public init(addressDisplay: [UInt8], name: String, state: UInt8, flags: UInt8) {
        self.addressDisplay = addressDisplay
        self.name = name
        self.state = state
        self.flags = flags
    }
}

public enum X4MultiConnectOp: UInt8, Sendable {
    case connect = 1
    case disconnect = 2
    case remove = 3
}

public struct X4TouchGesture: Identifiable, Equatable, Sendable {
    public var side: UInt8      // 1=Left, 2=Right, 4=Both
    public var button: UInt8
    public var action: UInt8    // 1=Single, 2=Double, 3=Triple, 4=LongPress, 6=Swipe
    public var function: UInt8

    public var id: String { "\(side)-\(button)-\(action)" }

    public var sideLabel: String {
        switch side {
        case 1: return L10n.t("左耳")
        case 2: return L10n.t("右耳")
        default: return L10n.pick(zh: "双耳", en: "Both", ru: "Оба")
        }
    }

    public var actionLabel: String {
        switch action {
        case 1: return L10n.pick(zh: "单击", en: "Single Tap", ru: "1 нажатие")
        case 2: return L10n.pick(zh: "双击", en: "Double Tap", ru: "2 нажатия")
        case 3: return L10n.pick(zh: "三击", en: "Triple Tap", ru: "3 нажатия")
        case 4: return L10n.pick(zh: "长按", en: "Long Press", ru: "Удержание")
        case 6: return L10n.pick(zh: "滑动", en: "Swipe", ru: "Свайп")
        default: return "#\(action)"
        }
    }

    public static let selectableFunctions: [(id: UInt8, zh: String, en: String, ru: String)] = [
        (0, "无", "None", "Нет"),
        (1, "播放 / 暂停", "Play / Pause", "Пауза / Воспр."),
        (5, "上一首", "Previous Track", "Предыдущий трек"),
        (6, "下一首", "Next Track", "Следующий трек"),
        (8, "降噪切换", "Noise Control", "Шумоподавление"),
        (3, "语音助手", "Voice Assistant", "Голосовой помощник"),
        (11, "音量+", "Volume Up", "Громкость +"),
        (12, "音量-", "Volume Down", "Громкость −"),
        (7, "音量调节", "Volume Control", "Регулировка громкости"),
        (13, "切换设备", "Switch Device", "Сменить устройство"),
        (17, "游戏模式", "Game Mode", "Игровой режим"),
    ]

    public static func functionLabel(for code: UInt8) -> String {
        if let found = selectableFunctions.first(where: { $0.id == code }) {
            return L10n.pick(zh: found.zh, en: found.en, ru: found.ru)
        }
        return "#\(code)"
    }

    public init(side: UInt8, button: UInt8, action: UInt8, function: UInt8) {
        self.side = side
        self.button = button
        self.action = action
        self.function = function
    }
}

public struct SpineHistoryBucket: Equatable, Sendable {
    public var timestamp: UInt32
    public var normalSeconds: UInt16
    public var mildSeconds: UInt16
    public var severeSeconds: UInt16

    public init(timestamp: UInt32, normalSeconds: UInt16, mildSeconds: UInt16, severeSeconds: UInt16) {
        self.timestamp = timestamp
        self.normalSeconds = normalSeconds
        self.mildSeconds = mildSeconds
        self.severeSeconds = severeSeconds
    }
}

public struct SpineHistorySummary: Equatable, Sendable {
    public var normalMinutes: Int
    public var mildMinutes: Int
    public var severeMinutes: Int

    public var totalMinutes: Int { normalMinutes + mildMinutes + severeMinutes }
    public var healthyPercent: Int {
        guard totalMinutes > 0 else { return 0 }
        return Int((Double(normalMinutes) / Double(totalMinutes) * 100).rounded())
    }
}

public enum SpineCalibrationState: Equatable, Sendable {
    case unknown
    case uncalibrated
    case calibrated
    case calibrating
    case failed(UInt8)

    public var label: String {
        switch self {
        case .unknown:
            return L10n.pick(zh: "校准状态未知", en: "Calibration unknown", ru: "Калибровка неизвестна")
        case .uncalibrated:
            return L10n.pick(zh: "未校准", en: "Not calibrated", ru: "Не откалибровано")
        case .calibrated:
            return L10n.pick(zh: "已校准", en: "Calibrated", ru: "Откалибровано")
        case .calibrating:
            return L10n.pick(zh: "正在校准…请保持坐姿端正", en: "Calibrating… sit upright", ru: "Калибровка… держите голову ровно")
        case .failed(let code):
            return L10n.pick(zh: "校准失败（\(code)）", en: "Calibration failed (\(code))", ru: "Ошибка калибровки (\(code))")
        }
    }
}

public struct NoiseCycleMask: OptionSet, Equatable, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let off = Self(rawValue: 1 << 0)
    public static let anc = Self(rawValue: 1 << 1)
    public static let transparency = Self(rawValue: 1 << 2)
    public static let adaptive = Self(rawValue: 1 << 11)

    public static let allSupported: Self = [.off, .anc, .transparency, .adaptive]
}

public struct X4FeatureState: Equatable, Sendable {
    public var adaptiveLevel: AdaptiveANCLevel?
    public var spatialAudio: SpatialAudioMode?
    public var bassWave: BassWaveState?
    public var bassWaveEnabled: Bool?
    public var gameSoundEnabled: Bool?
    public var promptVolume: Int?
    public var wearDetection: Bool?
    public var goldenSoundEnabled: Bool?
    public var goldenSoundProfileName: String?
    public var dualConnection: Bool?
    public var sleepDetection: Bool?
    public var headMotion: Bool?
    public var windNoiseReduction: Bool?
    public var spineMonitoring: Bool?
    public var spineFatigueReminder: Bool?
    public var spineExerciseReminder: Bool?
    public var spineReminderTone: Bool?
    public var spineCalibration: SpineCalibrationState = .unknown
    public var spineHistory: SpineHistorySummary?
    public var sourceDevices: [X4SourceDevice] = []
    public var touchGestures: [X4TouchGesture] = []
    public var codec: AudioCodec?
    public var leftInEar: Bool = false
    public var rightInEar: Bool = false
    public var isFindingEarbuds: Bool = false
    public var fitTest: FitTestState = .idle
    public var noiseCycleMask: NoiseCycleMask?
    public var x4EqualizerPreset: X4EQPreset?

    public var isAnyEarbudInEar: Bool { leftInEar || rightInEar }

    public init() {}
}

public enum X4Protocol {
    public static let opcodeSpatialResponse: UInt16 = 0x2a81
    public static let opcodeSpatialNotification: UInt16 = 0x1005
    public static let opcodeBassResponse: UInt16 = 0x2481
    public static let opcodeBassNotification: UInt16 = 0x0805
    public static let opcodeGameSoundResponse: UInt16 = 0x2b81
    public static let opcodePromptVolumeResponse: UInt16 = 0x3081
    public static let opcodeCodecResponse: UInt16 = 0x1481
    public static let opcodeWearStateResponse: UInt16 = 0x0981
    public static let opcodeTouchControlsResponse: UInt16 = 0x0881
    public static let opcodeConnectedDevicesResponse: UInt16 = 0x1281
    public static let opcodeGoldenSoundResponse: UInt16 = 0x1581
    public static let opcodeSpineCalibrationResponse: UInt16 = 0x2981
    public static let opcodeSpineNotification: UInt16 = 0x0a05
    public static let opcodeFeatureNotification: UInt16 = 0x0305

    public static func decodeSpatialAudio(_ frame: BudsProtocol.Frame) -> SpatialAudioMode? {
        if frame.opcode == opcodeSpatialResponse, frame.payload.count >= 2, frame.payload[0] == 0x00 {
            return SpatialAudioMode(rawValue: frame.payload[1])
        }
        if frame.opcode == opcodeSpatialNotification, frame.payload.count >= 1 {
            return SpatialAudioMode(rawValue: frame.payload[0])
        }
        return nil
    }

    public static func decodeBassWave(_ frame: BudsProtocol.Frame) -> BassWaveState? {
        let offset: Int
        if frame.opcode == opcodeBassResponse, frame.payload.count >= 4, frame.payload[0] == 0x00 {
            offset = 1
        } else if frame.opcode == opcodeBassNotification, frame.payload.count >= 3 {
            offset = 0
        } else {
            return nil
        }
        let min = Int8(bitPattern: frame.payload[offset])
        let max = Int8(bitPattern: frame.payload[offset + 1])
        let cur = Int8(bitPattern: frame.payload[offset + 2])
        guard min <= max else { return nil }
        return BassWaveState(min: min, max: max, current: Swift.min(Swift.max(cur, min), max))
    }

    public static func decodeGameSound(_ frame: BudsProtocol.Frame) -> Bool? {
        guard frame.opcode == opcodeGameSoundResponse,
              frame.payload.count >= 3,
              frame.payload[0] == 0x00
        else { return nil }
        return frame.payload[1] != 0
    }

    public static func decodePromptVolume(_ frame: BudsProtocol.Frame) -> Int? {
        guard frame.opcode == opcodePromptVolumeResponse,
              frame.payload.count >= 2,
              frame.payload[0] == 0x00
        else { return nil }
        let volume = Int(frame.payload[1])
        guard (1...10).contains(volume) else { return nil }
        return volume
    }

    public static func decodeCodec(_ frame: BudsProtocol.Frame) -> AudioCodec? {
        guard frame.opcode == opcodeCodecResponse,
              frame.payload.count >= 2,
              frame.payload[0] == 0x00
        else { return nil }
        return AudioCodec(rawValue: frame.payload[1])
    }

    public static func decodeFeatureFlags(_ frame: BudsProtocol.Frame) -> [X4FeatureFlag: Bool] {
        let pairsStart: Int
        let count: Int
        if frame.opcode == BudsProtocol.opcodeGameModeResponse,
           frame.payload.count >= 2, frame.payload[0] == 0x00
        {
            count = Int(frame.payload[1])
            pairsStart = 2
        } else if frame.opcode == opcodeFeatureNotification,
                  frame.payload.count >= 2
        {
            count = Int(frame.payload[0])
            pairsStart = 1
        } else {
            return [:]
        }
        guard frame.payload.count >= pairsStart + count * 2 else { return [:] }
        var result: [X4FeatureFlag: Bool] = [:]
        for i in 0..<count {
            let id = frame.payload[pairsStart + i * 2]
            let val = frame.payload[pairsStart + i * 2 + 1]
            if let flag = X4FeatureFlag(rawValue: id), val == 0 || val == 1 {
                result[flag] = (val == 1)
            }
        }
        return result
    }

    public static func decodeFitTestEvent(_ frame: BudsProtocol.Frame) -> (left: FitQuality, right: FitQuality)? {
        guard frame.opcode == BudsProtocol.opcodeStatusReport,
              frame.payload.count >= 5,
              frame.payload[0] == 0x04
        else { return nil }
        var left: FitQuality = .unknown
        var right: FitQuality = .unknown
        func map(_ b: UInt8) -> FitQuality {
            switch b {
            case 1: return .good
            case 0: return .average
            case 6: return .poor
            default: return .failed
            }
        }
        var idx = 1
        while idx + 1 < frame.payload.count && idx <= 3 {
            let side = frame.payload[idx]
            let quality = map(frame.payload[idx + 1])
            if side == 1 { left = quality }
            else if side == 2 { right = quality }
            idx += 2
        }
        return (left, right)
    }

    public static func decodeNoiseCycleResponse(_ frame: BudsProtocol.Frame) -> NoiseCycleMask? {
        guard frame.opcode == BudsProtocol.opcodeNoiseModeResponse,
              frame.payload.count >= 5,
              frame.payload[0] == 0x00,
              frame.payload[1] == 0x02
        else { return nil }
        let mask = UInt16(frame.payload[3]) | (UInt16(frame.payload[4]) << 8)
        return NoiseCycleMask(rawValue: mask)
    }

    public static func decodeAdaptiveANCLevel(from frame: BudsProtocol.Frame) -> AdaptiveANCLevel? {
        let value: UInt16
        if frame.opcode == BudsProtocol.opcodeStatusReport,
           frame.payload.count >= 5,
           frame.payload[0] == 0x03, frame.payload[1] == 0x01, frame.payload[2] == 0x01
        {
            value = UInt16(frame.payload[3]) | (UInt16(frame.payload[4]) << 8)
        } else if frame.opcode == BudsProtocol.opcodeNoiseModeResponse,
                  frame.payload.count >= 5,
                  frame.payload[0] == 0x00, frame.payload[1] == 0x01, frame.payload[2] == 0x01
        {
            value = UInt16(frame.payload[3]) | (UInt16(frame.payload[4]) << 8)
        } else {
            return nil
        }
        return AdaptiveANCLevel(rawValue: value)
    }

    /// Parses Enco X4 wear flags from either `0x8109` (`[00][n]{slot, flags}...`) or
    /// unsolicited placement event `02` (`[02][n]{slot, flags}...`).
    /// Bit 1 (`0x02`) is set when the earbud is physically worn in the ear (e.g. `0x07`).
    public static func decodeWearInEar(_ frame: BudsProtocol.Frame) -> (left: Bool?, right: Bool?)? {
        let count: Int
        let start: Int
        if frame.opcode == opcodeWearStateResponse,
           frame.payload.count >= 2, frame.payload[0] == 0x00
        {
            count = Int(frame.payload[1])
            start = 2
        } else if frame.opcode == BudsProtocol.opcodeStatusReport,
                  frame.payload.count >= 2, frame.payload[0] == 0x02
        {
            count = Int(frame.payload[1])
            start = 2
        } else {
            return nil
        }
        guard count > 0, frame.payload.count >= start + count * 2 else { return nil }
        var left: Bool?
        var right: Bool?
        for i in 0..<count {
            let slot = frame.payload[start + i * 2]
            let flags = frame.payload[start + i * 2 + 1]
            let inEar = (flags & 0x02) != 0
            if slot == 1 { left = inEar }
            else if slot == 2 { right = inEar }
        }
        guard left != nil || right != nil else { return nil }
        return (left, right)
    }

    /// Parses `0x8129 [00][0/1]` calibration status response.
    public static func decodeSpineCalibrationStatus(_ frame: BudsProtocol.Frame) -> SpineCalibrationState? {
        guard frame.opcode == opcodeSpineCalibrationResponse,
              frame.payload.count >= 2,
              frame.payload[0] == 0x00
        else { return nil }
        switch frame.payload[1] {
        case 0x00: return .uncalibrated
        case 0x01: return .calibrated
        default: return nil
        }
    }

    /// Parses `0x050A [01 result]` calibration result push (`0` = success).
    public static func decodeSpineCalibrationResult(_ frame: BudsProtocol.Frame) -> SpineCalibrationState? {
        guard frame.opcode == opcodeSpineNotification,
              frame.payload.count >= 2,
              frame.payload[0] == 0x01
        else { return nil }
        let code = frame.payload[1]
        return code == 0 ? .calibrated : .failed(code)
    }

    /// Parses `0x050A [03 count (ts u32 LE, normal u16 LE, mild u16 LE, severe u16 LE, other u16 LE)*count]`.
    public static func decodeSpineHistoryBuckets(_ frame: BudsProtocol.Frame) -> [SpineHistoryBucket]? {
        guard frame.opcode == opcodeSpineNotification,
              frame.payload.count >= 2,
              frame.payload[0] == 0x03
        else { return nil }
        let count = Int(frame.payload[1])
        guard frame.payload.count >= 2 + count * 12 else { return nil }
        var buckets: [SpineHistoryBucket] = []
        buckets.reserveCapacity(count)
        for i in 0..<count {
            let o = 2 + i * 12
            let ts = UInt32(frame.payload[o])
                | (UInt32(frame.payload[o + 1]) << 8)
                | (UInt32(frame.payload[o + 2]) << 16)
                | (UInt32(frame.payload[o + 3]) << 24)
            let normal = UInt16(frame.payload[o + 4]) | (UInt16(frame.payload[o + 5]) << 8)
            let mild = UInt16(frame.payload[o + 6]) | (UInt16(frame.payload[o + 7]) << 8)
            let severe = UInt16(frame.payload[o + 8]) | (UInt16(frame.payload[o + 9]) << 8)
            buckets.append(SpineHistoryBucket(
                timestamp: ts, normalSeconds: normal, mildSeconds: mild, severeSeconds: severe))
        }
        return buckets
    }

    /// Parses `0x8108 [00][count]{side, button, action, func}*count`.
    public static func decodeTouchGestures(_ frame: BudsProtocol.Frame) -> [X4TouchGesture]? {
        guard frame.opcode == opcodeTouchControlsResponse,
              frame.payload.count >= 2,
              frame.payload[0] == 0x00
        else { return nil }
        let count = Int(frame.payload[1])
        guard count > 0, frame.payload.count >= 2 + count * 4 else { return nil }
        var list: [X4TouchGesture] = []
        list.reserveCapacity(count)
        for i in 0..<count {
            let o = 2 + i * 4
            let side = frame.payload[o]
            let button = frame.payload[o + 1]
            let action = frame.payload[o + 2]
            let fn = frame.payload[o + 3]
            // Keep standard media/control gestures (actions 1,2,3,4,6 on left/right/both).
            if [1, 2, 4].contains(side), [1, 2, 3, 4, 6].contains(action) {
                list.append(X4TouchGesture(side: side, button: button, action: action, function: fn))
            }
        }
        return list
    }

    /// Parses connected/paired source devices from `0x8112` or event `06` (`0x0204`).
    public static func decodeSourceDevices(_ frame: BudsProtocol.Frame) -> [X4SourceDevice]? {
        let p = frame.payload
        let offsetStart: Int
        if frame.opcode == BudsProtocol.opcodeStatusReport, p.count >= 2, p[0] == 0x06 {
            offsetStart = 1
        } else if frame.opcode == opcodeConnectedDevicesResponse, p.count >= 2, p[0] == 0x00 {
            offsetStart = 1
        } else {
            return nil
        }
        var offset = offsetStart
        let count = Int(p[offset])
        offset += 1
        var list: [X4SourceDevice] = []
        for _ in 0..<count {
            guard offset + 10 <= p.count else { return nil }
            let macLE = Array(p[offset..<(offset + 6)])
            let entryLength = Int(p[offset + 6])
            let state = p[offset + 7]
            let flags = p[offset + 8]
            let nameLen = Int(p[offset + 9])
            let nameStart = offset + 10
            guard entryLength >= nameLen + 3, nameStart + nameLen <= p.count else { return nil }
            let name = String(bytes: p[nameStart..<(nameStart + nameLen)], encoding: .utf8) ?? ""
            offset = offset + 7 + entryLength
            if macLE.allSatisfy({ $0 == 0 }) { continue }
            list.append(X4SourceDevice(
                addressDisplay: Array(macLE.reversed()),
                name: name.isEmpty ? macLE.reversed().map { String(format: "%02X", $0) }.joined(separator: ":") : name,
                state: state,
                flags: flags))
        }
        return list.sorted {
            if $0.isThisDevice != $1.isThisDevice { return $0.isThisDevice }
            return $0.isConnected && !$1.isConnected
        }
    }

    /// Parses `0x8115 [00, 03, 12, (side,type,db)*12, UID:4, name:UTF8]` Golden Sound profile name.
    public static func decodeGoldenSoundProfileName(_ frame: BudsProtocol.Frame) -> String? {
        guard frame.opcode == opcodeGoldenSoundResponse,
              frame.payload.count > 43,
              frame.payload[0] == 0x00
        else { return nil }
        let nameBytes = Array(frame.payload[43...])
        let trimmed = String(bytes: nameBytes, encoding: .utf8)?
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }
}
