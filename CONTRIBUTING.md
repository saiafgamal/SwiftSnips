# Contributing

SwiftSnips is a SwiftPM macOS app. Use Swift 6.4 (Xcode 27 or its Command Line Tools) and run `swift test -c release` before proposing a change. Tests use Swift Testing. Read [AGENTS.md](AGENTS.md) before changing app state: every state machine is an explicit type, and new state belongs in one of them or in a new one, not in a loose flag. For user-interface changes, run a development copy with `SWIFTSNIPS_LIBRARY_DIR` set to a scratch folder and inspect the running macOS window at its compact size with long, multiline, Unicode, and empty content.

Use synthetic snippets in tests and screenshots. Do not commit personal libraries, backups, signing identities, health files, captured typing, or clipboard contents. Keep changes focused and explain any new permission, process-launch, network, or file-system behavior in the pull request.
