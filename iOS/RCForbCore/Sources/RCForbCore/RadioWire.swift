import Foundation

public enum RadioPacket: Equatable {
    case command(String), audio(Data), control(UInt8), session(String)
}
public enum RadioWire {
    public static func udpCommand(_ text: String) -> Data { Data([255]) + Data(text.utf8) }
    public static func udpPacket(_ data: Data) -> RadioPacket? {
        guard let first = data.first else { return nil }
        if first == 255 && data.count > 1 {
            return .command(String(decoding: data.dropFirst(), as: UTF8.self))
        }
        if data.count == 1 && [UInt8(0),3,5,6,251,252,253,254].contains(first) { return .control(first) }
        return .audio(data)
    }
    public static func tcpCommand(_ text: String) -> Data {
        let cmd = (text == "radio::request-state" ? "set protocol rcs" : text)
            .replacingOccurrences(of: "radio::", with: "post::")
            .replacingOccurrences(of: "post::raw::", with: "k3term::")
        return Data((cmd + "\n").utf8)
    }
    private static func le(_ value: Int) -> Data {
        Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }
    static func readLE(_ data: Data, _ offset: Int) -> Int {
        data.dropFirst(offset).prefix(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
    }
    public static func sessionLogin(user: String, hash: String) -> Data? {
        let sid = user.lowercased() + "," + hash
        guard let bytes = sid.data(using: .ascii), bytes.count <= 54 else { return nil }
        return le(54) + le(bytes.count) + bytes + Data(repeating: 0, count: 56 - bytes.count)
    }
    public static func tcpAudio(_ payload: Data, type: UInt8 = 2) -> Data {
        le(payload.count) + Data([type,0,0,0,0,0]) + payload
    }
    public static var pttMarker: Data { tcpAudio(Data("PTT".utf8), type: 1) }
    public static var ima: Data { le(3) + Data([2,0,0,0,0,0]) + Data("IMA".utf8) }
}
public struct TCPCommandParser {
    private var buffer = Data()
    public init() {}
    public mutating func append(_ data: Data) throws -> [RadioPacket] {
        buffer.append(data)
        guard buffer.count <= 262144 else { throw RadioWireError.oversized }
        var result: [RadioPacket] = []
        while let newline = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[..<newline], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = Data(buffer[buffer.index(after: newline)...])
            if !line.isEmpty { result.append(.command(line)) }
        }
        return result
    }
}
public enum RadioWireError: Error { case oversized, malformed }
public struct TCPAudioParser {
    private var buffer = Data()
    public init() {}
    public mutating func append(_ data: Data) throws -> [RadioPacket] {
        buffer.append(data)
        guard buffer.count <= 262144 else { throw RadioWireError.oversized }
        var result: [RadioPacket] = []
        var consumed = 0
        defer { if consumed > 0 { buffer.removeFirst(consumed) } }
        while buffer.count - consumed >= 4 {
            let n = RadioWire.readLE(buffer, consumed)
            if n == 0 { consumed += 4; continue }
            guard n <= 8192 else { throw RadioWireError.malformed }
            guard buffer.count - consumed >= n + 10 else { break }
            let offset = consumed
            let start = buffer.startIndex + offset
            let end = start + n + 10
            consumed += n + 10
            if n == 54 {
                let length = RadioWire.readLE(buffer, offset + 4)
                guard length <= 54 else { throw RadioWireError.malformed }
                result.append(.session(String(decoding: buffer[(start + 8)..<(start + 8 + length)], as: UTF8.self)))
            } else if n >= 19 {
                result.append(.audio(Data(buffer[(start + 10)..<end])))
            } else if buffer[start + 4] == 2 { result.append(.control(3)) }
            else if buffer[start + 4] == 0 || buffer[start + 4] == 1 { result.append(.control(6)) }
        }
        return result
    }
}
