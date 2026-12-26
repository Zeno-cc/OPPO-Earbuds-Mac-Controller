public struct OPOPacketEncoder {
    public private(set) var sequence: UInt8 = 0

    public init() {}

    public mutating func encodeHello() -> [UInt8] {
        BudsProtocol.makeFrame(
            0x00, 0x00,
            BudsProtocol.Category.system.rawValue,
            BudsProtocol.Subcommand.hello.rawValue,
            sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetNoiseMode(
        _ mode: NoiseMode,
        level: ANCLevel? = nil,
        profile: BudsProtocol.Profile
    ) -> [UInt8]? {
        guard let value = profile.commandValue(for: mode, level: level) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00,
            BudsProtocol.Category.status.rawValue,
            BudsProtocol.Subcommand.setNoiseMode.rawValue,
            sequence: nextSequence(), payload: [0x01, 0x01, value])
    }

    public mutating func encodeEventSubscription() -> [UInt8] {
        // Subscribe to status push events: 01=battery, 02=placement, 03=noiseMode, 04=fitTest.
        BudsProtocol.makeFrame(
            0x00, 0x00, 0x05, 0x02,
            sequence: nextSequence(), payload: [0x04, 0x01, 0x02, 0x03, 0x04])
    }

    public mutating func encodeNoiseModeQuery(profile: BudsProtocol.Profile) -> [UInt8]? {
        guard profile.capabilities.contains(.noiseControl) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x0c, 0x01,
            sequence: nextSequence(), payload: [0x01, 0x01])
    }

    public mutating func encodeSetAdaptiveANC(_ level: AdaptiveANCLevel) -> [UInt8] {
        let mask = level.rawValue
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x04, 0x04,
            sequence: nextSequence(),
            payload: [0x01, 0x01, UInt8(mask & 0xff), UInt8(mask >> 8)])
    }

    public mutating func encodeNoiseCycleQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x0c, 0x01, sequence: nextSequence(), payload: [0x02, 0x03])
    }

    public mutating func encodeSetNoiseCycle(_ mask: NoiseCycleMask, side: UInt8) -> [UInt8] {
        let raw = mask.rawValue
        return BudsProtocol.makeFrame(
            0, 0, 0x04, 0x04,
            sequence: nextSequence(),
            payload: [0x02, side, UInt8(raw & 0xff), UInt8(raw >> 8)])
    }

    public mutating func encodeSpatialAudioQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x2a, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetSpatialAudio(_ mode: SpatialAudioMode) -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x22, 0x04, sequence: nextSequence(), payload: [mode.rawValue])
    }

    public mutating func encodeBassWaveQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x24, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetBassWave(_ state: BassWaveState) -> [UInt8] {
        BudsProtocol.makeFrame(
            0, 0, 0x1b, 0x04,
            sequence: nextSequence(),
            payload: [
                UInt8(bitPattern: state.min),
                UInt8(bitPattern: state.max),
                UInt8(bitPattern: state.current),
            ])
    }

    public mutating func encodeGameSoundQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x2b, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetGameSound(enabled: Bool) -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x23, 0x04, sequence: nextSequence(), payload: [enabled ? 0x03 : 0x00, 0x01])
    }

    public mutating func encodePromptVolumeQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x30, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetPromptVolume(_ volume: Int) -> [UInt8] {
        let clamped = UInt8(min(max(volume, 1), 10))
        return BudsProtocol.makeFrame(0, 0, 0x27, 0x04, sequence: nextSequence(), payload: [clamped])
    }

    public mutating func encodeCodecQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x14, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeWearStateQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x09, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeFeatureFlagsQuery(_ flags: [X4FeatureFlag]) -> [UInt8] {
        BudsProtocol.makeFrame(
            0, 0, 0x0d, 0x01,
            sequence: nextSequence(),
            payload: [UInt8(flags.count)] + flags.map(\.rawValue))
    }

    public mutating func encodeSetFeatureFlag(_ flag: X4FeatureFlag, enabled: Bool) -> [UInt8] {
        BudsProtocol.makeFrame(
            0, 0, 0x03, 0x04,
            sequence: nextSequence(),
            payload: [flag.rawValue, enabled ? 0x01 : 0x00])
    }

    public mutating func encodeFindEarbuds(enabled: Bool) -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x00, 0x04, sequence: nextSequence(), payload: [enabled ? 0x01 : 0x00])
    }

    public mutating func encodeFitTest(enabled: Bool) -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x05, 0x04, sequence: nextSequence(), payload: [enabled ? 0x01 : 0x00])
    }

    public mutating func encodeSpineCalibrationStatusQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x29, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSpineCalibration(start: Bool) -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x0d, 0x04, sequence: nextSequence(), payload: [0x06, start ? 0x01 : 0x00])
    }

    public mutating func encodeSpineHistoryQuery(startUnix: UInt32, endUnix: UInt32 = 0) -> [UInt8] {
        let payload: [UInt8] = [
            UInt8(startUnix & 0xff), UInt8((startUnix >> 8) & 0xff),
            UInt8((startUnix >> 16) & 0xff), UInt8((startUnix >> 24) & 0xff),
            UInt8(endUnix & 0xff), UInt8((endUnix >> 8) & 0xff),
            UInt8((endUnix >> 16) & 0xff), UInt8((endUnix >> 24) & 0xff),
        ]
        return BudsProtocol.makeFrame(0, 0, 0x26, 0x01, sequence: nextSequence(), payload: payload)
    }

    public mutating func encodeTouchControlsQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x08, 0x01, sequence: nextSequence(), payload: [0x02, 0x03, 0x01])
    }

    public mutating func encodeSetTouchGesture(_ gesture: X4TouchGesture) -> [UInt8] {
        BudsProtocol.makeFrame(
            0, 0, 0x01, 0x04,
            sequence: nextSequence(),
            payload: [0x01, gesture.side, gesture.button, gesture.action, gesture.function])
    }

    public mutating func encodeConnectedDevicesQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x12, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeMultiConnectOperation(_ op: X4MultiConnectOp, addressDisplay: [UInt8]) -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x29, 0x04, sequence: nextSequence(), payload: [op.rawValue] + addressDisplay.prefix(6))
    }

    public mutating func encodeGoldenSoundQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x15, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetX4Equalizer(_ preset: X4EQPreset) -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x06, 0x04, sequence: nextSequence(), payload: [preset.rawValue])
    }

    public mutating func encodeBatteryQuery(profile: BudsProtocol.Profile) -> [UInt8]? {
        guard profile.capabilities.contains(.activeBatteryQuery) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x06, 0x01,
            sequence: nextSequence(), payload: [])
    }

    public mutating func encodeDeviceInformationQuery(
        profile: BudsProtocol.Profile
    ) -> [UInt8]? {
        guard profile.capabilities.contains(.deviceInformation) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x05, 0x01,
            sequence: nextSequence(), payload: [])
    }

    public mutating func encodeEqualizerQuery(
        profile: BudsProtocol.Profile
    ) -> [UInt8]? {
        guard profile.capabilities.contains(.equalizer) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x0f, 0x01,
            sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetEqualizer(
        _ preset: EQPreset,
        profile: BudsProtocol.Profile
    ) -> [UInt8]? {
        guard profile.capabilities.contains(.equalizer) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x06, 0x04,
            sequence: nextSequence(), payload: [preset.rawValue])
    }

    public mutating func encodeGameModeQuery(
        profile: BudsProtocol.Profile
    ) -> [UInt8]? {
        guard profile.capabilities.contains(.gameMode) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x0d, 0x01,
            sequence: nextSequence(), payload: [0x01, BudsProtocol.gameModeFeatureID])
    }

    public mutating func encodeSetGameMode(
        _ enabled: Bool,
        profile: BudsProtocol.Profile
    ) -> [UInt8]? {
        guard profile.capabilities.contains(.gameMode) else { return nil }
        return BudsProtocol.makeFrame(
            0x00, 0x00, 0x03, 0x04,
            sequence: nextSequence(),
            payload: [BudsProtocol.gameModeFeatureID, enabled ? 0x01 : 0x00])
    }

    private mutating func nextSequence() -> UInt8 {
        sequence &+= 1
        return sequence
    }

    public mutating func encodeCustomEqualizerQuery() -> [UInt8] {
        BudsProtocol.makeFrame(0, 0, 0x22, 0x01, sequence: nextSequence(), payload: [])
    }

    public mutating func encodeSetCustomEqualizer(_ curve: CustomEqualizer, action: CustomEQAction = .update) -> [UInt8]? {
        guard let payload = curve.payload(for: action) else { return nil }
        return BudsProtocol.makeFrame(0, 0, 0x18, 0x04, sequence: nextSequence(), payload: payload)
    }
}
