import XCTest
import Foundation
@testable import RCForbCore

final class RemoteHamsTests: XCTestCase {
    func testMD5() {
        XCTAssertEqual(RemoteHamsProtocol.md5(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(RemoteHamsProtocol.md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
    }
    func testFormEncoding() {
        XCTAssertEqual(RemoteHamsProtocol.formEncode("A+b @é~*"), "A%2Bb+%40%C3%A9%7E*")
        let hash = RemoteHamsProtocol.md5("abc")
        let body = String(decoding: RemoteHamsProtocol.loginBody(user: "a+b", passwordMD5: hash), as: UTF8.self)
        XCTAssertEqual(body, "user=a%2Bb&pass=ec0405c5aef93e771cd80e0db180b88b&valid=" +
            RemoteHamsProtocol.md5("a%2Bbec0405c5aef93e771cd80e0db180b88b") + "&getkey=true")
    }
    func testStations() {
        let xml = """
        <Radios><Radio><OrbId>7</OrbId><Domain>example.test</Domain>
        <ServerName>Test Radio</ServerName><Message>Line one
        Line two</Message><Online>TRUE</Online><RadioName>IC-7300</RadioName>
        <Port>not-a-number</Port><Users>2</Users></Radio>
        <Radio><OrbId>8</OrbId><Domain>second.test</Domain><Online>false</Online></Radio>
        <Radio><OrbId>9</OrbId></Radio></Radios>
        """
        let parsed = RemoteHamsProtocol.parseStations(xml)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].id, "7")
        XCTAssertEqual(parsed[0].port, 4525)
        XCTAssertEqual(parsed[0].voipPort, 4524)
        XCTAssertEqual(parsed[0].radioModel, "IC-7300")
        XCTAssertEqual(parsed[0].users, 2)
        XCTAssertTrue(parsed[0].online)
        XCTAssertFalse(parsed[1].online)
        XCTAssertEqual(parsed[1].name, "Unknown")
    }
}
