import Foundation

/// Orders one expansion against the user's typing.
///
/// While an expansion is in flight, input events are held and replayed afterwards so they
/// land after the pasted text. A token ties the expansion to the typing that triggered it:
/// any later key, click or app switch calls `invalidate()` and the stale expansion is abandoned.
public struct ExpansionGate<Event> {
    public enum Phase {
        case idle
        case expanding(token: UInt64, held: [Event])
    }

    public private(set) var phase: Phase = .idle
    private var generation: UInt64 = 0

    public init() {}

    public var isExpanding: Bool {
        if case .expanding = phase { return true }
        return false
    }

    /// Makes every token issued so far stale.
    public mutating func invalidate() { generation &+= 1 }

    /// Starts an expansion. Returns nil if one is already in flight.
    public mutating func begin() -> UInt64? {
        guard case .idle = phase else { return nil }
        phase = .expanding(token: generation, held: [])
        return generation
    }

    /// True while nothing has invalidated the expansion that owns `token`.
    public func isCurrent(_ token: UInt64) -> Bool {
        guard case .expanding(let active, _) = phase else { return false }
        return active == token && generation == token
    }

    /// Holds an event for replay. Returns false when no expansion is in flight.
    public mutating func hold(_ event: Event) -> Bool {
        guard case .expanding(let token, var held) = phase else { return false }
        phase = .idle
        held.append(event)
        phase = .expanding(token: token, held: held)
        return true
    }

    /// Ends whatever expansion is in flight and returns its held events. For shutdown only:
    /// the owner's later `finish` then returns nil.
    public mutating func abandon() -> [Event] {
        guard case .expanding(_, let held) = phase else { return [] }
        phase = .idle
        return held
    }

    /// Ends the expansion that owns `token` and returns the held events in arrival order.
    /// Returns nil for a token that does not own the gate, so a late caller cannot release it.
    public mutating func finish(_ token: UInt64) -> [Event]? {
        guard case .expanding(let active, let held) = phase, active == token else { return nil }
        phase = .idle
        return held
    }
}
