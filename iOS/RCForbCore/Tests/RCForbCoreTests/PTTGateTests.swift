import Foundation
import XCTest
@testable import RCForbCore
final class PTTGateTests: XCTestCase {
    func testOwnershipAndTimeout() {
        var gate = PTTGate()
        gate.grant(); XCTAssertFalse(gate.granted)
        XCTAssertFalse(gate.press(.touch, eligible:false, now:0))
        XCTAssertTrue(gate.press(.midland, eligible:true, now:1))
        XCTAssertFalse(gate.press(.touch, eligible:true, now:1))
        XCTAssertFalse(gate.release(.touch, now:1))
        XCTAssertTrue(gate.expired(now:3))
        gate.grant(); XCTAssertTrue(gate.granted)
        XCTAssertTrue(gate.release(.midland, now:4))
        XCTAssertFalse(gate.granted)
        gate.grant(); XCTAssertFalse(gate.granted)
        XCTAssertFalse(gate.press(.touch, eligible:true, now:4.1))
        XCTAssertTrue(gate.press(.touch, eligible:true, now:5))
        gate.grant(); XCTAssertTrue(gate.expired(now:65))
    }
    func testGrantAtOrAfterDeadlineCannotStartTX() {
        var gate = PTTGate()
        XCTAssertFalse(gate.grant(now: 0))
        XCTAssertTrue(gate.press(.touch, eligible: true, now: 1))
        XCTAssertFalse(gate.grant(now: 3))
        XCTAssertFalse(gate.grant(now: 3.1))
        XCTAssertFalse(gate.granted)
        XCTAssertTrue(gate.release(.touch, now: 3.1))
        XCTAssertTrue(gate.press(.touch, eligible: true, now: 4))
        XCTAssertTrue(gate.grant(now: 5.99))
        XCTAssertFalse(gate.grant(now: 6))
        XCTAssertTrue(gate.granted)
    }

    func testV7Frames() {
        XCTAssertEqual(RadioWire.pttMarker,Data([3,0,0,0,1,0,0,0,0,0,80,84,84]))
        XCTAssertEqual(RadioWire.tcpAudio(Data([1,2])),Data([2,0,0,0,2,0,0,0,0,0,1,2]))
    }
}
