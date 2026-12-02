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

/// Local observations only. These values never drive radio PTT.
public struct MidlandPTTObservation {
    public private(set) var presses = 0
    public private(set) var releases = 0
    public private(set) var clearedOnDisconnect = false
    public private(set) var heldSource: String?

    public init() {}

    @discardableResult
    mutating func record(_ edge: MidlandGAIA.Edge, source: String) -> Bool {
        switch edge {
        case .down:
            guard heldSource == nil else { return false }
            heldSource = source
            presses += 1
        case .up:
            guard heldSource == source else { return false }
            heldSource = nil
            releases += 1
        }
        return true
    }

    @discardableResult
    mutating func disconnect() -> Bool {
        guard heldSource != nil else { return false }
        heldSource = nil
        clearedOnDisconnect = true
        return true
    }
}
