import XCTest
import Foundation
@testable import RCForbCore
final class RadioWireTests: XCTestCase {
    func testUDP() {
        XCTAssertEqual(RadioWire.udpCommand("get id"), Data([255])+Data("get id".utf8))
        XCTAssertEqual(RadioWire.udpPacket(Data([3])), .control(3))
        XCTAssertEqual(RadioWire.udpPacket(Data([6])), .control(6))
        XCTAssertEqual(RadioWire.udpPacket(Data([255,65])), .command("A"))
        XCTAssertEqual(RadioWire.udpPacket(Data([1,2])), .audio(Data([1,2])))
    }
    func testTCP() throws {
        XCTAssertEqual(RadioWire.tcpCommand("radio::request-state"), Data("set protocol rcs\n".utf8))
        XCTAssertEqual(RadioWire.tcpCommand("radio::raw::X"), Data("k3term::X\n".utf8))
        var parser = TCPCommandParser()
        XCTAssertEqual(try parser.append(Data("post::fre".utf8)), [])
        XCTAssertEqual(try parser.append(Data("quency::7000000\nnext\n".utf8)), [.command("post::frequency::7000000"), .command("next")])
    }
    func testSession() throws {
        let hash = String(repeating: "a", count: 32)
        let frame = try XCTUnwrap(RadioWire.sessionLogin(user: "M9XDT", hash: hash))
        XCTAssertEqual(frame.count, 64)
        XCTAssertEqual(Array(frame.prefix(8)), [54,0,0,0,38,0,0,0])
        var p = TCPAudioParser()
        XCTAssertEqual(try p.append(Data(frame.prefix(9))), [])
        XCTAssertEqual(try p.append(Data(frame.dropFirst(9))), [.session("m9xdt," + hash)])
        XCTAssertEqual(RadioWire.ima, Data([3,0,0,0,2,0,0,0,0,0,73,77,65]))
    }
    func testAudioAndInvalidLength() throws {
        var p = TCPAudioParser()
        let payload = Data(repeating: 0xAA, count: 20)
        let frame = Data([20,0,0,0,2,0,0,0,0,0]) + payload
        XCTAssertEqual(try p.append(Data(frame.prefix(11))), [])
        XCTAssertEqual(try p.append(Data(frame.dropFirst(11)) + frame), [.audio(payload), .audio(payload)])
        XCTAssertThrowsError(try p.append(Data([255,255,255,255])))
    }

    func testV7AudioBurstPreservesControlOrderAndPartialFrame() throws {
        var parser = TCPAudioParser()
        let payload = Data(repeating: 0xAA, count: 21)
        let audio = RadioWire.tcpAudio(payload)
        let grant = RadioWire.tcpAudio(Data([0]), type: 2)
        let release = RadioWire.tcpAudio(Data([0]), type: 1)
        var burst = Data(repeating: 0, count: 4)
        for _ in 0..<2_000 { burst.append(audio) }
        burst.append(grant)
        burst.append(release.prefix(7))
        XCTAssertEqual(try parser.append(burst), Array(repeating: .audio(payload), count: 2_000) + [.control(3)])
        XCTAssertEqual(try parser.append(release.dropFirst(7) + audio), [.control(6), .audio(payload)])
    }
}
