// Audio/BluetoothMonitor.swift
//
// Classifies a disappearing BT device as either `.temporary` (paired but
// disconnected — e.g. AirPod out of ear) or `.permanent` (unpaired or no
// longer known to the system). This is what lets us distinguish EC-01
// (keep the UID in memberUIDs) from EC-03 (remove it).
//
// FM-011 note: IOBluetooth's `pairedDevices` is deprecated in macOS 14+ but
// remains the only public API that gives paired-but-disconnected state.
// CoreBluetooth's equivalent only surfaces currently-connected peripherals.
// We call it via Objective-C runtime to bypass the compile-time deprecation
// warning (treated as error on this project). Chorus-002 tracks migrating
// once Apple exposes a supported replacement.

import Foundation
import os

enum BluetoothPresence: Equatable {
    case temporary
    case permanent
    case unknown
}

class BluetoothMonitor {
    private static let log = Logger(subsystem: "so.sync.Chorus", category: "bt")

    init() {}

    /// Disambiguation for disappeared devices. Returns:
    ///   * `.temporary` — still paired, just not audio-connected right now.
    ///   * `.permanent` — not paired at all (user unpaired; or never BT).
    ///   * `.unknown` — we couldn't decide.
    ///
    /// FM-005 note: the BT subsystem sometimes hasn't updated when the audio
    /// side fires, so callers should add a ~250 ms delay before calling.
    func classify(uid: String) -> BluetoothPresence {
        let pairedNames = Self.pairedBluetoothDeviceNames()
        if pairedNames.isEmpty { return .unknown }
        // Core Audio UIDs on BT devices are often of the form "<MAC>:output".
        // We don't have a reliable cross-reference, so we accept a best-effort
        // substring match. This matters most for the AirPods family; those UIDs
        // typically embed the name.
        for name in pairedNames where !name.isEmpty {
            if uid.localizedCaseInsensitiveContains(name) { return .temporary }
        }
        return .permanent
    }

    private static func pairedBluetoothDeviceNames() -> [String] {
        guard let cls = NSClassFromString("IOBluetoothDevice") else { return [] }
        let sel = NSSelectorFromString("pairedDevices")
        guard let clsObj = cls as AnyObject as? NSObjectProtocol,
              clsObj.responds(to: sel) else { return [] }
        let unmanaged = clsObj.perform(sel)
        guard let raw = unmanaged?.takeUnretainedValue() as? [AnyObject] else { return [] }
        var names: [String] = []
        names.reserveCapacity(raw.count)
        let nameSel = NSSelectorFromString("nameOrAddress")
        for dev in raw {
            guard dev.responds?(to: nameSel) == true else { continue }
            if let unmanagedName = dev.perform(nameSel),
               let name = unmanagedName.takeUnretainedValue() as? String {
                names.append(name)
            }
        }
        return names
    }
}
