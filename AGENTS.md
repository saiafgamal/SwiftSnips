# Working on SwiftSnips

Guidance for coding agents and contributors. `README.md` covers what the app does; this file covers how its state is organised and how to verify a change.

## Commands

| Task | Command |
| --- | --- |
| Run all tests | `swift test -c release` |
| Build the app bundle | `bash scripts/build.sh` (output: `dist/SwiftSnips.app`, ad hoc signed) |
| Install into /Applications | `SWIFTSNIPS_SIGN_IDENTITY=<identity> bash scripts/install.sh` (refuses unless the checkout is clean and equals `origin/main`) |
| Run a development copy on a scratch library | `SWIFTSNIPS_LIBRARY_DIR=/absolute/scratch/dir dist/SwiftSnips.app/Contents/MacOS/SwiftSnips` |
| Read the running app's status as JSON | `SwiftSnips --status` (same binary; reads `health.json`, starts nothing) |

Swift 6.4 is required (Xcode 27 or its Command Line Tools). Full Xcode is not needed. The app target deliberately uses no SwiftUI `@State`, which is what keeps it buildable without Xcode's macro plugins; see "Rules" below.

A development copy is ad hoc signed, so macOS does not trust it for Accessibility and it reports `permissionNeeded` without attaching a keyboard listener. That makes it safe to run next to an installed copy. Never grant it Accessibility while an installed copy is running: two listeners expand every trigger twice.

## Layout

- `Sources/SwiftSnipsCore`: pure logic with no AppKit. Everything here is unit tested.
- `Sources/SwiftSnips`: the AppKit and SwiftUI shell. It holds system resources (event tap, clipboard, window, status item) and delegates every decision to a Core type.
- `Tests/SwiftSnipsCoreTests`: Swift Testing suites. `TestSupport.swift` has reference wrappers for asserting on mutating state machines inside `#expect`.

## State machines

Each row is one explicit type. No other stored property may duplicate what it holds.

| Machine | Type | File | States |
| --- | --- | --- | --- |
| Listener status | `ListenerStatus`, derived from `ListenerConditions` | `SwiftSnipsCore/ListenerStatus.swift` | `permissionNeeded`, `paused`, `secureInput`, `listenerUnavailable`, `ready` |
| Event tap | `KeyboardService.Tap` (mirrored as `TapState`) | `SwiftSnips/KeyboardService.swift` | `detached`, `attached(port, source)`, `failed` |
| Expansion in flight | `ExpansionGate<Event>` | `SwiftSnipsCore/ExpansionGate.swift` | `idle`, `expanding(token, held)` |
| Last expansion result | `ExpansionOutcome` | `SwiftSnipsCore/ListenerStatus.swift` | `expanded`, `blocked`, `failed` |
| Clipboard lease | `ClipboardLease.State` | `SwiftSnips/ClipboardLease.swift` | `idle`, `leased(original, changeCount, restoration)` |
| Library editing | `LibrarySession` with `EditorStatus` and `LibraryChange` | `SwiftSnipsCore/LibrarySession.swift` | per snippet: `clean`, `unsaved`, `saved` |
| Library file | `LibraryAvailability` | `SwiftSnips/AppModel.swift` | `ready`, `unreadable(reason)` |
| Window prompt | `Prompt` | `SwiftSnips/AppModel.swift` | none, `notice(text)`, `confirmDelete(id)` |
| Login item | `LaunchAtLogin` | `SwiftSnips/AppModel.swift` | `off`, `on`, `needsApproval` |
| Launch reason | `LaunchContext` | `SwiftSnips/main.swift` | `openedByUser`, `automatic` |
| Snippet availability | `Snippet.Availability` | `SwiftSnipsCore/Snippet.swift` | `active`, `disabled`, `blockedLegacyShell` |
| Typed prefix | `TriggerMatcher` | `SwiftSnipsCore/TriggerMatcher.swift` | buffer of at most the longest trigger |

How they connect:

```mermaid
flowchart LR
    intent[Turn on / Pause] --> conditions[ListenerConditions]
    system[Accessibility, Secure Input] --> conditions
    tap[Tap] --> conditions
    conditions --> status[ListenerStatus]
    status --> ui[Window, menu-bar icon, health.json]
    keys[Key events] --> matcher[TriggerMatcher] --> gate[ExpansionGate]
    gate --> lease[ClipboardLease] --> outcome[ExpansionOutcome] --> ui
    edits[Editor] --> session[LibrarySession] -->|proposed, then commit| store[LibraryStore]
    session --> matcher
```

## Rules

1. Status is derived, never assigned. To change what the listener reports, change `ListenerConditions` or the mapping in `ListenerStatus.init`. A failed expansion is an `ExpansionOutcome`; it must not change the status.
2. `KeyboardService.checkHealth()` is the only place that attaches or detaches the tap in response to conditions. `expand(_:token:application:matchedAt:)` is the only place an expansion ends, and it always releases the gate.
3. The library changes on disk first: `AppModel.apply` writes `session.proposed(change)` and calls `session.commit(change)` only if the write succeeds.
4. Views hold no state. Put new UI state in `LibrarySession` (if it can be tested without AppKit) or in `AppModel`, as a case of an enum when the values exclude each other. Do not add `@State`.
5. The library window opens only from a user action: a launch with `LaunchContext.openedByUser`, a reopen, or a menu command. Closing it hides the app so it does not stay frontmost with no window. Do not set a tooltip on the status item.
6. Add a test in `StateMachineTests.swift` for every new state or transition in Core.

## What tests cannot cover

The event tap, synthetic key posting, clipboard timing and window behaviour need a signed copy with Accessibility access and a person typing. After changing `KeyboardService`, `ClipboardLease` or `main.swift`, say so and list what was checked by hand.
