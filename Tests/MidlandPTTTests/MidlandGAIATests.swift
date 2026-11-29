// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
import XCTest
import Foundation
@testable import MidlandPTT
final class MidlandGAIATests: XCTestCase {
    func frame(_ event: UInt8) -> Data { Data([0,10,64,3,11,64,event]) }
    func testSubscribe() { XCTAssertEqual(MidlandGAIA.subscribe, Data([0,10,64,1,11])) }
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
}
