#!/usr/bin/env swift
// Scripts/agent_get_device_uid.swift
//
// Usage: swift agent_get_device_uid.swift "Chorus"
//
// Prints the Core Audio device UID for the named output device, or "" if
// not found. Exits non-zero if no match.
//

import Foundation
import CoreAudio

guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write("usage: agent_get_device_uid.swift <name>\n".data(using: .utf8)!)
    exit(2)
}
let target = CommandLine.arguments[1]

func cfStringProp(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var addr = AudioObjectPropertyAddress(
        mSelector: sel,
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

var size: UInt32 = 0
var addr = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDevices,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)
guard AudioObjectGetPropertyDataSize(
    AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size
) == noErr else { exit(3) }

let count = Int(size) / MemoryLayout<AudioObjectID>.size
var ids = Array(repeating: AudioObjectID(0), count: count)
guard AudioObjectGetPropertyData(
    AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids
) == noErr else { exit(3) }

for id in ids {
    guard let name = cfStringProp(id, kAudioObjectPropertyName) else { continue }
    if name == target {
        if let uid = cfStringProp(id, kAudioDevicePropertyDeviceUID) {
            print(uid)
            exit(0)
        }
    }
}
exit(1)
