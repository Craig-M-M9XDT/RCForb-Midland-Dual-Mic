import Foundation

/// GATT payload only. RFCOMM requires a different outer frame.
public enum MidlandGAIA {
    public enum Edge: Equatable { case down, up }
    public static let commandUUID = "00001101-D102-11E1-9B23-00025B00A5A5"
    public static let responseUUID = "00001102-D102-11E1-9B23-00025B00A5A5"
    public static let dataUUID = "00001103-D102-11E1-9B23-00025B00A5A5"
    public static let subscribe = Data([0x00,0x0A,0x40,0x01,0x0B])
    /// GAIA application acknowledgement, not ATT write completion.
    public static func registrationAcknowledgement(_ packet:Data)->UInt8? {
        let b=Array(packet)
        guard b.count>=5,Array(b.prefix(4)) == [0,10,192,1] else{return nil}
        return b[4]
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
