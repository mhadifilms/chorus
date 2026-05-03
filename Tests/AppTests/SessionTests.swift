// Tests/AppTests/SessionTests.swift
//
// Pure-model tests for Session.chooseClock and session mutation semantics.

import XCTest
@testable import Chorus

final class SessionTests: XCTestCase {
    private func target(_ name: String, transport: DeviceTransport, rate: Double = 48_000) -> SessionTarget {
        SessionTarget(
            uid: "uid-\(name)",
            name: name,
            gain: 1.0,
            isClock: false,
            transport: transport,
            sampleRate: rate
        )
    }

    func testChooseClockPrefersWiredOverBT() {
        let built = target("built-in", transport: .builtIn)
        let bt = target("AirPods Pro", transport: .bluetooth)
        XCTAssertEqual(Session.chooseClock(among: [bt, built])?.uid, built.uid)
    }

    func testChooseClockUsesBTWhenAllBT() {
        let bt1 = target("AirPods Pro", transport: .bluetooth)
        let bt2 = target("AirPods Max", transport: .bluetooth)
        XCTAssertEqual(Session.chooseClock(among: [bt1, bt2])?.uid, bt1.uid)
    }

    func testChooseClockEmptyReturnsNil() {
        XCTAssertNil(Session.chooseClock(among: []))
    }

    func testChooseClockFallsBackToFirst() {
        let a = target("airplay", transport: .airPlay)
        let b = target("airplay2", transport: .airPlay)
        XCTAssertEqual(Session.chooseClock(among: [a, b])?.uid, a.uid)
    }
}
