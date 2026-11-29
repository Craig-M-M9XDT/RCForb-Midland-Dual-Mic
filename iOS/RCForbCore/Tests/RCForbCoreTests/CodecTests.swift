import XCTest
import Foundation
@testable import RCForbCore

final class CodecTests: XCTestCase {
    func testOpusRoundTrip() throws {
        let encoder=try RadioEncoder(.opus), decoder=try RadioDecoder(.opus)
        let pcm=(0..<960).map { Int16(sin(Double($0)*0.08)*10000) }
        let packet=try encoder.encode(pcm)
        XCTAssertFalse(packet.isEmpty)
        XCTAssertEqual(try decoder.decode(packet).count,960)
    }
    func testSpeexTwoFrames() throws {
        let encoder=try RadioEncoder(.speex), decoder=try RadioDecoder(.speex)
        let pcm=(0..<320).map { Int16(sin(Double($0)*0.2)*10000) }
        let packet=try encoder.encode(pcm)
        XCTAssertFalse(packet.isEmpty)
        XCTAssertEqual(try decoder.decode(packet).count,1920)
    }
    func testUpsample() {
        XCTAssertEqual(RadioDecoder.upsample([0,6]),[0,1,2,3,4,5,6,6,6,6,6,6])
        XCTAssertEqual(RadioDecoder.upsample([]),[])
    }
    func testInvalid() throws {
        XCTAssertThrowsError(try RadioDecoder(.opus).decode(Data()))
        XCTAssertThrowsError(try RadioEncoder(.speex).encode([0]))
    }
}
