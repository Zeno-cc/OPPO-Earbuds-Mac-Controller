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
    public var dualConnection: Bool?
    public var sleepDetection: Bool?
    public var headMotion: Bool?
    public var windNoiseReduction: Bool?
    public var spineMonitoring: Bool?
    public var spineFatigueReminder: Bool?
    public var spineExerciseReminder: Bool?
    public var spineReminderTone: Bool?
    public var spineCalibration: SpineCalibrationState = .unknown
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
}
