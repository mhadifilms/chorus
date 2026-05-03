// Tests/AppTests/DriverBridgeTests.swift
//
// Integration tests for the app ↔ driver protocol. These require the
// ChorusAudio driver to be installed; skipped otherwise.

import XCTest
@testable import Chorus

final class DriverBridgeTests: XCTestCase {
    private var bridge: DriverBridge!

    override func setUpWithError() throws {
        bridge = DriverBridge()
        if !bridge.isDriverLoaded {
            throw XCTSkip("Driver not installed. Run Scripts/install.sh before running these tests.")
        }
    }

    func testLocateDriverReturnsTrueWhenInstalled() {
        XCTAssertTrue(bridge.isDriverLoaded)
    }

    /// Phase 4 DoD: write, read back, verify.
    func testTargetsRoundtrip() {
        let before = bridge.currentTargets()
        defer { bridge.setTargets(before.map { tuple in
            SessionTarget(uid: tuple.uid, name: tuple.uid, gain: tuple.gain,
                          isClock: false, transport: .other, sampleRate: 48_000)
        })}

        let desired = [
            SessionTarget(uid: "BuiltInSpeakerDevice", name: "BuiltIn",
                          gain: 0.75, isClock: true, transport: .builtIn,
                          sampleRate: 48_000),
        ]
        bridge.setTargets(desired)
        let echoed = bridge.currentTargets()
        XCTAssertEqual(echoed.first?.uid, desired.first?.uid)
        XCTAssertEqual(echoed.first?.gain ?? 0, desired.first?.gain ?? 0, accuracy: 0.001)
    }

    func testTopologyVersionIncrementsOnSet() {
        let before = bridge.topologyVersion()
        bridge.setTargets([])
        // Tight loop to allow coreaudiod to fire the listener.
        let deadline = Date().addingTimeInterval(2.0)
        var after = bridge.topologyVersion()
        while after == before && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            after = bridge.topologyVersion()
        }
        XCTAssertGreaterThan(after, before)
    }

    func testMasterVolumeAcceptsBounds() {
        bridge.setMasterVolume(0.5)
        bridge.setMasterVolume(0.0)
        bridge.setMasterVolume(1.0)
    }

    func testMuteToggleAcceptsBoth() {
        bridge.setMuted(true)
        bridge.setMuted(false)
    }
}
