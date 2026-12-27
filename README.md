# SwiftSnips

SwiftSnips is a native macOS text expander built with SwiftUI and AppKit. It replaces a typed shortcut with text or a formatted date. Matching is case-sensitive and supports Unicode shortcuts, including Arabic.

[![Watch the 46-second SwiftSnips video on YouTube](docs/launch-video.jpg)](https://youtu.be/wLdSZohyewY)

SwiftSnips runs locally. It has no account, cloud sync, network service, third-party package dependency, or shell-command expansion. The editor, library, and keyboard listener are included in this repository.

## Requirements

- macOS 14 or later to run the app
- Apple silicon, macOS 26.6 or later, and Swift 6.4 to build from source: Xcode 27 or the Xcode 27 Command Line Tools (the Xcode 26.6 compiler crashes while optimizing the current app target)
- Python 3 for the packaging script

## Build and run from source

```sh
git clone https://github.com/saiafgamal/SwiftSnips.git
cd SwiftSnips
swift test -c release
bash scripts/build.sh
open dist/SwiftSnips.app
```

Select Xcode 27 with `xcode-select` or set `DEVELOPER_DIR` if `swift` resolves to an older toolchain. Full Xcode is not required: the app and its tests build with the Command Line Tools alone. `scripts/build.sh` packages a local app and verifies its code signature. It signs ad hoc by default; that is suitable for trying the app locally but can cause macOS to ask for Accessibility access again after rebuilding. Do not replace an existing certificate-signed installation with an ad hoc build. To use your own persistent code-signing certificate, run the build with `SWIFTSNIPS_SIGN_IDENTITY` set to that certificate's fingerprint or identity name. No signing key is included in the repository. This source build is not notarized for redistribution as a binary.

After launching, turn on expansion in SwiftSnips and allow the app in macOS **System Settings → Privacy & Security → Accessibility**. Expansion starts by itself as soon as access is granted, and again after any later rebuild that needs access re-granted. This access lets the app observe shortcuts and post replacement keystrokes across apps. It is a broad macOS permission; review the source before granting it.

The app uses bundle ID `me.saiaf.swiftsnips` and stores snippets at `~/Library/Application Support/SwiftSnips/snippets.json`, the same bundle ID and library path as existing SwiftSnips installations. Previous versions are kept in a `Backups` folder. Both library and backups are plaintext and restricted to the current user account. Do not store passwords or other secrets as snippets. Quit any running SwiftSnips copy before launching an updated build; running two copies can cause double expansion.

## Features and limits

- Text and strftime-style date variables
- Search, enable or disable, and edit snippets in the native window
- Optional launch at login and menu-bar pause/recovery controls
- Stays in the menu bar: the library window opens only when you open the app or choose **Open snippet library…**, never at login
- No shell variables; legacy entries are visible but cannot execute
- Secure Input pauses expansion when a destination app enables it
- Temporary clipboard use for pasting, followed by restoration when the clipboard has not changed

Terminal apps with known bundle IDs block multiline and control-character expansions to reduce accidental command submission. Embedded terminals and unusual destination apps may not be recognized. Text replacement across macOS apps is not atomic, so focus changes can still interrupt a paste. See [SECURITY.md](SECURITY.md) for the trust boundary and [the stress-test report](STRESS_TEST_2026-09-26.md) for large-library results.

## Status and diagnostics

The menu-bar icon shows the listener status: normal when ready, dimmed when paused or during Secure Input, and a warning triangle when it needs you (Accessibility access is missing, or macOS refused the keyboard listener). The first line of its menu names the status.

The running app writes `health.json` next to the library when its status changes, and at least every 30 seconds. To read it with a check that the app is still alive:

```sh
/Applications/SwiftSnips.app/Contents/MacOS/SwiftSnips --status
```

`status` is one of `ready`, `paused`, `permissionNeeded`, `secureInput` or `listenerUnavailable`. `lastOutcome` is `expanded`, `blocked` or `failed` for the most recent expansion. The report never contains typed text or snippet content.

## Contributing

Run `swift test -c release` before opening a pull request. [AGENTS.md](AGENTS.md) maps the app's state machines and how to run a development copy against a scratch library. Keep issue reports and test fixtures free of personal snippets, credentials, and copied clipboard content. See [CONTRIBUTING.md](CONTRIBUTING.md).

Licensed under [MIT](LICENSE).
