// Audio/DriverBridge.swift
//
// Talks to the Chorus virtual device via its custom Core Audio properties
// (§PROPERTY_PROTOCOL). The driver is located once at init by translating our
// UID constant into an AudioObjectID.

import CoreAudio
import Foundation
import os

final class DriverBridge {
    private static let log = Logger(subsystem: "so.sync.Chorus", category: "bridge")

    static let driverUID = "ChorusVirtualDevice_v1"

    private(set) var virtualDeviceID: AudioObjectID = kAudioObjectUnknown
    private var topologyListenerInstalled = false
    private var topologyHandler: (() -> Void)?

    init() {
        locateDriver()
    }

    deinit {
        removeTopologyListener()
    }

    /// True when the driver is installed and discoverable.
    var isDriverLoaded: Bool { virtualDeviceID != kAudioObjectUnknown }

    @discardableResult
    func locateDriver() -> Bool {
        virtualDeviceID = Self.findDevice(uid: Self.driverUID)
        return virtualDeviceID != kAudioObjectUnknown
    }

    // MARK: - Writes

    func setTargets(_ targets: [SessionTarget]) {
        guard virtualDeviceID != kAudioObjectUnknown else { return }
        let arr = Self.makeTargetsArray(targets)
        defer { /* CFArray released by HAL bridge once we hand it over */ }
        var addr = address(for: kChorusPropertyOutputTargets)
        var cfArr: CFArray = arr
        let size = UInt32(MemoryLayout<CFArray>.size)
        let status = withUnsafePointer(to: &cfArr) { ptr -> OSStatus in
            AudioObjectSetPropertyData(virtualDeviceID, &addr, 0, nil, size, ptr)
        }
        if status != noErr {
            Self.log.error("setTargets failed status=\(status)")
        }
    }

    func setMasterVolume(_ v: Float) {
        guard virtualDeviceID != kAudioObjectUnknown else { return }
        var addr = address(for: kChorusPropertyMasterVolume)
        var value: Float32 = v
        _ = AudioObjectSetPropertyData(virtualDeviceID, &addr, 0, nil,
                                       UInt32(MemoryLayout<Float32>.size), &value)
    }

    func setMuted(_ muted: Bool) {
        guard virtualDeviceID != kAudioObjectUnknown else { return }
        var addr = address(for: kChorusPropertyMuteAll)
        var value: UInt32 = muted ? 1 : 0
        _ = AudioObjectSetPropertyData(virtualDeviceID, &addr, 0, nil,
                                       UInt32(MemoryLayout<UInt32>.size), &value)
    }

    // MARK: - Reads

    func topologyVersion() -> UInt32 {
        guard virtualDeviceID != kAudioObjectUnknown else { return 0 }
        var addr = address(for: kChorusPropertyTopologyVersion)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(virtualDeviceID, &addr, 0, nil, &size, &value)
        return value
    }

    func currentTargets() -> [(uid: String, gain: Float)] {
        guard virtualDeviceID != kAudioObjectUnknown else { return [] }
        var addr = address(for: kChorusPropertyOutputTargets)
        var cfArr: CFArray?
        var size = UInt32(MemoryLayout<CFArray?>.size)
        let status = withUnsafeMutablePointer(to: &cfArr) {
            AudioObjectGetPropertyData(virtualDeviceID, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let arr = cfArr else { return [] }
        let count = CFArrayGetCount(arr)
        var out: [(uid: String, gain: Float)] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            guard let dict = CFArrayGetValueAtIndex(arr, i) else { continue }
            let d = Unmanaged<CFDictionary>.fromOpaque(dict).takeUnretainedValue()
            guard let uid = (d as NSDictionary)["uid"] as? String else { continue }
            let gain = ((d as NSDictionary)["gain"] as? NSNumber)?.floatValue ?? 1.0
            out.append((uid: uid, gain: gain))
        }
        return out
    }

    // MARK: - Topology listener

    func setTopologyHandler(_ handler: @escaping () -> Void) {
        topologyHandler = handler
        installTopologyListener()
    }

    private func installTopologyListener() {
        guard virtualDeviceID != kAudioObjectUnknown, !topologyListenerInstalled else { return }
        var addr = address(for: kChorusPropertyTopologyVersion)
        let refCon = Unmanaged.passUnretained(self).toOpaque()
        let status = AudioObjectAddPropertyListener(
            virtualDeviceID, &addr, Self.topologyListenerProc, refCon)
        topologyListenerInstalled = (status == noErr)
    }

    private func removeTopologyListener() {
        guard topologyListenerInstalled else { return }
        var addr = address(for: kChorusPropertyTopologyVersion)
        let refCon = Unmanaged.passUnretained(self).toOpaque()
        _ = AudioObjectRemovePropertyListener(
            virtualDeviceID, &addr, Self.topologyListenerProc, refCon)
        topologyListenerInstalled = false
    }

    private static let topologyListenerProc: AudioObjectPropertyListenerProc = { _, _, _, ctx in
        guard let ctx else { return noErr }
        let bridge = Unmanaged<DriverBridge>.fromOpaque(ctx).takeUnretainedValue()
        DispatchQueue.main.async { bridge.topologyHandler?() }
        return noErr
    }

    // MARK: - Helpers

    private func address(for selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func findDevice(uid: String) -> AudioObjectID {
        var cfUID: CFString? = uid as CFString
        var devID = AudioObjectID(kAudioObjectUnknown)
        var trans = AudioValueTranslation(
            mInputData: withUnsafeMutablePointer(to: &cfUID) { UnsafeMutableRawPointer($0) },
            mInputDataSize: UInt32(MemoryLayout<CFString?>.size),
            mOutputData: withUnsafeMutablePointer(to: &devID) { UnsafeMutableRawPointer($0) },
            mOutputDataSize: UInt32(MemoryLayout<AudioObjectID>.size)
        )
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDeviceForUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
        _ = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &trans)
        return devID
    }

    static func makeTargetsArray(_ targets: [SessionTarget]) -> CFArray {
        let items: [[String: Any]] = targets.map { t in
            [
                "uid": t.uid,
                "gain": NSNumber(value: t.gain),
                "isClock": NSNumber(value: t.isClock),
                "format": [
                    "sampleRate": NSNumber(value: t.sampleRate),
                    "channels": NSNumber(value: 2),
                ] as [String: Any],
            ]
        }
        return items as CFArray
    }
}
