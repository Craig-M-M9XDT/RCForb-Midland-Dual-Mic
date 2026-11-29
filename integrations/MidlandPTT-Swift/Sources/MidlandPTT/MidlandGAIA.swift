import Foundation

/// GATT payload only. RFCOMM requires a different outer frame.
public enum MidlandGAIA {
    public enum Edge: Equatable { case down, up }
    public static let commandUUID = "00001101-D102-11E1-9B23-00025B00A5A5"
    public static let responseUUID = "00001102-D102-11E1-9B23-00025B00A5A5"
    public static let dataUUID = "00001103-D102-11E1-9B23-00025B00A5A5"
    public static let subscribe = Data([0x00,0x0A,0x40,0x01,0x0B])
    /// GAIA application acknowledgement, independent of ATT write completion.
    public static func registrationAcknowledgement(_ packet: Data) -> UInt8? {
        let bytes = Array(packet)
        guard bytes.count >= 5, bytes.prefix(4).elementsEqual([0x00, 0x0A, 0xC0, 0x01]) else {
            return nil
        }
        return bytes[4]
    }

    struct Registration {
        private(set) var status: UInt8?
        var acceptsEvents: Bool { status == 0 }

        mutating func observe(_ status: UInt8) -> Bool {
            // A rejection stays in force until the next connection. A duplicate
            // response cannot turn a rejected registration into an accepted one.
            guard self.status != status, self.status == nil || self.status == 0 else { return false }
            self.status = status
            return true
        }
    }

    public static func userAction(_ packet: Data) -> UInt8? {
        let b = Array(packet)
        guard b.count == 7, Array(b.prefix(6)) == [0,10,64,3,11,64] else { return nil }
        return b[6]
    }
    public static func edge(_ packet: Data, reversed: Bool = false) -> Edge? {
        guard let event = userAction(packet) else { return nil }
        switch event {
        case reversed ? 0x70 : 0x72: return .down
        case reversed ? 0x71 : 0x73: return .up
        default: return nil
        }
    }
}
