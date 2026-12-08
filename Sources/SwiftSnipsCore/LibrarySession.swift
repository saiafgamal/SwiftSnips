import Foundation

/// Where one snippet's editor stands against the saved library.
public enum EditorStatus: String, Equatable, Sendable { case clean, unsaved, saved }

/// A change to the saved library. The app writes `proposed(_:)` to disk, then calls `commit(_:)`.
public enum LibraryChange: Equatable, Sendable {
    case save(Snippet.ID)
    case add(Snippet)
    case delete(Snippet.ID)
}

/// The library window's editing state: saved snippets, unsaved drafts, selection and search.
/// It does no file access, so every rule here can be tested without the app.
public struct LibrarySession: Equatable, Sendable {
    public private(set) var snippets: [Snippet]
    public private(set) var drafts: [Snippet.ID: Snippet] = [:]
    public private(set) var selectedID: Snippet.ID?
    public private(set) var search = ""
    public private(set) var lastSavedID: Snippet.ID?

    public init(snippets: [Snippet] = []) {
        self.snippets = snippets
        selectedID = snippets.first?.id
    }

    // MARK: Reading

    public var isSearching: Bool { !search.isEmpty }
    public var hasUnsavedChanges: Bool { !drafts.isEmpty }

    public var visible: [Snippet] {
        guard isSearching else { return snippets }
        return snippets.filter {
            $0.trigger.localizedCaseInsensitiveContains(search) || $0.replacement.localizedCaseInsensitiveContains(search)
        }
    }

    public func saved(_ id: Snippet.ID) -> Snippet? { snippets.first { $0.id == id } }

    /// The snippet as the editor shows it: the draft when there is one, otherwise the saved copy.
    public func working(_ id: Snippet.ID) -> Snippet? { drafts[id] ?? saved(id) }

    public func status(of id: Snippet.ID) -> EditorStatus {
        if drafts[id] != nil { return .unsaved }
        return lastSavedID == id ? .saved : .clean
    }

    // MARK: Editing

    public mutating func select(_ id: Snippet.ID?) {
        guard id != selectedID, id == nil || snippets.contains(where: { $0.id == id }) else { return }
        selectedID = id
        lastSavedID = nil
    }

    public mutating func setSearch(_ text: String) {
        guard text != search else { return }
        search = text
        let shown = visible
        if !shown.contains(where: { $0.id == selectedID }) { select(shown.first?.id) }
    }

    /// Records an edit. An edit that matches the saved copy clears the draft.
    public mutating func edit(_ snippet: Snippet) {
        guard let saved = saved(snippet.id) else { return }
        if lastSavedID == snippet.id { lastSavedID = nil }
        drafts[snippet.id] = snippet == saved ? nil : snippet
    }

    /// A new snippet with a trigger no saved snippet uses.
    public func newSnippet() -> Snippet {
        var suffix = 1
        while snippets.contains(where: { $0.trigger == "/new\(suffix)" }) { suffix += 1 }
        return Snippet(trigger: "/new\(suffix)", replacement: "Your text here")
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
        case .add(let snippet):
            search = ""
            selectedID = snippet.id
            lastSavedID = nil
        case .delete(let id):
            drafts[id] = nil
            if lastSavedID == id { lastSavedID = nil }
            if selectedID == id {
                selectedID = nil
                select(visible.first?.id)
            }
        }
    }
}
