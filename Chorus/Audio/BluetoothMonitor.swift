// Audio/BluetoothMonitor.swift
//
// Classifies a disappearing BT device as either `.temporary` (paired but
// disconnected — e.g. AirPod out of ear) or `.permanent` (unpaired or no
// longer known to the system). This is what lets us distinguish EC-01
// (keep the UID in memberUIDs) from EC-03 (remove it).
//
// Chorus-002 / FM-011:
//   IOBluetooth.pairedDevices() is the only public API that surfaces
//   paired-but-disconnected state for classic Bluetooth audio devices.
//   CoreBluetooth only exposes currently-connected LE peripherals.
//   pairedDevices() has been deprecated since macOS 14 with no replacement
//   announced. We access it via Objective-C runtime dispatch to bypass the
//   compile-time deprecation check (kept on everywhere else via
//   SWIFT_TREAT_WARNINGS_AS_ERRORS). The ObjC-runtime path is not a hack
//   around a broken thing — it is the stable ABI of a still-working API.
//
// Cross-reference strategy:
//   Core Audio device UIDs on BT devices vary across macOS versions
//   ("<MAC>:output", "BluetoothHeadphones-<MAC>", etc.), so we match
//   paired device records against the UID via *both* name substring and
//   MAC-address substring. A single match is sufficient.
//
// Caching:
//   The paired-device query is cached for 2 seconds. During a disconnect
//   storm (sleep/wake, app reconcile loop) this keeps ObjC-runtime send
//   count bounded without hurting correctness — paired state doesn't change
//   faster than that in practice.

import Foundation
import os

enum BluetoothPresence: Equatable {
    case temporary
    case permanent
    case unknown
}

class BluetoothMonitor {
    private static let log = Logger(subsystem: "so.sync.Chorus", category: "bt")

    /// Minimum gap between ObjC-runtime queries of `IOBluetoothDevice.pairedDevices`.
    static let cacheTTL: TimeInterval = 2.0

    /// FM-005 recommended debounce. Callers that classify immediately after
    /// a Core Audio device-disappear event should wait this long before
    /// asking; otherwise the BT subsystem may not yet have updated.
    static let settleDelay: TimeInterval = 0.25

    private var cacheTimestamp: Date = .distantPast
    private var cachedPairedRecords: [PairedBluetoothDevice] = []

    init() {}

    /// Disambiguation for disappeared devices. Returns:
    ///   * `.temporary` — still paired, just not audio-connected right now.
    ///   * `.permanent` — not paired at all (user unpaired; or never BT).
    ///   * `.unknown` — we couldn't read the paired list at all (framework
    ///     unavailable on this OS, etc.). Callers should treat as
    ///     conservatively non-removing.
    func classify(uid: String) -> BluetoothPresence {
        let paired = pairedDeviceRecords()
        if paired.isEmpty { return .unknown }
        for record in paired {
            if record.matches(uid: uid) { return .temporary }
        }
        return .permanent
    }

    /// Public for tests and for the few places that want raw paired state.
    func pairedDeviceRecords() -> [PairedBluetoothDevice] {
        let now = Date()
        if now.timeIntervalSince(cacheTimestamp) < Self.cacheTTL {
            return cachedPairedRecords
        }
        cachedPairedRecords = Self.queryPairedDevices()
        cacheTimestamp = now
        return cachedPairedRecords
    }

    /// Invalidate the paired-device cache. Called by callers that have
    /// just observed a BT state change and want the next classify to re-read.
    func invalidateCache() {
        cacheTimestamp = .distantPast
    }

    // MARK: - Private

    private static func queryPairedDevices() -> [PairedBluetoothDevice] {
        guard let cls = NSClassFromString("IOBluetoothDevice") else { return [] }
        let sel = NSSelectorFromString("pairedDevices")
        guard let clsObj = cls as AnyObject as? NSObjectProtocol,
              clsObj.responds(to: sel) else { return [] }
        let unmanaged = clsObj.perform(sel)
        guard let raw = unmanaged?.takeUnretainedValue() as? [AnyObject] else { return [] }

        let nameSel = NSSelectorFromString("nameOrAddress")
        let addrSel = NSSelectorFromString("addressString")
        var records: [PairedBluetoothDevice] = []
        records.reserveCapacity(raw.count)
        for dev in raw {
            let name = (dev.responds?(to: nameSel) == true)
                ? (dev.perform(nameSel)?.takeUnretainedValue() as? String ?? "")
                : ""
            let address = (dev.responds?(to: addrSel) == true)
                ? (dev.perform(addrSel)?.takeUnretainedValue() as? String ?? "")
                : ""
            if name.isEmpty && address.isEmpty { continue }
            records.append(PairedBluetoothDevice(name: name, address: address))
        }
        return records
    }
}

/// One entry from the paired-device list. Name and address are both
/// present when reachable; either may be empty if IOBluetooth could not
/// provide it.
struct PairedBluetoothDevice: Equatable {
    let name: String
    let address: String

    /// Returns true if this paired record is plausibly the same device as
    /// the given Core Audio UID. We match on the MAC address first (stable,
    /// unambiguous) and fall back to name substring.
    func matches(uid: String) -> Bool {
        if !address.isEmpty {
            let normalisedAddr = address
                .replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: "-", with: "")
                .lowercased()
            let normalisedUID = uid
                .replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: "-", with: "")
                .lowercased()
            if !normalisedAddr.isEmpty,
               normalisedUID.contains(normalisedAddr) { return true }
        }
        if !name.isEmpty,
           uid.localizedCaseInsensitiveContains(name) { return true }
        return false
    }
}
