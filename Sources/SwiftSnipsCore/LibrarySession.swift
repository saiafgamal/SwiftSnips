import Foundation

/// Where one snippet's editor stands against the saved library.
public enum EditorStatus: String, Equatable, Sendable { case clean, unsaved, saved }

/// Which subset of snippets the sidebar shows.
public enum SnippetFilter: String, Equatable, CaseIterable, Sendable {
    case all, active, inactive, unsaved

    public var title: String {
        switch self {
        case .all: "All"
        case .active: "Active"
        case .inactive: "Inactive"
        case .unsaved: "Unsaved"
        }
    }
}

/// A change to the saved library. The app writes `proposed(_:)` to disk, then calls `commit(_:)`.
public enum LibraryChange: Equatable, Sendable {
    case save(Snippet.ID)
    case add(Snippet)
    case delete(Snippet.ID)
}

/// The library window's editing state: saved snippets, unsaved drafts, selection, filter and search.
/// It does no file access, so every rule here can be tested without the app.
public struct LibrarySession: Equatable, Sendable {
    public private(set) var snippets: [Snippet]
    public private(set) var drafts: [Snippet.ID: Snippet] = [:]
    public private(set) var selectedID: Snippet.ID?
    public private(set) var search = ""
    public private(set) var filter: SnippetFilter = .all
    public private(set) var lastSavedID: Snippet.ID?

    public init(snippets: [Snippet] = []) {
        self.snippets = snippets
        selectedID = snippets.first?.id
    }

    // MARK: Reading

    public var isSearching: Bool { !search.isEmpty }
    public var isFiltered: Bool { isSearching || filter != .all }
    public var hasUnsavedChanges: Bool { !drafts.isEmpty }
    public var unsavedCount: Int { drafts.count }
    public var activeCount: Int { snippets.filter { $0.availability == .active }.count }
    public var inactiveCount: Int { snippets.filter { $0.availability != .active }.count }

    public var visible: [Snippet] {
        snippets.filter { snippet in
            matchesFilter(snippet) && matchesSearch(snippet)
        }
    }

    private func matchesFilter(_ snippet: Snippet) -> Bool {
        switch filter {
        case .all: true
        case .active: snippet.availability == .active
        case .inactive: snippet.availability != .active
        case .unsaved: drafts[snippet.id] != nil
        }
    }

    private func matchesSearch(_ snippet: Snippet) -> Bool {
        guard isSearching else { return true }
        return snippet.trigger.localizedCaseInsensitiveContains(search)
            || snippet.replacement.localizedCaseInsensitiveContains(search)
    }

    public func saved(_ id: Snippet.ID) -> Snippet? { snippets.first { $0.id == id } }

    /// The snippet as the editor shows it: the draft when there is one, otherwise the saved copy.
    public func working(_ id: Snippet.ID) -> Snippet? { drafts[id] ?? saved(id) }

    public func status(of id: Snippet.ID) -> EditorStatus {
        if drafts[id] != nil { return .unsaved }
        return lastSavedID == id ? .saved : .clean
    }

    /// Returns why saving `id` would fail validation, or `nil` when valid.
    public func validationError(for id: Snippet.ID) -> String? {
        guard drafts[id] != nil else { return nil }
        do {
            try LibraryValidation.validate(proposed(.save(id)))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func canSave(_ id: Snippet.ID) -> Bool {
        status(of: id) == .unsaved && validationError(for: id) == nil
    }

    // MARK: Editing

    public mutating func select(_ id: Snippet.ID?) {
        guard id != selectedID, id == nil || snippets.contains(where: { $0.id == id }) else { return }
        selectedID = id
        lastSavedID = nil
    }

    /// Steps selection forward or backward within `visible`, clamping at the edges.
    public mutating func selectAdjacent(offset: Int) {
        let shown = visible
        guard !shown.isEmpty, offset != 0 else { return }
        guard let selectedID, let index = shown.firstIndex(where: { $0.id == selectedID }) else {
            select(offset > 0 ? shown.first?.id : shown.last?.id)
            return
        }
        let target = max(0, min(shown.count - 1, index + offset))
        select(shown[target].id)
    }

    public mutating func setSearch(_ text: String) {
        guard text != search else { return }
        search = text
        keepSelectionVisible()
    }

    public mutating func setFilter(_ newFilter: SnippetFilter) {
        guard newFilter != filter else { return }
        filter = newFilter
        keepSelectionVisible()
    }

    private mutating func keepSelectionVisible() {
        let shown = visible
        if !shown.contains(where: { $0.id == selectedID }) { select(shown.first?.id) }
    }

    /// Records an edit. An edit that matches the saved copy clears the draft.
    public mutating func edit(_ snippet: Snippet) {
        guard let saved = saved(snippet.id) else { return }
        if lastSavedID == snippet.id { lastSavedID = nil }
        drafts[snippet.id] = snippet == saved ? nil : snippet
    }

    /// Reverts unsaved edits for a single snippet back to its saved version.
    public mutating func discardDraft(_ id: Snippet.ID) {
        drafts[id] = nil
        if lastSavedID == id { lastSavedID = nil }
        if filter == .unsaved && drafts.isEmpty { filter = .all }
        else { keepSelectionVisible() }
    }

    /// A new snippet with a trigger no saved snippet uses.
    public func newSnippet() -> Snippet {
        var suffix = 1
        while snippets.contains(where: { $0.trigger == "/new\(suffix)" }) { suffix += 1 }
        return Snippet(trigger: "/new\(suffix)", replacement: "")
    }

    /// A copy of `id` with a fresh identifier and unique trigger.
    public func duplicatedSnippet(from id: Snippet.ID) -> Snippet? {
        guard let original = working(id) else { return nil }
        let existing = Set(snippets.map(\.trigger))
        let base = original.trigger
        var suffix = 1
        var candidate = ""
        repeat {
            let tag = suffix == 1 ? "-copy" : "-copy\(suffix)"
            let maxBase = max(1, 128 - tag.count)
            candidate = String(base.prefix(maxBase)) + tag
            suffix += 1
        } while existing.contains(candidate)
        return Snippet(trigger: candidate, replacement: original.replacement,
                       variables: original.variables, enabled: original.enabled)
    }

    // MARK: Saving

    /// The library as it would be saved if `change` succeeds.
    public func proposed(_ change: LibraryChange) -> [Snippet] {
        switch change {
        case .save(let id):
            guard let draft = drafts[id] else { return snippets }
            return snippets.map { $0.id == id ? draft : $0 }
        case .add(let snippet): return snippets + [snippet]
        case .delete(let id): return snippets.filter { $0.id != id }
        }
    }

    /// Applies a change that has been written to disk.
    public mutating func commit(_ change: LibraryChange) {
        snippets = proposed(change)
        switch change {
        case .save(let id):
            drafts[id] = nil
            lastSavedID = id
            if filter == .unsaved && drafts.isEmpty { filter = .all }
            else { keepSelectionVisible() }
        case .add(let snippet):
            search = ""
            filter = .all
            selectedID = snippet.id
            lastSavedID = nil
        case .delete(let id):
            drafts[id] = nil
            if lastSavedID == id { lastSavedID = nil }
            if filter == .unsaved && drafts.isEmpty { filter = .all }
            if selectedID == id {
                selectedID = nil
                select(visible.first?.id)
            }
        }
    }
}
