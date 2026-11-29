import XCTest
import Foundation
@testable import MidlandPTT
final class MidlandGAIATests: XCTestCase {
    func frame(_ event: UInt8) -> Data { Data([0,10,64,3,11,64,event]) }
    func testSubscribe() { XCTAssertEqual(MidlandGAIA.subscribe, Data([0,10,64,1,11])) }
    func testRegistrationAck() {
        XCTAssertEqual(MidlandGAIA.registrationAcknowledgement(Data([0,10,192,1,7])),7)
        XCTAssertEqual(MidlandGAIA.registrationAcknowledgement(Data([0,10,192,1,0,11])),0)
        XCTAssertNil(MidlandGAIA.registrationAcknowledgement(Data([0,10,64,1,11])))
        XCTAssertNil(MidlandGAIA.registrationAcknowledgement(Data([0,10,192,1])))
        XCTAssertNil(MidlandGAIA.registrationAcknowledgement(Data([0,9,192,1,0])))
    }
    func testNormal() {
        XCTAssertEqual(MidlandGAIA.edge(frame(0x72)), .down)
        XCTAssertEqual(MidlandGAIA.edge(frame(0x73)), .up)
        XCTAssertNil(MidlandGAIA.edge(frame(0x70)))
    }
    func testReverse() {
        XCTAssertEqual(MidlandGAIA.edge(frame(0x70), reversed: true), .down)
        XCTAssertEqual(MidlandGAIA.edge(frame(0x71), reversed: true), .up)
        XCTAssertNil(MidlandGAIA.edge(frame(0x72), reversed: true))
    }
    func testReject() {
        XCTAssertNil(MidlandGAIA.edge(Data([0,9,64,3,11,64,114])))
        XCTAssertNil(MidlandGAIA.edge(Data([0,10,192,3,11,64,114])))
        XCTAssertNil(MidlandGAIA.edge(Data([0,10,64,3,11,114])))
        XCTAssertNil(MidlandGAIA.edge(frame(0xff)))
    }

    func testRegistrationAcknowledgement() {
        XCTAssertEqual(MidlandGAIA.registrationAcknowledgement(Data([0, 10, 192, 1, 7])), 7)
        XCTAssertEqual(MidlandGAIA.registrationAcknowledgement(Data([0, 10, 192, 1, 0])), 0)
        XCTAssertNil(MidlandGAIA.registrationAcknowledgement(Data([0, 10, 192, 1])))
        XCTAssertNil(MidlandGAIA.registrationAcknowledgement(Data([0, 9, 192, 1, 0])))
        XCTAssertNil(MidlandGAIA.registrationAcknowledgement(MidlandGAIA.subscribe))
    }

    func testRegistrationRejectionStaysInForceForConnection() {
        var registration = MidlandGAIA.Registration()
        XCTAssertFalse(registration.acceptsEvents)
        XCTAssertTrue(registration.observe(7))
        XCTAssertFalse(registration.observe(0))
        XCTAssertEqual(registration.status, 7)
        XCTAssertFalse(registration.acceptsEvents)

        registration = MidlandGAIA.Registration()
        XCTAssertTrue(registration.observe(0))
        XCTAssertTrue(registration.acceptsEvents)
        XCTAssertFalse(registration.observe(0))
        XCTAssertTrue(registration.observe(7))
        XCTAssertFalse(registration.acceptsEvents)
    }
}
