import AppKit
import Combine
import ServiceManagement
import SwiftSnipsCore

/// Whether the library file could be read. Editing is offered only when it is `ready`,
/// so a damaged file is never replaced by an empty library.
enum LibraryAvailability: Equatable {
    case ready
    case unreadable(reason: String)
}

/// The one thing the window is asking the user. Two prompts cannot be open at once.
enum Prompt: Equatable {
    case notice(String)
    case confirmDelete(Snippet.ID)
}

/// Brief confirmation shown inline after copying a trigger or rendered expansion.
enum CopyFeedback: Equatable {
    case trigger(Snippet.ID)
    case replacement(Snippet.ID)
}

/// Programmatic focus target driven by keyboard shortcuts or creating a new snippet.
enum FocusRequest: Equatable {
    case search(Int)
    case trigger(Snippet.ID, Int)
}

/// The single interactive surface currently under the pointer.
enum HoverTarget: Equatable {
    case snippet(Snippet.ID)
    case filter(SnippetFilter)
    case control(String)
}

enum LaunchAtLogin: Equatable {
    case off, on, needsApproval

    static var current: LaunchAtLogin {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var session = LibrarySession()
    @Published private(set) var availability = LibraryAvailability.ready
    @Published private(set) var prompt: Prompt?
    @Published private(set) var launchAtLogin = LaunchAtLogin.current
    @Published var hoveredTarget: HoverTarget?
    @Published private(set) var copyFeedback: CopyFeedback?
    @Published private(set) var focusRequest: FocusRequest?
    @Published private(set) var sandboxText = ""
    @Published private(set) var sandboxExpandedTrigger: String?
    let keyboard = KeyboardService()
    let store = LibraryStore.standard
    private var copyResetTask: Task<Void, Never>?
    private var sandboxResetTask: Task<Void, Never>?
    private var focusCounter = 0

    init() { reload() }

    // MARK: Library

    func reload() {
        do {
            session = LibrarySession(snippets: try store.load().snippets)
            availability = .ready
        } catch {
            session = LibrarySession()
            availability = .unreadable(reason: error.localizedDescription)
        }
        keyboard.update(session.snippets)
    }

    var search: String {
        get { session.search }
        set { session.setSearch(newValue) }
    }

    var filter: SnippetFilter {
        get { session.filter }
        set { session.setFilter(newValue) }
    }

    func clearFilters() {
        session.setSearch("")
        session.setFilter(.all)
    }

    func select(_ id: Snippet.ID?) { session.select(id) }
    func selectAdjacent(_ offset: Int) { session.selectAdjacent(offset: offset) }
    func edit(_ snippet: Snippet) { session.edit(snippet) }
    func discardDraft(_ id: Snippet.ID) { session.discardDraft(id) }

    func add() {
        let created = session.newSnippet()
        apply(.add(created))
        if session.selectedID == created.id {
            focusTrigger(created.id)
        }
    }

    func duplicate(_ id: Snippet.ID) {
        guard let copy = session.duplicatedSnippet(from: id) else { return }
        apply(.add(copy))
        if session.selectedID == copy.id {
            focusTrigger(copy.id)
        }
    }

    func toggleEnabled(_ id: Snippet.ID) {
        guard var working = session.working(id), working.availability != .blockedLegacyShell else { return }
        let wasClean = session.status(of: id) != .unsaved
        working.enabled.toggle()
        session.edit(working)
        if wasClean && session.canSave(id) {
            apply(.save(id))
        }
    }

    func save(_ id: Snippet.ID) { apply(.save(id)) }
    func requestDelete(_ id: Snippet.ID) { prompt = .confirmDelete(id) }

    /// Each dialog clears only its own prompt, so dismissing one cannot swallow another.
    func dismissNotice() { if case .notice = prompt { prompt = nil } }
    func dismissDeleteConfirmation() { if case .confirmDelete = prompt { prompt = nil } }
    func delete(_ id: Snippet.ID) { apply(.delete(id)) }

    // MARK: Focus & clipboard helpers

    func focusSearch() {
        focusCounter += 1
        focusRequest = .search(focusCounter)
    }

    func focusTrigger(_ id: Snippet.ID) {
        focusCounter += 1
        focusRequest = .trigger(id, focusCounter)
    }

    func copyTrigger(_ id: Snippet.ID) {
        guard let snippet = session.working(id) else { return }
        writePasteboard(snippet.trigger)
        showCopyFeedback(.trigger(id))
    }

    func copyRendered(_ id: Snippet.ID) {
        guard let snippet = session.working(id) else { return }
        do {
            let rendered = try TemplateRenderer.render(snippet)
            writePasteboard(rendered)
            showCopyFeedback(.replacement(id))
        } catch {
            prompt = .notice(error.localizedDescription)
        }
    }

    private func writePasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func showCopyFeedback(_ feedback: CopyFeedback) {
        copyResetTask?.cancel()
        copyFeedback = feedback
        copyResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            if self?.copyFeedback == feedback { self?.copyFeedback = nil }
        }
    }

    /// Writes the change to disk first. Memory and the keyboard listener change only if that succeeds.
    private func apply(_ change: LibraryChange) {
        guard availability == .ready else { return }
        let proposed = session.proposed(change)
        do {
            if proposed != session.snippets { try store.save(SnippetLibrary(snippets: proposed)) }
            session.commit(change)
            keyboard.update(session.snippets)
        } catch { prompt = .notice(error.localizedDescription) }
    }

    // MARK: Expansion

    func turnOn() {
        guard !session.snippets.isEmpty else { prompt = .notice("Create a snippet first."); return }
        keyboard.start()
    }

    func toggleStatusAction() {
        switch keyboard.status {
        case .permissionNeeded:
            keyboard.requestPermission()
        case .listenerUnavailable:
            keyboard.recover()
        case .ready, .secureInput:
            keyboard.stop()
        case .paused:
            turnOn()
        }
    }

    // MARK: Live Sandbox

    func updateSandbox(_ next: String) {
        let grew = next.count > sandboxText.count
        sandboxText = next
        guard grew, let match = TriggerMatcher.matchSuffix(in: next, snippets: session.snippets) else { return }
        guard let rendered = try? TemplateRenderer.render(match) else { return }
        let prefixCount = max(0, next.count - match.trigger.count)
        sandboxText = String(next.prefix(prefixCount)) + rendered
        sandboxResetTask?.cancel()
        sandboxExpandedTrigger = match.trigger
        sandboxResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2200))
            guard !Task.isCancelled else { return }
            if self?.sandboxExpandedTrigger == match.trigger {
                self?.sandboxExpandedTrigger = nil
            }
        }
    }

    func clearSandbox() {
        sandboxResetTask?.cancel()
        sandboxText = ""
        sandboxExpandedTrigger = nil
    }

    /// Restores the choice saved by the last Turn on or Pause, without asking anything.
    func resumeExpansion() {
        if KeyboardService.savedIntent { keyboard.start() }
    }

    // MARK: Login item

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { prompt = .notice(error.localizedDescription) }
        launchAtLogin = .current
        if enabled && launchAtLogin != .on && prompt == nil {
            prompt = .notice("Approve SwiftSnips in System Settings → Login Items.")
        }
    }
}
