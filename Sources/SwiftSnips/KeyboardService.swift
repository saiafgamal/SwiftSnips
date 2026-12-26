import AppKit
import Carbon
import Combine
import Darwin
import IOKit
import SwiftSnipsCore

/// Watches typing through a session event tap and replaces matched triggers.
///
/// State lives in three explicit machines:
/// - `conditions` → `status` (`ListenerStatus`): what the listener is doing and why.
/// - `tap` (`Tap`): whether the event tap exists.
/// - `gate` (`ExpansionGate`): whether an expansion is in flight and which input it is holding.
@MainActor
final class KeyboardService: ObservableObject {
    @Published private(set) var conditions = ListenerConditions(accessibilityGranted: AXIsProcessTrusted(),
                                                                secureInputActive: IsSecureEventInputEnabled())
    @Published private(set) var lastOutcome: ExpansionOutcome?
    @Published private(set) var expansions = 0
    @Published private(set) var recoveries = 0
    @Published private(set) var secureInputApp: String?
    @Published private(set) var secureInputPID: pid_t?

    var status: ListenerStatus { ListenerStatus(conditions) }
    var wantsExpansion: Bool { conditions.wantsExpansion }
    var detail: String { status.detail(wantsExpansion: wantsExpansion, lastOutcome: lastOutcome, secureInputApp: secureInputApp) }
    /// The choice saved by the last Turn on or Pause.
    static var savedIntent: Bool { UserDefaults.standard.bool(forKey: intentKey) }

    private enum Tap {
        case detached
        case attached(port: CFMachPort, source: CFRunLoopSource)
        case failed

        var state: TapState {
            switch self {
            case .detached: .detached
            case .attached: .attached
            case .failed: .failed
            }
        }
    }

    private var tap: Tap = .detached { didSet { setConditions { $0.tap = tap.state } } }
    private var gate = ExpansionGate<CGEvent>()
    private var matcher = TriggerMatcher()
    private var rendering: Task<Void, Never>?
    private var timer: Timer?
    private let clipboard = ClipboardLease()
    private var lastObserved = Date.distantPast
    private var lastRecovery = Date.distantPast
    private var lastDispatchMilliseconds: Double?
    private var lastInputHoldMilliseconds: Double?
    private var lastDiagnostics: (signature: Data, writtenAt: Date)?
    private let eventSource = CGEventSource(stateID: .privateState)
    private var observers: [NSObjectProtocol] = []
    private static let eventMarker: Int64 = 0x5357494654534E50
    private static let intentKey = "expansionEnabled"

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkHealth() }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.recover() }
            })
        }
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cancelPending() }
        })
    }

    func update(_ snippets: [Snippet]) { cancelPending(); matcher.update(snippets) }

    // MARK: Intent

    /// Records that the user wants expansion. If Accessibility access is missing,
    /// the listener attaches by itself as soon as access is granted.
    func start() { setIntent(true) }

    func stop() {
        cancelPending()
        setIntent(false)
    }

    func shutdown() {
        cancelPending()
        replay(gate.abandon())
        detach()
        clipboard.restoreNow()
    }

    func requestPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Rebuilds the event tap. Runs on wake, on session switch, when the tap stalls, and on request.
    func recover() {
        guard wantsExpansion, !gate.isExpanding else { return }
        cancelPending()
        detach()
        readSystemState()
        guard conditions.shouldAttachTap, !conditions.secureInputActive else { return }
        recoveries += 1
        lastRecovery = Date()
        attach()
    }

    private func setIntent(_ wanted: Bool) {
        UserDefaults.standard.set(wanted, forKey: Self.intentKey)
        setConditions { $0.wantsExpansion = wanted }
        checkHealth()
    }

    // MARK: Conditions

    /// Publishes only real changes, so observers are not woken every health check.
    private func setConditions(_ change: (inout ListenerConditions) -> Void) {
        var next = conditions
        change(&next)
        if next != conditions { conditions = next }
    }

    private func readSystemState() {
        let secure = IsSecureEventInputEnabled()
        let owner = secure ? Self.currentSecureInputOwner() : nil
        if secureInputApp != owner?.name { secureInputApp = owner?.name }
        if secureInputPID != owner?.pid { secureInputPID = owner?.pid }
        setConditions {
            $0.accessibilityGranted = AXIsProcessTrusted()
            $0.secureInputActive = secure
        }
    }

    private static func currentSecureInputOwner() -> (pid: pid_t, name: String)? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        guard let property = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              let users = property as? [[String: Any]] else { return nil }
        for user in users {
            guard let pidValue = user["kCGSSessionSecureInputPID"] as? NSNumber else { continue }
            let pid = pid_t(pidValue.int32Value)
            guard pid > 0 else { continue }
            if let appName = NSRunningApplication(processIdentifier: pid)?.localizedName, !appName.isEmpty {
                return (pid, appName)
            }
            var buffer = [CChar](repeating: 0, count: 256)
            let length = proc_name(pid, &buffer, UInt32(buffer.count))
            if length > 0 {
                let name = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if !name.isEmpty { return (pid, name) }
            }
            return (pid, "PID \(pid)")
        }
        return nil
    }

    /// Brings the tap in line with `conditions`. Runs every two seconds and after each change of intent.
    private func checkHealth() {
        defer { writeDiagnostics() }
        let wasSecure = conditions.secureInputActive
        readSystemState()
        // The tap must outlive an expansion in flight: it is holding the user's typing.
        guard !gate.isExpanding else { return }
        guard conditions.shouldAttachTap else { detach(); return }
        if conditions.secureInputActive { cancelPending(); return }
        if wasSecure { recover(); return }
        guard case .attached(let port, _) = tap else { attach(); return }
        if !CGEvent.tapIsEnabled(tap: port) { recover(); return }
        // An idle keyboard is healthy. Recover only when the hardware keyboard was used recently
        // but our callback has not observed a key for several seconds. Hardware state is used so
        // that keys posted by other apps, which never pass this tap, do not look like a stall.
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        if idle < 2, Date().timeIntervalSince(lastObserved) > 8,
           Date().timeIntervalSince(lastRecovery) > 15,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            recover()
        }
    }

    // MARK: Event tap

    private func attach() {
        if case .attached = tap { return }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                     eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            // This source is installed only on the main run loop.
            let suppress = MainActor.assumeIsolated {
                Unmanaged<KeyboardService>.fromOpaque(context).takeUnretainedValue().receive(type, event) == nil
            }
            return suppress ? nil : Unmanaged.passUnretained(event)
        }, userInfo: context)
        guard let port, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            tap = .failed
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        lastObserved = Date()
        tap = .attached(port: port, source: source)
    }

    private func detach() {
        if case .attached(let port, let source) = tap {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if tap.state != .detached { tap = .detached }
    }

    /// Abandons a match that has not pasted yet and forgets the typed prefix.
    private func cancelPending() {
        gate.invalidate()
        rendering?.cancel()
        matcher.reset()
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if wantsExpansion, case .attached(let port, _) = tap, !IsSecureEventInputEnabled(), AXIsProcessTrusted() {
                CGEvent.tapEnable(tap: port, enable: true)
                recoveries += 1
            }
            cancelPending()
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.eventMarker { return pass }
        if gate.isExpanding {
            // Held input is replayed after the paste so it lands after the expansion.
            if let copy = event.copy() { _ = gate.hold(copy) }
            return nil
        }
        guard wantsExpansion, !IsSecureEventInputEnabled() else { matcher.reset(); return pass }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            cancelPending()
            return pass
        }
        if type == .flagsChanged {
            if !event.flags.intersection([.maskCommand, .maskControl]).isEmpty { cancelPending() }
            return pass
        }
        guard type == .keyDown else { return pass }
        lastObserved = Date()
        gate.invalidate()
        rendering?.cancel()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              event.flags.intersection([.maskCommand, .maskControl]).isEmpty else {
            matcher.reset()
            return pass
        }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if key == 51 { matcher.backspace(); return pass }
        if [36, 48, 53, 76, 115, 116, 117, 119, 121, 123, 124, 125, 126].contains(key) {
            matcher.reset()
            return pass
        }
        guard let text = NSEvent(cgEvent: event)?.characters, let snippet = matcher.append(text) else { return pass }
        let application = NSWorkspace.shared.frontmostApplication
        let rendered: String
        do {
            rendered = try TemplateRenderer.render(snippet)
        } catch {
            lastOutcome = .failed(trigger: snippet.trigger, reason: error.localizedDescription)
            return pass
        }
        guard ExpansionPolicy.allows(rendered, in: application?.bundleIdentifier) else {
            lastOutcome = .blocked(trigger: snippet.trigger)
            return pass
        }
        let canSuppress = text.count == 1 && event.flags.intersection([.maskAlternate, .maskControl, .maskCommand]).isEmpty
        let plan = ExpansionPlan(
            triggerLength: snippet.trigger.count,
            triggeringKeyCharacters: text.count,
            canSuppressTriggeringKey: canSuppress,
            hasReplacement: !rendered.isEmpty
        )
        guard let token = gate.begin() else { return pass }
        let suppressedEvent = plan.suppressTriggeringKey ? event.copy() : nil
        let matchedAt = ProcessInfo.processInfo.systemUptime
        let pid = application?.processIdentifier
        rendering = Task { [weak self] in
            await self?.expand(
                trigger: snippet.trigger,
                text: rendered,
                plan: plan,
                suppressedEvent: suppressedEvent,
                token: token,
                application: pid,
                matchedAt: matchedAt
            )
        }
        return plan.suppressTriggeringKey ? nil : pass
    }

    // MARK: Expansion

    /// The only place an expansion ends: it always releases the gate, then records the outcome.
    private func expand(
        trigger: String,
        text: String,
        plan: ExpansionPlan,
        suppressedEvent: CGEvent?,
        token: UInt64,
        application: pid_t?,
        matchedAt: TimeInterval
    ) async {
        let outcome = await paste(
            trigger: trigger,
            text: text,
            plan: plan,
            suppressedEvent: suppressedEvent,
            token: token,
            application: application,
            matchedAt: matchedAt
        )
        finishExpansion(token)
        guard let outcome else {
            clipboard.restoreNow()
            return
        }
        lastOutcome = outcome
        if case .expanded = outcome {
            expansions += 1
            clipboard.restoreAfterPaste()
        } else {
            clipboard.restoreNow()
        }
    }

    /// Returns nil when the expansion was abandoned because the user moved on.
    private func paste(
        trigger: String,
        text: String,
        plan: ExpansionPlan,
        suppressedEvent: CGEvent?,
        token: UInt64,
        application: pid_t?,
        matchedAt: TimeInterval
    ) async -> ExpansionOutcome? {
        let holdStarted = ProcessInfo.processInfo.systemUptime
        func canContinue() -> Bool {
            !Task.isCancelled
                && gate.isCurrent(token)
                && wantsExpansion
                && !IsSecureEventInputEnabled()
                && NSWorkspace.shared.frontmostApplication?.processIdentifier == application
        }
        func restoreSuppressedKey() {
            guard let suppressedEvent else { return }
            suppressedEvent.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker)
            suppressedEvent.post(tap: .cgSessionEventTap)
        }

        guard canContinue() else {
            restoreSuppressedKey()
            return nil
        }

        // Write clipboard before backspacing so macOS pboard settles during the deletion window.
        if !text.isEmpty {
            do { try clipboard.write(text) }
            catch {
                restoreSuppressedKey()
                return .failed(trigger: trigger, reason: error.localizedDescription)
            }
        }

        if plan.preBackspaceMilliseconds > 0 {
            try? await Task.sleep(for: .milliseconds(plan.preBackspaceMilliseconds))
            guard canContinue() else {
                restoreSuppressedKey()
                return nil
            }
        }

        for index in 0..<plan.backspaces {
            postKey(51, down: true)
            if plan.keyHoldMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(plan.keyHoldMilliseconds))
            }
            postKey(51, down: false)
            if index + 1 < plan.backspaces, plan.betweenBackspacesMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(plan.betweenBackspacesMilliseconds))
            }
        }

        if !text.isEmpty {
            if plan.beforePasteMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(plan.beforePasteMilliseconds))
            }
            guard canContinue() else { return nil }
            postKey(9, down: true, flags: .maskCommand)
            if plan.pasteHoldMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(plan.pasteHoldMilliseconds))
            }
            postKey(9, down: false, flags: .maskCommand)
        }

        lastDispatchMilliseconds = (ProcessInfo.processInfo.systemUptime - matchedAt) * 1000
        // Keep a paste/input ordering margin so held typing (e.g. Return) lands after paste commits.
        if plan.afterPasteMilliseconds > 0 {
            try? await Task.sleep(for: .milliseconds(plan.afterPasteMilliseconds))
        }
        lastInputHoldMilliseconds = (ProcessInfo.processInfo.systemUptime - holdStarted) * 1000
        return .expanded(trigger: trigger)
    }

    private func postKey(_ key: CGKeyCode, down: Bool, flags: CGEventFlags = []) {
        let event = CGEvent(keyboardEventSource: eventSource, virtualKey: key, keyDown: down)
        event?.flags = flags
        event?.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker)
        event?.post(tap: .cgSessionEventTap)
    }

    private func finishExpansion(_ token: UInt64) {
        guard let held = gate.finish(token) else { return }
        replay(held)
        if !conditions.shouldAttachTap { detach() }
    }

    private func replay(_ held: [CGEvent]) {
        for event in held {
            // Replayed user input must still be eligible for subsequent triggers.
            event.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker + 1)
            event.post(tap: .cgSessionEventTap)
        }
    }

    // MARK: Diagnostics

    /// Writes `health.json` when something changed, and at least every 30 seconds as a heartbeat.
    private func writeDiagnostics() {
        let folder = LibraryStore.standard.folder
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        var listenerEnabled = false
        if case .attached(let port, _) = tap { listenerEnabled = CGEvent.tapIsEnabled(tap: port) }
        var report: [String: Any] = [
            "processID": ProcessInfo.processInfo.processIdentifier,
            "bundlePath": Bundle.main.bundleURL.path,
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            "status": status.rawValue, "state": status.title,
            "enabled": wantsExpansion, "accessibility": conditions.accessibilityGranted,
            "secureInput": conditions.secureInputActive, "listenerAttached": tap.state == .attached,
            "listenerEnabled": listenerEnabled,
            "expansions": expansions, "recoveries": recoveries, "injectionInProgress": gate.isExpanding
        ]
        report["lastOutcome"] = lastOutcome?.code
        report["lastDispatchMilliseconds"] = lastDispatchMilliseconds
        report["lastInputHoldMilliseconds"] = lastInputHoldMilliseconds
        report["secureInputApp"] = secureInputApp
        report["secureInputPID"] = secureInputPID.map { Int($0) }
        guard let signature = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) else { return }
        if let last = lastDiagnostics, last.signature == signature, Date().timeIntervalSince(last.writtenAt) < 30 { return }
        report["updatedAt"] = ISO8601DateFormatter().string(from: Date())
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? LibraryStore.standard.saveDiagnostics(data)
            lastDiagnostics = (signature, Date())
        }
    }
}
