// Tests/AppTests/BluetoothMonitorTests.swift
//
// Pure-logic tests for the name + MAC cross-reference we use to map a
// Core Audio UID to a paired BT device record.

import XCTest
@testable import Chorus

final class BluetoothMonitorTests: XCTestCase {
    func testMatchesByMACStrippedOfPunctuation() {
        let rec = PairedBluetoothDevice(name: "AirPods Pro", address: "A0-B1-C2-D3-E4-F5")
        XCTAssertTrue(rec.matches(uid: "A0B1C2D3E4F5:output"))
        XCTAssertTrue(rec.matches(uid: "a0:b1:c2:d3:e4:f5:output"))
        XCTAssertTrue(rec.matches(uid: "BluetoothHeadphones-a0b1c2d3e4f5"))
    }

    func testMatchesByNameSubstring() {
        let rec = PairedBluetoothDevice(name: "AirPods Pro", address: "")
        XCTAssertTrue(rec.matches(uid: "AirPods Pro-MAC:output"))
    }

    func testMismatchReturnsFalse() {
        let rec = PairedBluetoothDevice(name: "Galaxy Buds", address: "11-22-33-44-55-66")
        XCTAssertFalse(rec.matches(uid: "SomethingElse:output"))
    }

    func testEmptyRecordDoesNotFalseMatch() {
        let rec = PairedBluetoothDevice(name: "", address: "")
        XCTAssertFalse(rec.matches(uid: "anything"))
    }
}
