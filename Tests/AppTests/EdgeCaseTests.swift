// Tests/AppTests/EdgeCaseTests.swift
//
// Per-EC tests from 02_TASK_DETAILS.md §EDGE_CASES. Some EC rows are exercised
// by DriverTests (EC-04 drift, EC-05 rate conversion via RingBuffer) or by
// DriverBridgeTests (EC-15, EC-12); this file covers the session-layer rows
// that are purely model-level logic.
//
// Hardware-gated rows (EC-09 sleep/wake, EC-11 media keys) are excluded; they
// live in Tests/manual_signoff.md.

import XCTest
@testable import Chorus

final class MockBluetoothMonitor: BluetoothMonitor {
    var result: BluetoothPresence = .unknown
    override func classify(uid: String) -> BluetoothPresence { return result }
    override func pairedDeviceRecords() -> [PairedBluetoothDevice] { [] }
}

@MainActor
final class EdgeCaseTests: XCTestCase {

    private let airPodsUID = "AirPodsPro_MAC:output"
    private let builtInUID = "BuiltInSpeakerDevice"

    private func device(_ uid: String,
                        name: String = "AirPods Pro",
                        transport: DeviceTransport = .bluetooth,
                        rate: Double = 48_000) -> AudioDevice {
        AudioDevice(id: 99,
                    uid: uid,
                    name: name,
                    manufacturer: "Apple",
                    transport: transport,
                    nominalSampleRate: rate,
                    outputChannels: 2,
                    isAlive: true,
                    isOutput: true)
    }

    private func makeController(devices: [AudioDevice],
                                presence: BluetoothPresence = .unknown)
        -> (SessionController, DeviceMonitor, MockBluetoothMonitor)
    {
        let dm = DeviceMonitor()
        dm._stubForTests(initialDevices: devices, defaultUID: nil)
        let bt = MockBluetoothMonitor()
        bt.result = presence
        let ctrl = SessionController(deviceMonitor: dm, bluetoothMonitor: bt,
                                     driverBridge: DriverBridge())
        return (ctrl, dm, bt)
    }

    // EC-01: AirPod removed from ear (temporary) keeps UID in memberUIDs.
    func testEC01_TemporaryDisappearanceKeepsUID() {
        let dev = device(airPodsUID)
        let (ctrl, dm, _) = makeController(devices: [dev], presence: .temporary)
        ctrl.toggle(deviceUID: airPodsUID)
        XCTAssertTrue(ctrl.session.memberUIDs.contains(airPodsUID))

        dm._setStubbedDevices([])
        ctrl.reconcile(reason: "test-remove")

        XCTAssertTrue(ctrl.session.memberUIDs.contains(airPodsUID),
                      "temporary disconnect should keep UID in memberUIDs")
        XCTAssertFalse(ctrl.session.targets.contains(where: { $0.uid == self.airPodsUID }),
                       "target row should be dropped while underlying device absent")
    }

    // EC-03: unpaired BT device (permanent) is removed from memberUIDs.
    func testEC03_PermanentDisappearanceDropsUID() {
        let dev = device(airPodsUID)
        let (ctrl, dm, _) = makeController(devices: [dev], presence: .permanent)
        ctrl.toggle(deviceUID: airPodsUID)
        dm._setStubbedDevices([])
        ctrl.reconcile(reason: "test-unpair")
        XCTAssertFalse(ctrl.session.memberUIDs.contains(airPodsUID))
    }

    // EC-06: HFP / SCO mode. Rate < 22050 refuses add and surfaces a warning.
    func testEC06_HFPRefusesTargetWithWarning() {
        let low = device(airPodsUID, rate: 16_000)
        let (ctrl, _, _) = makeController(devices: [low])
        ctrl.toggle(deviceUID: airPodsUID)
        ctrl.reconcile(reason: "test-hfp")
        XCTAssertFalse(ctrl.session.targets.contains(where: { $0.uid == self.airPodsUID }))
        XCTAssertNotNil(ctrl.warningMessage)
    }

    // EC-07: wired device unplugged. No paired record (permanent), so drops.
    func testEC07_WiredDeviceUnpluggedDropped() {
        let dev = device(builtInUID, name: "USB DAC", transport: .usb)
        let (ctrl, dm, _) = makeController(devices: [dev], presence: .permanent)
        ctrl.toggle(deviceUID: builtInUID)
        dm._setStubbedDevices([])
        ctrl.reconcile(reason: "test-unplug")
        XCTAssertFalse(ctrl.session.memberUIDs.contains(builtInUID))
    }

    // EC-15: empty target list is a valid state.
    func testEC15_EmptyTargetsIsValid() {
        let (ctrl, _, _) = makeController(devices: [])
        ctrl.reconcile(reason: "test-empty")
        XCTAssertTrue(ctrl.session.targets.isEmpty)
    }

    // Clock selection across mixed transports (covers multi-device UX path).
    func testClockPrefersWiredOverBT() {
        let built = device(builtInUID, name: "Built-in", transport: .builtIn)
        let pods = device(airPodsUID, name: "AirPods", transport: .bluetooth)
        let (ctrl, _, _) = makeController(devices: [built, pods])
        ctrl.toggle(deviceUID: airPodsUID)
        ctrl.toggle(deviceUID: builtInUID)
        ctrl.reconcile(reason: "test-clock")
        XCTAssertEqual(ctrl.session.targets.first(where: { $0.isClock })?.uid, builtInUID)
    }
}
