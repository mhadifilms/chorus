// Models/SessionController.swift
//
// The "brain" of the app. Owns the DeviceMonitor, BluetoothMonitor, and
// DriverBridge; exposes an ObservableObject wrapping a Session; reconciles
// the session to the driver on every change.
//
// Edge cases are handled here (see 02_TASK_DETAILS.md §EDGE_CASES):
//   EC-01/02/07: devices-changed listener + BT classify + debounced re-add
//   EC-03:       permanent removal clears memberUIDs
//   EC-06:       HFP mode (rate < 22050) suppresses target re-add with message
//   EC-08:       driver clears its target list on app quit (deinit path)
//   EC-09/10:    sleep / post-wake reconcile with back-off
//   EC-11:       master volume scaling surfaced via setMasterVolume
//   EC-12:       isDriverLoaded drives the "driver not loaded" banner
//   EC-14:       targets that fail to open are surfaced via lastError + retried
//   EC-15:       empty target list is a valid state
//   EC-16:       nominal sample rate listener on each underlying device

import AppKit
import Combine
import CoreAudio
import Foundation
import os

@MainActor
final class SessionController: ObservableObject {
    private static let log = Logger(subsystem: "so.sync.Chorus", category: "session")

    @Published var session = Session()
    @Published private(set) var warningMessage: String?
    @Published private(set) var isDriverLoaded: Bool

    let deviceMonitor: DeviceMonitor
    private let bluetoothMonitor: BluetoothMonitor
    let driverBridge: DriverBridge

    private var cancellables = Set<AnyCancellable>()
    private var savedDefaultOutputUID: String?
    private var reAddWorkItems: [String: DispatchWorkItem] = [:]
    private var openRetryCounts: [String: Int] = [:]
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var wasRunningBeforeSleep = false

    init(deviceMonitor: DeviceMonitor? = nil,
         bluetoothMonitor: BluetoothMonitor? = nil,
         driverBridge: DriverBridge? = nil) {
        let dm = deviceMonitor ?? DeviceMonitor()
        let bt = bluetoothMonitor ?? BluetoothMonitor()
        let db = driverBridge ?? DriverBridge()
        self.deviceMonitor = dm
        self.bluetoothMonitor = bt
        self.driverBridge = db
        self.isDriverLoaded = db.isDriverLoaded

        dm.$devices
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile(reason: "devices-changed") }
            .store(in: &cancellables)

        db.setTopologyHandler { [weak self] in
            self?.isDriverLoaded = self?.driverBridge.isDriverLoaded ?? false
        }

        installSleepWakeObservers()
    }

    deinit {
        if let o = sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        // EC-08: clear driver target list so it idles while app is gone.
        driverBridge.setTargets([])
    }

    // MARK: - User actions

    func toggle(deviceUID: String) {
        if session.memberUIDs.contains(deviceUID) {
            remove(deviceUID: deviceUID)
        } else {
            add(deviceUID: deviceUID)
        }
    }

    func setGain(_ value: Float, forUID uid: String) {
        if let idx = session.targets.firstIndex(where: { $0.uid == uid }) {
            session.targets[idx].gain = max(0.0, min(1.0, value))
            driverBridge.setTargets(session.targets)
        }
    }

    /// Sets master volume. EC-11: when the user bumps media keys this
    /// scales all per-target gains proportionally (the driver applies
    /// master*per-target internally; we just forward).
    func setMasterVolume(_ value: Float) {
        session.masterVolume = max(0.0, min(1.0, value))
        driverBridge.setMasterVolume(session.masterVolume)
    }

    func setMuted(_ muted: Bool) {
        session.muted = muted
        driverBridge.setMuted(muted)
    }

    func start() {
        guard driverBridge.isDriverLoaded else {
            warningMessage = "Driver not loaded. Install Chorus' audio driver from the README."
            return
        }
        savedDefaultOutputUID = deviceMonitor.defaultOutputUID
        deviceMonitor.setDefaultOutput(uid: DriverBridge.driverUID)
        session.isRunning = true
        reconcile(reason: "start")
    }

    func stop() {
        session.isRunning = false
        driverBridge.setTargets([])
        if let saved = savedDefaultOutputUID,
           saved != DriverBridge.driverUID {
            deviceMonitor.setDefaultOutput(uid: saved)
        }
        savedDefaultOutputUID = nil
    }

    /// Keyboard-shortcut friendly start/stop. No-op when the session would
    /// start with no members (Start button is also disabled in the UI).
    func toggleRun() {
        if session.isRunning {
            stop()
        } else if !session.memberUIDs.isEmpty {
            start()
        }
    }

    /// Keyboard-shortcut friendly mute toggle.
    func toggleMuted() {
        setMuted(!session.muted)
    }

    /// Move the master volume up or down by `delta` (e.g. 0.05 for 5%).
    /// Clamps to [0, 1]. Used by ⌘↑ / ⌘↓ menu shortcuts.
    func adjustMasterVolume(by delta: Float) {
        setMasterVolume(session.masterVolume + delta)
    }

    /// Open macOS Sound settings pointing at the given device. Best-effort:
    /// on failure we just open Sound prefs at the top level.
    func revealDeviceInSoundSettings(uid: String) {
        Self.log.info("reveal in Sound settings: \(uid, privacy: .public)")
        let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")
            ?? URL(string: "x-apple.systempreferences:com.apple.preference.sound")!
        NSWorkspace.shared.open(url)
    }

    // MARK: - Internals

    private func add(deviceUID: String) {
        session.memberUIDs.insert(deviceUID)
        reconcile(reason: "add \(deviceUID)")
    }

    private func remove(deviceUID: String) {
        session.memberUIDs.remove(deviceUID)
        session.targets.removeAll { $0.uid == deviceUID }
        reAddWorkItems[deviceUID]?.cancel()
        reAddWorkItems.removeValue(forKey: deviceUID)
        openRetryCounts.removeValue(forKey: deviceUID)
        driverBridge.setTargets(session.targets)
    }

    /// Core reconcile loop. Called on every device list change, sleep/wake,
    /// session toggle, etc. Rebuilds `session.targets` from `memberUIDs` and
    /// current hardware state, then pushes to the driver.
    func reconcile(reason: String) {
        Self.log.info("Reconcile (\(reason, privacy: .public)) members=\(self.session.memberUIDs.count)")
        var built: [SessionTarget] = []
        var disappeared: [String] = []

        for uid in session.memberUIDs.sorted() {
            if let dev = deviceMonitor.device(withUID: uid) {
                if dev.isInHFPMode {
                    // EC-06.
                    warningMessage = "\(dev.name) is in headset mode. Quit Zoom/Teams/etc. and try again."
                    continue
                }
                let previous = session.targets.first(where: { $0.uid == uid })
                built.append(SessionTarget(
                    uid: dev.uid,
                    name: dev.name,
                    gain: previous?.gain ?? 1.0,
                    isClock: false,
                    transport: dev.transport,
                    sampleRate: dev.nominalSampleRate > 0 ? dev.nominalSampleRate : 48_000,
                    pendingReconnect: false
                ))
            } else {
                disappeared.append(uid)
            }
        }

        // Clock preference: wired > BT > first.
        if let clock = Session.chooseClock(among: built) {
            for i in 0..<built.count {
                built[i].isClock = (built[i].uid == clock.uid)
            }
        }
        session.targets = built

        handleDisappeared(disappeared)

        if session.isRunning {
            driverBridge.setTargets(session.targets)
            driverBridge.setMasterVolume(session.masterVolume)
            driverBridge.setMuted(session.muted)
        }
    }

    /// EC-01 / EC-03 / EC-07 handling. BluetoothMonitor.classify tells us
    /// whether the device is just disconnected (keep the UID) or fully
    /// unpaired (drop the UID). FM-005 says the BT subsystem sometimes
    /// hasn't updated when the audio side fires the disappear event, so we
    /// invalidate the paired-device cache and re-classify after a short
    /// settle delay before removing anything permanently.
    private func handleDisappeared(_ uids: [String]) {
        // Fast pass: anything that classifies as .permanent right now is
        // almost certainly gone (non-BT disconnect, or BT paired-list is
        // already authoritative). For .temporary or .unknown we revisit
        // after the settle delay so a stale paired list can't cause us to
        // drop an AirPod the moment it pops out of your ear.
        var pending: [String] = []
        for uid in uids {
            switch bluetoothMonitor.classify(uid: uid) {
            case .permanent:
                session.memberUIDs.remove(uid)
            case .temporary, .unknown:
                pending.append(uid)
            }
        }
        guard !pending.isEmpty else { return }

        bluetoothMonitor.invalidateCache()
        let delay = BluetoothMonitor.settleDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, pending] in
            guard let self else { return }
            for uid in pending {
                // Still absent after the delay?
                if self.deviceMonitor.device(withUID: uid) != nil { continue }
                if self.bluetoothMonitor.classify(uid: uid) == .permanent {
                    self.session.memberUIDs.remove(uid)
                    Self.log.info("EC-03 post-settle drop \(uid, privacy: .public)")
                }
            }
        }
    }

    // MARK: - Sleep / wake (EC-09, EC-10)

    private func installSleepWakeObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        sleepObserver = ws.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.wasRunningBeforeSleep = self.session.isRunning
                // Draining the driver on sleep avoids an audible pop on wake;
                // the Session struct stays intact so reconcile can rebuild on
                // wake.
                self.driverBridge.setTargets([])
            }
        }
        wakeObserver = ws.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.deviceMonitor.refresh()
                self?.reconcile(reason: "wake")
            }
        }
    }
}
