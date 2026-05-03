// Models/Session.swift
//
// Value-semantics session model. One SessionTarget per device we've been
// asked to fan out to. Session is the struct the controller mutates; it
// reconciles to the driver by producing a `[SessionTarget]` that gets
// written into `kChorusPropertyOutputTargets`.

import Foundation

struct SessionTarget: Identifiable, Hashable {
    var id: String { uid }   // UID is stable; AudioObjectID is not.
    var uid: String
    var name: String
    var gain: Float        // 0.0 - 1.0
    var isClock: Bool
    var transport: DeviceTransport
    var sampleRate: Double
    /// True while the device is a member of the session but its underlying
    /// device is momentarily gone (e.g. AirPod out of ear). The UID stays in
    /// the session so that EC-02 can re-add without the user doing anything.
    var pendingReconnect: Bool = false
}

struct Session: Equatable {
    var isRunning: Bool = false
    var masterVolume: Float = 1.0
    var muted: Bool = false
    var targets: [SessionTarget] = []
    /// Session members by UID — the canonical list of devices the user has
    /// toggled on in the session. Distinct from `targets`, which is the
    /// reconciled-against-hardware view.
    var memberUIDs: Set<String> = []

    /// Choose the device whose clock we'll use as the session's master.
    ///
    /// Rules (simpler than they look):
    ///   1. A wired device if any is present.
    ///   2. Otherwise the first (stable-ordered) BT device.
    ///   3. Otherwise the first target in the list.
    ///   4. Empty input returns nil.
    static func chooseClock(among targets: [SessionTarget]) -> SessionTarget? {
        guard !targets.isEmpty else { return nil }
        if let wired = targets.first(where: { $0.transport.isWired }) {
            return wired
        }
        if let bt = targets.first(where: { $0.transport.isBluetooth }) {
            return bt
        }
        return targets.first
    }
}
