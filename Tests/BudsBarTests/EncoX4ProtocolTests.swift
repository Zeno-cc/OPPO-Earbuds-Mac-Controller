@testable import BudsCore
import XCTest

final class EncoX4ProtocolTests: XCTestCase {
    func testProfileResolutionAndCapabilities() {
        XCTAssertEqual(BudsProtocol.Profile.forDeviceName("OPPO Enco X4"), .encoX4)
        XCTAssertEqual(BudsProtocol.Profile.forDeviceName("Enco X4"), .encoX4)

        let caps = BudsProtocol.Profile.encoX4.capabilities
        XCTAssertTrue(caps.contains(.noiseControl))
        XCTAssertTrue(caps.contains(.ancLevels))
        XCTAssertTrue(caps.contains(.battery))
        XCTAssertTrue(caps.contains(.placement))
        XCTAssertTrue(caps.contains(.activeBatteryQuery))
        XCTAssertTrue(caps.contains(.deviceInformation))
        XCTAssertTrue(caps.contains(.equalizer))
        XCTAssertTrue(caps.contains(.gameMode))
        XCTAssertTrue(BudsProtocol.Profile.encoX4.supportsCustomEqualizer)
    }

    func testNoiseModeCommandValuesAndDecoding() {
        let profile = BudsProtocol.Profile.encoX4
        XCTAssertEqual(profile.commandValue(for: .off, level: nil), 0x01)
        XCTAssertEqual(profile.commandValue(for: .transparency, level: nil), 0x04)
        XCTAssertEqual(profile.commandValue(for: .noiseCancellation, level: nil), 0x02)
        XCTAssertEqual(profile.commandValue(for: .noiseCancellation, level: .max), 0x10)
        XCTAssertEqual(profile.commandValue(for: .noiseCancellation, level: .moderate), 0x20)
        XCTAssertEqual(profile.commandValue(for: .noiseCancellation, level: .mild), 0x40)
        XCTAssertEqual(profile.commandValue(for: .noiseCancellation, level: .smart), 0x80)

        XCTAssertEqual(profile.decodeNoiseMode(0x0008)?.mode, .off)
        XCTAssertEqual(profile.decodeNoiseMode(0x0100)?.mode, .transparency)
        XCTAssertEqual(profile.decodeNoiseMode(0x0010)?.level, .max)
        XCTAssertEqual(profile.decodeNoiseMode(0x0020)?.level, .moderate)
        XCTAssertEqual(profile.decodeNoiseMode(0x0040)?.level, .mild)
        XCTAssertEqual(profile.decodeNoiseMode(0x0080)?.level, .smart)
        XCTAssertEqual(profile.decodeNoiseMode(0x2000)?.mode, .noiseCancellation)
        XCTAssertNil(profile.decodeNoiseMode(0x2000)?.level)
    }

    func testInterpretNoiseModeQueryResponse() {
        let frame = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeNoiseModeResponse,
            sequence: 0x02,
            payload: [0x00, 0x01, 0x01, 0x00, 0x01],
            raw: [])
        XCTAssertEqual(
            BudsProtocol.interpretNoiseModeResponse(frame, profile: .encoX4),
            [.noiseMode(.transparency)])

        let deepFrame = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeNoiseModeResponse,
            sequence: 0x03,
            payload: [0x00, 0x01, 0x01, 0x10, 0x00],
            raw: [])
        XCTAssertEqual(
            BudsProtocol.interpretNoiseModeResponse(deepFrame, profile: .encoX4),
            [.noiseMode(.noiseCancellation), .ancLevel(.max)])
    }

    func testPlacementAndBatteryChargingDecoding() {
        let profile = BudsProtocol.Profile.encoX4
        XCTAssertEqual(profile.decodePlacement(0x04), .inCase)
        XCTAssertEqual(profile.decodePlacement(0x05), .inUse)
        XCTAssertEqual(profile.decodePlacement(0x07), .inUse)

        // Enco X4 battery response: 00 03 01 C6 02 C6 03 46 -> L 70% charging, R 70% charging, Case 70%
        let batteryFrame = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeBatteryResponse,
            sequence: 0x01,
            payload: [0x00, 0x03, 0x01, 0xC6, 0x02, 0xC6, 0x03, 0x46],
            raw: [])
        let updates = BudsProtocol.interpretBatteryResponse(batteryFrame, profile: .encoX4)
        XCTAssertEqual(updates, [
            .battery(.left, BatteryReading(level: 70, isCharging: true)),
            .battery(.right, BatteryReading(level: 70, isCharging: true)),
            .battery(.enclosure, BatteryReading(level: 70, isCharging: false)),
        ])
    }

    func testExtendedX4Parsers() {
        let spatialFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeSpatialResponse, sequence: 1, payload: [0x00, 0x02], raw: [])
        XCTAssertEqual(X4Protocol.decodeSpatialAudio(spatialFrame), .headTracking)

        let bassFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeBassResponse, sequence: 2,
            payload: [0x00, UInt8(bitPattern: Int8(-5)), 5, 3], raw: [])
        XCTAssertEqual(X4Protocol.decodeBassWave(bassFrame), BassWaveState(min: -5, max: 5, current: 3))

        let gameSoundFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeGameSoundResponse, sequence: 3, payload: [0x00, 0x03, 0x02, 0x03, 0x00], raw: [])
        XCTAssertEqual(X4Protocol.decodeGameSound(gameSoundFrame), true)

        let promptFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodePromptVolumeResponse, sequence: 4, payload: [0x00, 0x06], raw: [])
        XCTAssertEqual(X4Protocol.decodePromptVolume(promptFrame), 6)

        let codecFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeCodecResponse, sequence: 5, payload: [0x00, 0x02], raw: [])
        XCTAssertEqual(X4Protocol.decodeCodec(codecFrame), .aac)

        let flagsFrame = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeGameModeResponse, sequence: 6,
            payload: [0x00, 0x03, 0x04, 0x01, 0x11, 0x01, 0x3B, 0x00], raw: [])
        let flags = X4Protocol.decodeFeatureFlags(flagsFrame)
        XCTAssertEqual(flags[.wearDetection], true)
        XCTAssertEqual(flags[.dualConnection], true)
        XCTAssertEqual(flags[.headMotion], false)

        let fitFrame = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeStatusReport, sequence: 7,
            payload: [0x04, 0x01, 0x01, 0x02, 0x06], raw: [])
        let fit = X4Protocol.decodeFitTestEvent(fitFrame)
        XCTAssertEqual(fit?.left, .good)
        XCTAssertEqual(fit?.right, .poor)

        let cycleFrame = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeNoiseModeResponse, sequence: 8,
            payload: [0x00, 0x02, 0x03, 0x06, 0x00], raw: [])
        XCTAssertEqual(X4Protocol.decodeNoiseCycleResponse(cycleFrame), [.anc, .transparency])

        // Wear in-ear detection (0x07 = in ear, 0x05 = out of case not in ear, 0x04 = in case)
        let wearEvent = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeStatusReport, sequence: 9,
            payload: [0x02, 0x02, 0x01, 0x07, 0x02, 0x05], raw: [])
        let wear = X4Protocol.decodeWearInEar(wearEvent)
        XCTAssertEqual(wear?.left, true)
        XCTAssertEqual(wear?.right, false)

        let wearQueryReply = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeWearStateResponse, sequence: 10,
            payload: [0x00, 0x02, 0x01, 0x04, 0x02, 0x07], raw: [])
        let wear2 = X4Protocol.decodeWearInEar(wearQueryReply)
        XCTAssertEqual(wear2?.left, false)
        XCTAssertEqual(wear2?.right, true)

        // Wind noise reduction (0x3E) & Spine health flags (0x22..0x24, 0x3C)
        let extraFlagsFrame = BudsProtocol.Frame(
            opcode: BudsProtocol.opcodeGameModeResponse, sequence: 11,
            payload: [0x00, 0x05, 0x3E, 0x01, 0x22, 0x01, 0x23, 0x00, 0x24, 0x01, 0x3C, 0x01], raw: [])
        let extraFlags = X4Protocol.decodeFeatureFlags(extraFlagsFrame)
        XCTAssertEqual(extraFlags[.windNoiseReduction], true)
        XCTAssertEqual(extraFlags[.spineMonitoring], true)
        XCTAssertEqual(extraFlags[.spineFatigueReminder], false)
        XCTAssertEqual(extraFlags[.spineExerciseReminder], true)
        XCTAssertEqual(extraFlags[.spineReminderTone], true)

        // Spine calibration query & push result
        let calStatusFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeSpineCalibrationResponse, sequence: 12,
            payload: [0x00, 0x01], raw: [])
        XCTAssertEqual(X4Protocol.decodeSpineCalibrationStatus(calStatusFrame), .calibrated)

        let calResultFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeSpineNotification, sequence: 13,
            payload: [0x01, 0x00], raw: [])
        XCTAssertEqual(X4Protocol.decodeSpineCalibrationResult(calResultFrame), .calibrated)

        // Touch gestures (0x8108)
        let gesturesFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeTouchControlsResponse, sequence: 14,
            payload: [0x00, 0x02, 0x01, 0x01, 0x02, 0x06, 0x02, 0x01, 0x04, 0x08], raw: [])
        let gestures = X4Protocol.decodeTouchGestures(gesturesFrame)
        XCTAssertEqual(gestures?.count, 2)
        XCTAssertEqual(gestures?.first?.side, 1)
        XCTAssertEqual(gestures?.first?.action, 2)
        XCTAssertEqual(gestures?.first?.function, 6)

        // Multipoint source devices (0x8112)
        let nameBytes = Array("Pixel".utf8)
        let devPayload: [UInt8] = [0x00, 0x01, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF, UInt8(nameBytes.count + 3), 0x01, 0x05, UInt8(nameBytes.count)] + nameBytes
        let devFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeConnectedDevicesResponse, sequence: 15,
            payload: devPayload, raw: [])
        let devices = X4Protocol.decodeSourceDevices(devFrame)
        XCTAssertEqual(devices?.count, 1)
        XCTAssertEqual(devices?.first?.name, "Pixel")
        XCTAssertEqual(devices?.first?.isThisDevice, true)
        XCTAssertEqual(devices?.first?.isPlaying, true)
        XCTAssertEqual(devices?.first?.addressDisplay, [0xFF, 0xEE, 0xDD, 0xCC, 0xBB, 0xAA])

        // 7-day spine history bucket (0x050A [03 count ...])
        let histPayload: [UInt8] = [0x03, 0x01, 0x10, 0x00, 0x00, 0x00, 0x78, 0x00, 0x3C, 0x00, 0x1E, 0x00, 0x00, 0x00]
        let histFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeSpineNotification, sequence: 16,
            payload: histPayload, raw: [])
        let buckets = X4Protocol.decodeSpineHistoryBuckets(histFrame)
        XCTAssertEqual(buckets?.count, 1)
        XCTAssertEqual(buckets?.first?.normalSeconds, 120)
        XCTAssertEqual(buckets?.first?.mildSeconds, 60)
        XCTAssertEqual(buckets?.first?.severeSeconds, 30)

        // Golden Sound profile name (0x8115)
        let gsPayload: [UInt8] = [0x00, 0x03, 0x0C] + Array(repeating: 0, count: 40) + Array("MyProfile".utf8)
        let gsFrame = BudsProtocol.Frame(
            opcode: X4Protocol.opcodeGoldenSoundResponse, sequence: 17,
            payload: gsPayload, raw: [])
        XCTAssertEqual(X4Protocol.decodeGoldenSoundProfileName(gsFrame), "MyProfile")
    }
}
