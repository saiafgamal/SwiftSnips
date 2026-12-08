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
    let keyboard = KeyboardService()
    let store = LibraryStore.standard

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

    func select(_ id: Snippet.ID?) { session.select(id) }
    func edit(_ snippet: Snippet) { session.edit(snippet) }
    func add() { apply(.add(session.newSnippet())) }
    func save(_ id: Snippet.ID) { apply(.save(id)) }
    func requestDelete(_ id: Snippet.ID) { prompt = .confirmDelete(id) }

    /// Each dialog clears only its own prompt, so dismissing one cannot swallow another.
    func dismissNotice() { if case .notice = prompt { prompt = nil } }
    func dismissDeleteConfirmation() { if case .confirmDelete = prompt { prompt = nil } }
    func delete(_ id: Snippet.ID) { apply(.delete(id)) }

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
