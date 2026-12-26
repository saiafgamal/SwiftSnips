import Foundation

/// Pure deletion count and pacing schedule for turning a matched trigger into a paste.
///
/// macOS apps (especially Mac Catalyst apps such as WhatsApp and Chromium/Electron apps)
/// process plain Backspace keys through an async text-input/IME queue, while `⌘V`
/// dispatches synchronously through `performKeyEquivalent:`. Posting both in a zero-delay
/// burst allows `⌘V` to overtake the Backspaces, pasting after the trigger and then
/// deleting the end of the pasted text. Suppressing the triggering key when safe and
/// pacing deletion before paste keeps the order deterministic.
public struct ExpansionPlan: Equatable, Sendable {
    public let suppressTriggeringKey: Bool
    public let backspaces: Int
    public let preBackspaceMilliseconds: Int
    public let keyHoldMilliseconds: Int
    public let betweenBackspacesMilliseconds: Int
    public let beforePasteMilliseconds: Int
    public let pasteHoldMilliseconds: Int
    public let afterPasteMilliseconds: Int

    public init(triggerLength: Int, triggeringKeyCharacters: Int, canSuppressTriggeringKey: Bool, hasReplacement: Bool) {
        let clampedTrigger = max(0, triggerLength)
        let shouldSuppress = canSuppressTriggeringKey && triggeringKeyCharacters > 0 && triggeringKeyCharacters <= clampedTrigger
        self.suppressTriggeringKey = shouldSuppress
        self.backspaces = max(0, clampedTrigger - (shouldSuppress ? triggeringKeyCharacters : 0))
        self.preBackspaceMilliseconds = backspaces > 0 ? (shouldSuppress ? 10 : 20) : 0
        self.keyHoldMilliseconds = 2
        self.betweenBackspacesMilliseconds = 4
        self.beforePasteMilliseconds = (backspaces > 0 && hasReplacement) ? 75 : (hasReplacement ? 10 : 0)
        self.pasteHoldMilliseconds = 8
        self.afterPasteMilliseconds = hasReplacement ? 65 : 15
    }
}
