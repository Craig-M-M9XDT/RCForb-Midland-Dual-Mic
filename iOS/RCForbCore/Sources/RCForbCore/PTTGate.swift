import Foundation

/// Local ownership and server-grant gate. Never treats unsolicited grant as local TX.
public struct PTTGate {
    public enum Owner: String { case touch, midland }
    public private(set) var owner: Owner?
    public private(set) var granted = false
    public private(set) var started: Double = 0
    public private(set) var releasedAt: Double = -.infinity
    public init() {}
    public mutating func press(_ source: Owner, eligible: Bool, now: Double) -> Bool {
        guard eligible, owner == nil, now - releasedAt >= 0.5 else { return false }
        owner = source; granted = false; started = now
        return true
    }
    public mutating func grant() { if owner != nil { granted = true } }
    mutating func grant(now: Double) -> Bool {
        guard owner != nil, !granted, !expired(now: now) else { return false }
        grant()
        return true
    }
    public mutating func release(_ source: Owner? = nil, now: Double) -> Bool {
        guard let current = owner, source == nil || source == current else { return false }
        owner = nil; granted = false; releasedAt = now
        return true
    }
    public func expired(now: Double) -> Bool {
        owner != nil && (now-started >= 60 || (!granted && now-started >= 2))
    }
}
