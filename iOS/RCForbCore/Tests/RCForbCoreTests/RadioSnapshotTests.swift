import XCTest
@testable import RCForbCore

final class RadioSnapshotTests: XCTestCase {
    func testSnapshot() {
        var s = RadioSnapshot()
        s.apply("radio::frequency::7100000")
        s.apply("post::frequencyB::14074000")
        s.apply("radio::smeter::S9,127.5,255")
        s.apply("radio::smeterb::12::S9+18")
        s.apply("radio::buttons::TX,AGC")
        s.apply("radio::dropdowns::Mode,Filter")
        s.apply("radio::list::Mode::USB,LSB,AM")
        s.apply("radio::dropdown::Mode::LSB")
        s.apply("radio::status::Busy::true")
        XCTAssertEqual(s.frequencyA, 7100000)
        XCTAssertEqual(s.frequencyB, 14074000)
        XCTAssertEqual(s.meterA, 9.5)
        XCTAssertEqual(s.meterB, 12)
        XCTAssertEqual(s.dropdowns["Mode"], "LSB")
        XCTAssertEqual(s.choices["Mode"], ["USB","LSB","AM"])
        XCTAssertEqual(s.statuses["Busy"], true)
        XCTAssertNil(s.frequencyCommand(7101000, vfoB: false))
        s.apply("radio::state-posted")
        s.apply("post::radio-open")
        XCTAssertEqual(s.frequencyCommand(7101000, vfoB: false), "radio::frequency::7101000")
        XCTAssertEqual(s.dropdownCommand("Mode", value: "USB"), "radio::dropdown::Mode::USB")
        XCTAssertNil(s.dropdownCommand("Mode", value: "unknown"))
        s.applyControl(3)
        XCTAssertFalse(s.canTune)
        s.applyControl(6)
        s.apply("post::radio-in-use::other")
        XCTAssertFalse(s.canTune)
    }
    func testUntrustedMeterAndTX() {
        var s = RadioSnapshot()
        s.apply("radio::smeter::S9,50,0")
        XCTAssertEqual(s.meterA, 0)
        s.apply("radio::smeter::nan")
        XCTAssertEqual(s.meterA, 0)
        s.apply("radio::state-posted")
        s.apply("post::radio-open")
        s.apply("radio::dropdown::TX::0")
        s.apply("radio::list::TX::0,1")
        XCTAssertNil(s.dropdownCommand("TX", value: "1"))
        s.apply("radio::button::TXd::1")
        XCTAssertFalse(s.canTune)
    }
}
