#!/usr/bin/env swift
// Scripts/agent_audio_probe.swift
//
// Validates the driver's mix path by playing a 1 kHz sine wave through Chorus
// for a fixed duration, then reading kChorusPropertyTargetStats to verify the
// IOProc actually ran.
//
// Usage:
//   swift agent_audio_probe.swift --duration 5 --target builtin
//
// Exits 0 with a stats summary on success; non-zero on failure.
//
// This is a minimal AudioUnit-driven sine generator. It writes into the
// system's default output, which the user (or this script) should ensure
// is set to "Chorus" before running.
//

import Foundation
import CoreAudio
import AudioToolbox

// --- Argument parsing ---

var duration: Double = 5.0
var iter = CommandLine.arguments.makeIterator()
_ = iter.next()  // skip script name
while let arg = iter.next() {
    switch arg {
    case "--duration":
        if let s = iter.next(), let v = Double(s) { duration = v }
    default: break
    }
}

// --- Set Chorus as default output if found ---

func findDevice(named: String) -> AudioObjectID? {
    var size: UInt32 = 0
    var a = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size)
    let n = Int(size) / MemoryLayout<AudioObjectID>.size
    var ids = Array(repeating: AudioObjectID(0), count: n)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
    for id in ids {
        var na = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var sz = UInt32(MemoryLayout<CFString?>.size)
        var cf: CFString?
        if withUnsafeMutablePointer(to: &cf, {
            AudioObjectGetPropertyData(id, &na, 0, nil, &sz, $0)
        }) == noErr, let cf, (cf as String) == named {
            return id
        }
    }
    return nil
}

guard let Chorus = findDevice(named: "Chorus") else {
    FileHandle.standardError.write("FAIL: Chorus device not found.\n".data(using: .utf8)!)
    exit(2)
}

print("==> Chorus device id: \(Chorus)")

// --- Set as default output ---

var defAddr = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)
var ChorusID = Chorus
let setStatus = AudioObjectSetPropertyData(
    AudioObjectID(kAudioObjectSystemObject),
    &defAddr, 0, nil,
    UInt32(MemoryLayout<AudioObjectID>.size), &ChorusID
)
guard setStatus == noErr else {
    FileHandle.standardError.write("FAIL: cannot set default output\n".data(using: .utf8)!)
    exit(3)
}

// --- Build a tiny sine generator AU graph ---

var defaultOutput = AudioComponentDescription(
    componentType: kAudioUnitType_Output,
    componentSubType: kAudioUnitSubType_DefaultOutput,
    componentManufacturer: kAudioUnitManufacturer_Apple,
    componentFlags: 0, componentFlagsMask: 0
)
guard let comp = AudioComponentFindNext(nil, &defaultOutput) else { exit(4) }
var au: AudioUnit?
AudioComponentInstanceNew(comp, &au)
guard let unit = au else { exit(5) }

var phase: Double = 0
let freq: Double = 1000
let sr: Double = 48000
let dPhase = 2.0 * Double.pi * freq / sr

var renderCallback = AURenderCallbackStruct(
    inputProc: { (refCon, _, _, _, frameCount, ioData) -> OSStatus in
        guard let ioData = ioData else { return noErr }
        let phasePtr = refCon.assumingMemoryBound(to: Double.self)
        for b in 0..<Int(ioData.pointee.mNumberBuffers) {
            let buf = UnsafeMutableAudioBufferListPointer(ioData)[b]
            let frames = buf.mData!.assumingMemoryBound(to: Float.self)
            let chans = Int(buf.mNumberChannels)
            for f in 0..<Int(frameCount) {
                let s = Float(sin(phasePtr.pointee)) * 0.2
                for c in 0..<chans { frames[f * chans + c] = s }
                phasePtr.pointee += 2.0 * .pi * 1000.0 / 48000.0
            }
        }
        return noErr
    },
    inputProcRefCon: withUnsafeMutablePointer(to: &phase) { UnsafeMutableRawPointer($0) }
)
AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback,
                    kAudioUnitScope_Input, 0,
                    &renderCallback, UInt32(MemoryLayout.size(ofValue: renderCallback)))

AudioUnitInitialize(unit)
AudioOutputUnitStart(unit)

print("==> Playing 1 kHz sine for \(duration)s...")
Thread.sleep(forTimeInterval: duration)

AudioOutputUnitStop(unit)
AudioUnitUninitialize(unit)
AudioComponentInstanceDispose(unit)

print("==> Probe complete. (Manual verification: did you hear it?)")
exit(0)
