import AppKit
import SwiftUI
import Combine
import SwiftSnipsCore

/// Why this process started. Only a launch the user asked for opens the library window.
enum LaunchContext: Equatable {
    case openedByUser
    /// Started by macOS: as a login item, or while the login session was still starting.
    case automatic

    /// Must run inside `applicationDidFinishLaunching`, while the launch Apple event is current.
    @MainActor static func detect() -> LaunchContext {
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == kAEOpenApplication,
           event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            return .automatic
        }
        // macOS also reopens running apps after a restart without marking them as login items.
        // The Dock starts with the login session, so a Dock under a minute old means the session
        // is still starting. Opening the app again shows the window as usual.
        if let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
           let started = processStart(dock.processIdentifier), Date().timeIntervalSince(started) < 60 {
            return .automatic
        }
        return .openedByUser
    }

    private static func processStart(_ pid: pid_t) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let model = AppModel()
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launch = LaunchContext.detect()
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = mainMenu()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        menuNeedsUpdate(menu)
        item.menu = menu
        statusItem = item
        // The status item is drawn from the listener status alone, and only when that status changes.
        model.keyboard.$conditions.map(ListenerStatus.init).removeDuplicates()
            .sink { [weak self] status in self?.showStatus(status) }.store(in: &subscriptions)

        model.resumeExpansion()
        if launch == .openedByUser { showWindow() }
    }

    // MARK: Library window

    @objc func showWindow() {
        if window == nil {
            let root = LibraryView(model: model, keyboard: model.keyboard)
            let controller = NSHostingController(rootView: root)
            let created = NSWindow(contentViewController: controller)
            created.title = "SwiftSnips"
            created.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            created.contentMinSize = NSSize(width: 860, height: 580)
            created.setContentSize(NSSize(width: 1040, height: 700))
            created.titlebarAppearsTransparent = true
            created.titleVisibility = .hidden
            created.toolbar = NSToolbar(identifier: "SwiftSnipsHeader")
            created.toolbar?.showsBaselineSeparator = false
            created.toolbarStyle = .unified
            created.isMovableByWindowBackground = false
            created.isReleasedWhenClosed = false
            created.delegate = self
            created.center()
            window = created
        }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Without a window this app has nothing to show, so it must not stay frontmost:
    /// hiding hands the keyboard and the menu bar back to the app the user was in.
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        DispatchQueue.main.async { NSApp.hide(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }

    func applicationWillTerminate(_ notification: Notification) { model.keyboard.shutdown() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.session.hasUnsavedChanges else { return .terminateNow }
        showWindow()
        let alert = NSAlert()
        alert.messageText = "You have unsaved snippet changes."
        alert.informativeText = "Return to the library to save them, or quit and discard these edits."
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: "Discard and quit")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    // MARK: Menu bar

    /// No tooltip is set on the status item: the status is the first line of its menu.
    private func showStatus(_ status: ListenerStatus) {
        guard let button = statusItem?.button else { return }
        let symbol = status.needsAttention ? "exclamationmark.triangle" : "text.cursor"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.appearsDisabled = status != .ready && !status.needsAttention
        button.toolTip = nil
        button.setAccessibilityLabel("SwiftSnips, \(status.title)")
    }

    /// Builds the status menu from current state each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let keyboard = model.keyboard
        menu.removeAllItems()
        let statusTitle: String = {
            if keyboard.status == .secureInput, let app = keyboard.secureInputApp {
                return "Secure Input (\(app))"
            }
            return keyboard.status.title
        }()
        menu.addItem(withTitle: statusTitle, action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open snippet library…", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: keyboard.wantsExpansion ? "Pause expansion" : "Turn on expansion",
                     action: #selector(toggleExpansion), keyEquivalent: "").target = self
        let recover = menu.addItem(withTitle: "Recover keyboard listener", action: #selector(recoverListener), keyEquivalent: "")
        recover.target = self
        recover.isEnabled = keyboard.wantsExpansion
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit SwiftSnips", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleExpansion() {
        if model.keyboard.wantsExpansion { model.keyboard.stop(); return }
        model.turnOn()
        // Turning on from the menu can need the window: to grant access or to read why it did not start.
        if model.keyboard.status != .ready { showWindow() }
    }

    @objc private func recoverListener() { model.keyboard.recover() }
    @objc private func focusSearch() { model.focusSearch() }

    private func mainMenu() -> NSMenu {
        let menu = NSMenu()
        let appMenu = NSMenuItem()
        let submenu = NSMenu()
        submenu.addItem(withTitle: "About SwiftSnips", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        submenu.addItem(.separator())
        submenu.addItem(withTitle: "Quit SwiftSnips", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenu.submenu = submenu
        menu.addItem(appMenu)

        let fileItem = NSMenuItem()
        fileItem.title = "File"
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = file
        menu.addItem(fileItem)

        let editItem = NSMenuItem()
        editItem.title = "Edit"
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let find = edit.addItem(withTitle: "Find Shortcut…", action: #selector(focusSearch), keyEquivalent: "f")
        find.target = self
        editItem.submenu = edit
        menu.addItem(editItem)
        return menu
    }
}

func runCLI() throws -> Bool {
    let args = Array(CommandLine.arguments.dropFirst())
    if args == ["--version"] { print("SwiftSnips 0.1.0"); return true }
    if args == ["--status"] { try printStatus(); return true }
    if !args.isEmpty { throw SnippetError.invalid("Only --version and --status are supported. Manage snippets in the app.") }
    return false
}

/// Prints the running app's health report as JSON, with `running` showing whether that process is alive.
/// It reads `health.json` only; it never starts the listener.
func printStatus() throws {
    var report: [String: Any] = [:]
    if FileManager.default.fileExists(atPath: LibraryStore.standard.folder.path),
       let data = try LibraryStore.standard.loadDiagnostics(),
       let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
        report = saved
    }
    let pid = (report["processID"] as? NSNumber)?.int32Value
    report["running"] = pid.map { kill($0, 0) == 0 } ?? false
    let output = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    FileHandle.standardOutput.write(output + Data("\n".utf8))
}

do {
    if try !runCLI() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
} catch {
    FileHandle.standardError.write(Data("SwiftSnips: \(error.localizedDescription)\n".utf8))
    exit(1)
}
