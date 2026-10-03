import BudsCore
import Foundation

enum IntentBluetoothPermission: String, Codable, Sendable {
    case allowed, denied, restricted, notDetermined
    var actionHint: String? {
        switch self {
        case .allowed: return nil
        case .denied, .restricted: return "请在系统设置 → 隐私与安全性 → 蓝牙中允许此应用，然后回到应用连接耳机。"
        case .notDetermined: return "请先打开应用完成蓝牙授权，并明确连接耳机后重试。"
        }
    }
}

enum EarbudsStatusSource: String, Codable, Sendable {
    case report, readback, vendorBattery, systemBattery, remoteQuery, profileMetadata
}

/// A missing timestamp stays missing. In particular, reading a cached macOS
/// accessory battery value does not make it a new observation.
struct EarbudsStatusField<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value?
    var source: EarbudsStatusSource?
    var asOf: Date?
    var isUnknown: Bool { value == nil }
    static var unknown: Self { Self(value: nil, source: nil, asOf: nil) }

    init(value: Value?, source: EarbudsStatusSource?, asOf: Date?) {
        self.value = value; self.source = source; self.asOf = asOf
    }
    private enum CodingKeys: String, CodingKey { case value, source, asOf, isUnknown }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        value = try fields.decodeIfPresent(Value.self, forKey: .value)
        source = try fields.decodeIfPresent(EarbudsStatusSource.self, forKey: .source)
        asOf = try fields.decodeIfPresent(Date.self, forKey: .asOf)
    }
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        // Explicit null is part of the Shortcuts result contract, rather than
        // an omitted field or an invented zero/current time.
        try fields.encode(value, forKey: .value)
        try fields.encode(source, forKey: .source)
        try fields.encode(asOf, forKey: .asOf)
        try fields.encode(isUnknown, forKey: .isUnknown)
    }
}

struct EarbudsStatusBattery: Codable, Equatable, Sendable {
    var left: EarbudsStatusField<Int> = .unknown
    var right: EarbudsStatusField<Int> = .unknown
    var enclosure: EarbudsStatusField<Int> = .unknown
    var combined: EarbudsStatusField<Int> = .unknown
}

enum EarbudsStatusRefreshOutcome: String, Codable, Sendable {
    case notRequested, confirmed, partial, failed, unavailable
}

/// Shared value projection for Intents and other native presentation/export.
/// No address, remote slot ID, path or custom curve name is included.
struct EarbudsStatusSnapshot: Codable, Equatable, Sendable {
    var controlReady = false
    var permission: IntentBluetoothPermission = .notDetermined
    var refresh: EarbudsStatusRefreshOutcome = .notRequested
    var noise: EarbudsStatusField<String> = .unknown
    var ancLevel: EarbudsStatusField<String> = .unknown
    var equalizer: EarbudsStatusField<String> = .unknown
    var gameMode: EarbudsStatusField<Bool> = .unknown
    var battery = EarbudsStatusBattery()
    var firmware: EarbudsStatusField<String> = .unknown

    static func project(observation: SessionObservation?,
                        dateForObservation: (TimeInterval) -> Date?,
                        systemBattery: EarbudsStatusBattery = EarbudsStatusBattery(),
                        firmware: EarbudsStatusField<String> = .unknown) -> Self {
        var result = Self()
        result.battery = systemBattery
        result.firmware = firmware
        guard let observation else { return result }
        result.controlReady = observation.connectionState == .ready
        let generation = observation.state.connectionGeneration
        for (feature, evidence) in observation.features {
            guard evidence.sessionID == observation.sessionID, evidence.generation == generation else { continue }
            let source: EarbudsStatusSource = evidence.source == .report ? .report : .readback
            let time = dateForObservation(evidence.observedAt)
            switch (feature, evidence.value) {
            case (.noise, .noise(let mode, let level)):
                result.noise = .init(value: mode.label, source: source, asOf: time)
                result.ancLevel = .init(value: mode == .noiseCancellation ? level?.label : nil, source: source, asOf: time)
            case (.equalizer, .equalizer(let preset)):
                result.equalizer = .init(value: preset.label, source: source, asOf: time)
            case (.equalizer, .customEqualizers(let curves)):
                result.equalizer = .init(value: curves.contains(where: \.isSelected) ? "自定义 EQ" : nil,
                                         source: source, asOf: time)
            case (.equalizer, .unknownEqualizer):
                result.equalizer = .init(value: nil, source: source, asOf: time)
            case (.gameMode, .gameMode(let enabled)):
                result.gameMode = .init(value: enabled, source: source, asOf: time)
            default: break
            }
        }
        func vendor(_ slot: BudsProtocol.BatterySlot, fallback: EarbudsStatusField<Int>) -> EarbudsStatusField<Int> {
            guard let sample = observation.state.batteryObservations[slot], sample.generation == generation else { return fallback }
            guard let level = sample.reading?.level else {
                return fallback.value == nil
                    ? .init(value: nil, source: .vendorBattery, asOf: dateForObservation(sample.observedAt)) : fallback
            }
            return .init(value: level, source: .vendorBattery, asOf: dateForObservation(sample.observedAt))
        }
        result.battery.left = vendor(.left, fallback: systemBattery.left)
        result.battery.right = vendor(.right, fallback: systemBattery.right)
        result.battery.enclosure = vendor(.enclosure, fallback: systemBattery.enclosure)
        return result
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
    var summary: String {
        let values = [("左耳", battery.left), ("右耳", battery.right), ("充电盒", battery.enclosure), ("耳机", battery.combined)]
        let batteryText = values.map { name, field in
            "\(name)：\(field.value.map { "\($0)%" } ?? "未知")"
        }.joined(separator: "；")
        return "已观测状态（各项来源与时间见结果 JSON）：\(batteryText)"
            + (permission.actionHint.map { "。\($0)" } ?? "")
    }
}
