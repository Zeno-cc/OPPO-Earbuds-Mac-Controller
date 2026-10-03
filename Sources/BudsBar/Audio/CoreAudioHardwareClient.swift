import CoreAudio
import Foundation

/// All HAL reads, registration and writes execute on this actor, outside MainActor.
actor CoreAudioHardwareClient: AudioHardwareClient {
    private struct Registration {
        let objectID: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }
    private let listenerQueue = DispatchQueue(label: "BudsBar.audio.properties")
    private var registrations: [Registration] = []
    private var continuation: AsyncStream<AudioHardwareEvent>.Continuation?
    private var monitoringID: UUID?
    private let system = AudioObjectID(kAudioObjectSystemObject)

    deinit {
        continuation?.finish()
        let registrations = registrations
        let queue = listenerQueue
        queue.async {
            for var registration in registrations {
                _ = AudioObjectRemovePropertyListenerBlock(registration.objectID,
                    &registration.address, queue, registration.block)
            }
        }
    }

    func startMonitoring() async throws -> AsyncStream<AudioHardwareEvent> {
        stop()
        let id = UUID()
        monitoringID = id
        let (stream, sink) = AsyncStream<AudioHardwareEvent>.makeStream(bufferingPolicy: .unbounded)
        continuation = sink
        sink.onTermination = { [weak self] _ in
            Task { await self?.stopIfCurrent(id) }
        }
        do {
            try add(system, selector: kAudioHardwarePropertyDevices, event: .devicesChanged)
            try add(system, selector: kAudioHardwarePropertyDefaultInputDevice, event: .defaultChanged(.input))
            try add(system, selector: kAudioHardwarePropertyDefaultOutputDevice, event: .defaultChanged(.output))
            try updateDeviceListeners(try deviceIDs())
        } catch {
            stop()
            throw error
        }
        return stream
    }

    func stopMonitoring() async { stop() }
    private func stopIfCurrent(_ id: UUID) { if monitoringID == id { stop() } }
    private func stop() {
        monitoringID = nil
        continuation?.finish()
        continuation = nil
        remove(registrations)
        registrations.removeAll()
    }
    private func remove(_ values: [Registration]) {
        for var value in values {
            _ = AudioObjectRemovePropertyListenerBlock(value.objectID, &value.address, listenerQueue, value.block)
        }
    }
    private func add(_ object: AudioObjectID, selector: AudioObjectPropertySelector,
                     scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     event: AudioHardwareEvent) throws {
        var property = address(selector, scope: scope)
        guard AudioObjectHasProperty(object, &property), let sink = continuation else { return }
        let block: AudioObjectPropertyListenerBlock = { _, _ in sink.yield(event) }
        try check(AudioObjectAddPropertyListenerBlock(object, &property, listenerQueue, block), "监听")
        registrations.append(Registration(objectID: object, address: property, block: block))
    }
    private func updateDeviceListeners(_ ids: [AudioObjectID]) throws {
        guard continuation != nil else { return }
        let removed = registrations.filter { $0.objectID != system && !ids.contains($0.objectID) }
        remove(removed)
        registrations.removeAll { $0.objectID != system && !ids.contains($0.objectID) }
        for id in ids where !registrations.contains(where: { $0.objectID == id }) {
            try add(id, selector: kAudioDevicePropertyDeviceIsAlive, event: .devicesChanged)
            for scope in [kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput] {
                try add(id, selector: kAudioDevicePropertyStreamConfiguration, scope: scope, event: .devicesChanged)
                try add(id, selector: kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: scope, event: .devicesChanged)
            }
        }
    }

    func snapshot() async throws -> AudioRouteSnapshot {
        let ids = try deviceIDs()
        try updateDeviceListeners(ids)
        // A disappearing device can fail its property reads while HAL's list is changing.
        // Keep its persisted UID selection untouched; omit the unavailable row this time.
        let devices = ids.compactMap { try? device($0) }
        return AudioRouteSnapshot(devices: devices,
            defaultInputUID: try currentUID(.input), defaultOutputUID: try currentUID(.output),
            inputSettable: try settable(.input), outputSettable: try settable(.output))
    }

    func writeDefault(_ direction: AudioRouteDirection, uid: String,
                      expectedCurrentUID: String?, expectedOtherUID: String?) async throws -> AudioHardwareWrite {
        try Task.checkCancellation()
        // UID translation is a fresh HAL query, never a cached AudioObjectID or name match.
        let id = try resolve(uid)
        guard id != kAudioObjectUnknown,
              let candidate = try? device(id), candidate.uid == uid,
              candidate.isAvailable(for: direction) else { throw AudioRouteError.unavailable(direction) }
        guard try settable(direction) else { throw AudioRouteError.notSettable(direction) }
        guard try currentUID(direction) == expectedCurrentUID else { throw AudioRouteError.externalChange(direction) }
        let other: AudioRouteDirection = direction == .input ? .output : .input
        guard try currentUID(other) == expectedOtherUID else { throw AudioRouteError.externalChange(other) }
        var property = address(selector(direction))
        var value = id
        let sentAt = ProcessInfo.processInfo.systemUptime
        try check(AudioObjectSetPropertyData(system, &property, 0, nil,
            UInt32(MemoryLayout<AudioObjectID>.size), &value), "设置\(direction.title)")
        return AudioHardwareWrite(sentAt: sentAt)
    }

    private func resolve(_ uid: String) throws -> AudioObjectID {
        var property = address(kAudioHardwarePropertyTranslateUIDToDevice)
        let string = uid as CFString
        var qualifier = Unmanaged.passUnretained(string)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        // HAL borrows a CFStringRef stored in the qualifier buffer, not the CF object itself.
        try withExtendedLifetime(string) {
            try withUnsafePointer(to: &qualifier) { pointer in
                try check(AudioObjectGetPropertyData(system, &property,
                    UInt32(MemoryLayout<Unmanaged<CFString>>.size), pointer, &size, &id), "解析设备")
            }
        }
        return id
    }
    private func currentUID(_ direction: AudioRouteDirection) throws -> String? {
        let id: UInt32 = try integer(system, selector: selector(direction))
        guard id != kAudioObjectUnknown else { return nil }
        return try string(id, selector: kAudioDevicePropertyDeviceUID)
    }
    private func device(_ id: AudioObjectID) throws -> AudioRouteDevice {
        AudioRouteDevice(uid: try string(id, selector: kAudioDevicePropertyDeviceUID), objectID: id,
            name: try string(id, selector: kAudioObjectPropertyName),
            isAlive: try integer(id, selector: kAudioDevicePropertyDeviceIsAlive) != 0,
            inputChannels: try channels(id, scope: kAudioObjectPropertyScopeInput),
            outputChannels: try channels(id, scope: kAudioObjectPropertyScopeOutput),
            canBeDefaultInput: try canBeDefault(id, scope: kAudioObjectPropertyScopeInput),
            canBeDefaultOutput: try canBeDefault(id, scope: kAudioObjectPropertyScopeOutput))
    }
    private func canBeDefault(_ id: AudioObjectID, scope: AudioObjectPropertyScope) throws -> Bool {
        var property = address(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: scope)
        guard AudioObjectHasProperty(id, &property) else { return false }
        return try integer(id, selector: kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: scope) != 0
    }
    private func channels(_ id: AudioObjectID, scope: AudioObjectPropertyScope) throws -> Int {
        var property = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        guard AudioObjectHasProperty(id, &property) else { return 0 }
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size), "读取方向")
        guard size > 0 else { return 0 }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        try check(AudioObjectGetPropertyData(id, &property, 0, nil, &size, buffer), "读取通道")
        let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
    private func deviceIDs() throws -> [AudioObjectID] {
        var property = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size), "枚举设备")
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        if !ids.isEmpty {
            try ids.withUnsafeMutableBytes { bytes in
                try check(AudioObjectGetPropertyData(system, &property, 0, nil, &size, bytes.baseAddress!), "枚举设备")
            }
        }
        return ids
    }
    private func string(_ id: AudioObjectID, selector: AudioObjectPropertySelector) throws -> String {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try withUnsafeMutablePointer(to: &value) { pointer in
            try check(AudioObjectGetPropertyData(id, &property, 0, nil, &size, pointer), "读取名称或标识")
        }
        guard let value else {
            throw AudioRouteError.hardware(operation: "读取名称或标识", status: kAudioHardwareUnspecifiedError)
        }
        // Name and DeviceUID both explicitly return a CFObject the caller must release.
        return value.takeRetainedValue() as String
    }
    private func integer(_ id: AudioObjectID, selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> UInt32 {
        var property = address(selector, scope: scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        try check(AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value), "读取设备属性")
        return value
    }
    private func settable(_ direction: AudioRouteDirection) throws -> Bool {
        var property = address(selector(direction))
        var value: DarwinBoolean = false
        try check(AudioObjectIsPropertySettable(system, &property, &value), "检查可设置状态")
        return value.boolValue
    }
    private func selector(_ direction: AudioRouteDirection) -> AudioObjectPropertySelector {
        direction == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
    }
    private func address(_ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private func check(_ status: OSStatus, _ operation: String) throws {
        if status != noErr { throw AudioRouteError.hardware(operation: operation, status: status) }
    }
}
