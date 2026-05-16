#!/usr/bin/env swift
// Scripts/agent_property_roundtrip.swift
//
// Manual driver property roundtrip helper. Requires the Chorus driver to be installed.
// Reads kChorusPropertyTopologyVersion, writes a minimal target list,
// reads again, and prints "topology before set: N, after set: M".

import CoreAudio
import Foundation

let kOutputTargets: AudioObjectPropertySelector = AudioObjectPropertySelector(0x6C627467) // 'lbtg'
let kTopologyVer: AudioObjectPropertySelector = AudioObjectPropertySelector(0x6C627476)  // 'lbtv'

func findDevice(uid: String) -> AudioObjectID {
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

let chorusID = findDevice(uid: "ChorusVirtualDevice_v1")
guard chorusID != kAudioObjectUnknown else {
    FileHandle.standardError.write("FAIL: Chorus driver not installed.\n".data(using: .utf8)!)
    exit(2)
}

func topologyVersion() -> UInt32 {
    var addr = AudioObjectPropertyAddress(
        mSelector: kTopologyVer,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var v: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(chorusID, &addr, 0, nil, &size, &v)
    return v
}

let before = topologyVersion()
print("topology before set: \(before)")

let empty: CFArray = [] as CFArray
var addr = AudioObjectPropertyAddress(
    mSelector: kOutputTargets,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)
var cfArr = empty
let size = UInt32(MemoryLayout<CFArray>.size)
let status = withUnsafePointer(to: &cfArr) { ptr in
    AudioObjectSetPropertyData(chorusID, &addr, 0, nil, size, ptr)
}
if status != noErr {
    FileHandle.standardError.write("FAIL: set property returned \(status)\n".data(using: .utf8)!)
    exit(3)
}

Thread.sleep(forTimeInterval: 0.2)
let after = topologyVersion()
print("after set: \(after)")

if after <= before {
    FileHandle.standardError.write("FAIL: topology did not advance\n".data(using: .utf8)!)
    exit(4)
}
exit(0)
