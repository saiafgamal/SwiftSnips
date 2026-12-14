import Foundation

/// Whether the keyboard event tap exists. `failed` means macOS refused to create it.
public enum TapState: String, Equatable, Sendable {
    case detached, attached, failed
}

/// Everything that decides what the keyboard listener is doing.
public struct ListenerConditions: Equatable, Sendable {
    /// The user's choice, kept across launches. It stays true while a permission is missing.
    public var wantsExpansion: Bool
    public var accessibilityGranted: Bool
    public var secureInputActive: Bool
    public var tap: TapState

    public init(wantsExpansion: Bool = false, accessibilityGranted: Bool = false,
                secureInputActive: Bool = false, tap: TapState = .detached) {
        self.wantsExpansion = wantsExpansion
        self.accessibilityGranted = accessibilityGranted
        self.secureInputActive = secureInputActive
        self.tap = tap
    }

    /// The tap stays attached during Secure Input so expansion resumes without a new permission check.
    public var shouldAttachTap: Bool { wantsExpansion && accessibilityGranted }
}

/// The listener's state. It is always derived from `ListenerConditions`, never assigned.
public enum ListenerStatus: String, Equatable, Sendable, CaseIterable {
    case permissionNeeded, paused, secureInput, listenerUnavailable, ready

    public init(_ conditions: ListenerConditions) {
        if !conditions.accessibilityGranted { self = .permissionNeeded }
        else if !conditions.wantsExpansion { self = .paused }
        else if conditions.secureInputActive { self = .secureInput }
        else if conditions.tap == .attached { self = .ready }
        else { self = .listenerUnavailable }
    }

    public var title: String {
        switch self {
        case .permissionNeeded: "Permission needed"
        case .paused: "Paused"
        case .secureInput: "Secure Input"
        case .listenerUnavailable: "Listener unavailable"
        case .ready: "Ready"
        }
    }

    /// True when the user has to act before expansion can work.
    public var needsAttention: Bool { self == .permissionNeeded || self == .listenerUnavailable }

    public func detail(wantsExpansion: Bool, lastOutcome: ExpansionOutcome?, secureInputApp: String? = nil) -> String {
        switch self {
        case .permissionNeeded:
            wantsExpansion ? "Allow SwiftSnips in Accessibility. Expansion resumes as soon as access is granted."
                           : "Allow SwiftSnips in Accessibility, then turn on expansion."
        case .paused: "Your keyboard input is not being monitored. Turn on expansion when you’re ready."
        case .secureInput:
            if let app = secureInputApp, !app.isEmpty {
                "\(app) is holding macOS Secure Input open. Unfocus its password field or close it to resume."
            } else {
                "macOS is protecting a sensitive field. Expansion resumes when it closes."
            }
        case .listenerUnavailable: "Check Accessibility and Input Monitoring permissions, then use Recover listener."
        case .ready: lastOutcome?.summary ?? "Expands your shortcuts in other apps."
        }
    }
}

/// How the most recent expansion attempt ended. It never changes `ListenerStatus`.
public enum ExpansionOutcome: Equatable, Sendable {
    case expanded(trigger: String)
    case blocked(trigger: String)
    case failed(trigger: String, reason: String)

    public var summary: String {
        switch self {
        case .expanded(let trigger): "Expanded \(trigger)."
        case .blocked(let trigger):
            "Did not expand \(trigger): it contains unsafe control characters, or multiline text in a terminal app."
        case .failed(let trigger, let reason): "Could not expand \(trigger): \(reason)"
        }
    }

    /// Stable code for diagnostics. It carries no snippet content.
    public var code: String {
        switch self {
        case .expanded: "expanded"
        case .blocked: "blocked"
        case .failed: "failed"
        }
    }
}
