// Audio/DeviceMonitor.swift
//
// Enumerates Core Audio output devices and notifies listeners on hot-plug.
// Also tracks the system default output so we can save/restore around a
// session start/stop.

import CoreAudio
import Foundation
import os

@MainActor
final class DeviceMonitor: ObservableObject {
    private static let log = Logger(subsystem: "so.sync.Chorus", category: "devices")

    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var defaultOutputUID: String?

    private nonisolated(unsafe) var listenerInstalled = false
    private nonisolated(unsafe) var defaultListenerInstalled = false

    init() {
        refresh()
        installListeners()
    }

    deinit {
        // Tear down listeners on the deallocating thread. These are pure
        // Core Audio C calls, no state mutation, so they're safe from the
        // nonisolated deinit context.
        Self.tearDownListeners(
            context: Unmanaged.passUnretained(self).toOpaque(),
            devicesInstalled: listenerInstalled,
            defaultInstalled: defaultListenerInstalled)
    }

    func refresh() {
        guard !stubbedForTests else { return }
        let ids = Self.listDevices()
        var built: [AudioDevice] = []
        built.reserveCapacity(ids.count)
        for id in ids {
            guard let dev = Self.describe(deviceID: id) else { continue }
            if shouldSurface(dev) { built.append(dev) }
        }
        self.devices = built
        self.defaultOutputUID = Self.currentDefaultOutputUID()
    }

    /// Filters the raw Core Audio device list down to "real outputs a human
    /// would recognise in the room". Drops: dead devices, non-outputs,
    /// 0-channel outputs, virtual/aggregate transports, Chorus's own device.
    ///
    /// This is why the menu doesn't show BlackHole, Loom, Zoom, MS Teams,
    /// Background Music, Pro Tools Bridges, etc. — they're other apps'
    /// routing plumbing, not destinations you'd play to.
    private func shouldSurface(_ dev: AudioDevice) -> Bool {
        guard dev.isAlive else { return false }
        guard dev.isOutput else { return false }
        guard dev.outputChannels > 0 else { return false }
        if dev.transport.isVirtualOrAggregate { return false }
        if dev.isChorusVirtual { return false }
        return true
    }

    // Test seam: Lets tests avoid the live Core Audio scan and drive devices
    // deterministically.
    private var stubbedForTests = false
    func _stubForTests(initialDevices: [AudioDevice], defaultUID: String?) {
        stubbedForTests = true
        devices = initialDevices
        defaultOutputUID = defaultUID
    }

    func _setStubbedDevices(_ devs: [AudioDevice]) {
        precondition(stubbedForTests, "_setStubbedDevices is test-only")
        devices = devs
    }

    func device(withUID uid: String) -> AudioDevice? {
        devices.first { $0.uid == uid }
    }

    // MARK: - Default output save/restore

    func currentDefaultOutput() -> AudioDevice? {
        guard let uid = Self.currentDefaultOutputUID() else { return nil }
        return devices.first { $0.uid == uid }
    }

    func setDefaultOutput(uid: String) {
        guard let dev = devices.first(where: { $0.uid == uid }) else { return }
        var id = dev.id
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr, 0, nil, size, &id
        )
        if status != noErr {
            Self.log.error("setDefaultOutput failed uid=\(uid) status=\(status)")
        }
    }

    // MARK: - Hot-plug listener

    private func installListeners() {
        guard !listenerInstalled else { return }
        let refCon = Unmanaged.passUnretained(self).toOpaque()

        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devStatus = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &devAddr,
            Self.devicesListenerProc,
            refCon
        )
        listenerInstalled = (devStatus == noErr)

        var defAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defStatus = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &defAddr,
            Self.defaultOutputListenerProc,
            refCon
        )
        defaultListenerInstalled = (defStatus == noErr)
    }

    private func removeListeners() {
        Self.tearDownListeners(
            context: Unmanaged.passUnretained(self).toOpaque(),
            devicesInstalled: listenerInstalled,
            defaultInstalled: defaultListenerInstalled)
        listenerInstalled = false
        defaultListenerInstalled = false
    }

    nonisolated private static func tearDownListeners(context: UnsafeMutableRawPointer,
                                                      devicesInstalled: Bool,
                                                      defaultInstalled: Bool) {
        if devicesInstalled {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListener(
                AudioObjectID(kAudioObjectSystemObject),
                &addr, Self.devicesListenerProc, context)
        }
        if defaultInstalled {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListener(
                AudioObjectID(kAudioObjectSystemObject),
                &addr, Self.defaultOutputListenerProc, context)
        }
    }

    nonisolated(unsafe) static let devicesListenerProc: AudioObjectPropertyListenerProc = { _, _, _, ctx in
        guard let ctx else { return noErr }
        let monitor = Unmanaged<DeviceMonitor>.fromOpaque(ctx).takeUnretainedValue()
        DispatchQueue.main.async { monitor.refresh() }
        return noErr
    }

    nonisolated(unsafe) static let defaultOutputListenerProc: AudioObjectPropertyListenerProc = { _, _, _, ctx in
        guard let ctx else { return noErr }
        let monitor = Unmanaged<DeviceMonitor>.fromOpaque(ctx).takeUnretainedValue()
        DispatchQueue.main.async {
            monitor.defaultOutputUID = DeviceMonitor.currentDefaultOutputUID()
        }
        return noErr
    }

    // MARK: - Core Audio queries

    private static func listDevices() -> [AudioObjectID] {
        var size: UInt32 = 0
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func describe(deviceID id: AudioObjectID) -> AudioDevice? {
        let (isOutput, outChannels) = outputTopology(id)
        guard isOutput else { return nil }
        let uid = cfStringProperty(id, kAudioDevicePropertyDeviceUID) ?? ""
        let name = cfStringProperty(id, kAudioObjectPropertyName) ?? "Unknown"
        let manu = cfStringProperty(id, kAudioObjectPropertyManufacturer) ?? ""
        let transportRaw = uint32Property(id, kAudioDevicePropertyTransportType) ?? 0
        let rate = float64Property(id, kAudioDevicePropertyNominalSampleRate) ?? 0.0
        let alive = (uint32Property(id, kAudioDevicePropertyDeviceIsAlive) ?? 0) != 0
        return AudioDevice(
            id: id,
            uid: uid,
            name: name,
            manufacturer: manu,
            transport: DeviceTransport(coreAudioCode: transportRaw),
            nominalSampleRate: rate,
            outputChannels: outChannels,
            isAlive: alive,
            isOutput: true
        )
    }

    /// Returns (hasOutputStream, channelCount). A device with
    /// `hasOutputStream == true` but `channelCount == 0` is a placeholder
    /// with no actual playback capability (we drop those).
    private static func outputTopology(_ id: AudioObjectID) -> (Bool, Int) {
        var streamsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var streamsSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &streamsAddr, 0, nil, &streamsSize) == noErr,
              streamsSize > 0 else {
            return (false, 0)
        }

        // Sum channels across output streams via the config layout.
        var cfgAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfgSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &cfgAddr, 0, nil, &cfgSize) == noErr,
              cfgSize > 0 else {
            return (true, 0)
        }
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(cfgSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(id, &cfgAddr, 0, nil, &cfgSize, buffer) == noErr else {
            return (true, 0)
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(
            buffer.assumingMemoryBound(to: AudioBufferList.self)
        )
        var channels = 0
        for i in 0..<bufferList.count {
            channels += Int(bufferList[i].mNumberChannels)
        }
        return (true, channels)
    }

    private static func currentDefaultOutputUID() -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &devID) == noErr else {
            return nil
        }
        return cfStringProperty(devID, kAudioDevicePropertyDeviceUID)
    }

    private static func cfStringProperty(_ id: AudioObjectID,
                                         _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<CFString?>.size)
        var cf: CFString?
        let status = withUnsafeMutablePointer(to: &cf) {
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let cf else { return nil }
        return cf as String
    }

    private static func uint32Property(_ id: AudioObjectID,
                                       _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<UInt32>.size)
        var v: UInt32 = 0
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }

    private static func float64Property(_ id: AudioObjectID,
                                        _ selector: AudioObjectPropertySelector) -> Double? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<Float64>.size)
        var v: Float64 = 0
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }
}
