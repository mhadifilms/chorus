// Models/AudioDevice.swift
//
// Value type describing one discoverable output device. DeviceMonitor builds
// these; Session and DeviceRow consume them.

import CoreAudio
import Foundation

enum DeviceTransport {
    case builtIn
    case usb
    case bluetooth
    case bluetoothLE
    case displayPort
    case hdmi
    case airPlay
    case virtual
    case aggregate
    case other

    init(coreAudioCode: UInt32) {
        switch coreAudioCode {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeBluetooth: self = .bluetooth
        case kAudioDeviceTransportTypeBluetoothLE: self = .bluetoothLE
        case kAudioDeviceTransportTypeDisplayPort: self = .displayPort
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypeAggregate: self = .aggregate
        default: self = .other
        }
    }

    var isWired: Bool {
        switch self {
        case .builtIn, .usb, .displayPort, .hdmi: return true
        default: return false
        }
    }

    var isBluetooth: Bool {
        switch self {
        case .bluetooth, .bluetoothLE: return true
        default: return false
        }
    }

    /// True for devices that aren't "physical outputs a human would recognise
    /// in the room" — virtual routers (BlackHole, Loom, Zoom, Background
    /// Music, MS Teams), aggregate devices (Multi-Output, Pro Tools
    /// Aggregate), or unknown-transport internal plumbing.
    ///
    /// Chorus is a "send audio to speakers/headphones" app — surfacing these
    /// clutter devices next to real outputs just makes the list unreadable.
    var isVirtualOrAggregate: Bool {
        switch self {
        case .virtual, .aggregate: return true
        default: return false
        }
    }
}

struct AudioDevice: Identifiable, Hashable {
    var id: AudioObjectID
    var uid: String
    var name: String
    var manufacturer: String
    var transport: DeviceTransport
    var nominalSampleRate: Double
    var outputChannels: Int
    var isAlive: Bool
    var isOutput: Bool

    var isChorusVirtual: Bool { uid == "ChorusVirtualDevice_v1" }

    /// §AIRPOD_DETECTION.
    ///
    /// We match by name *and* transport. Apple's BT vendor IDs are shared with
    /// non-AirPods Apple devices, which is why we don't rely on VID/PID.
    var isAirPodsFamily: Bool {
        guard transport.isBluetooth else { return false }
        let lname = name.lowercased()
        return lname.contains("airpod") ||
            lname.contains("beats") ||
            lname.contains("powerbeats")
    }

    /// §HFP_DETECTION. Below 22050 Hz indicates HFP/SCO mode (phone-call
    /// quality) — a device's audio side is being shared with mic capture by
    /// some other app.
    var isInHFPMode: Bool {
        nominalSampleRate > 0 && nominalSampleRate < 22050
    }
}
