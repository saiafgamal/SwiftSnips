import SwiftUI
import SwiftSnipsCore

/// The library window. It keeps no state of its own: everything shown comes from
/// `AppModel` and `KeyboardService`, so the window can close and reopen without losing edits.
struct LibraryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var keyboard: KeyboardService

    var body: some View {
        let session = model.session
        let visible = session.visible
        NavigationSplitView {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Text(session.isSearching ? "\(visible.count) results" : "\(session.snippets.count) snippets")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                        if session.isSearching && visible.isEmpty {
                            Text("No shortcuts match this search.")
                                .font(.callout).foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                        }
                        ForEach(visible) { snippet in
                            Button { model.select(snippet.id) } label: {
                                sidebarRow(snippet, unsaved: session.status(of: snippet.id) == .unsaved)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .background(session.selectedID == snippet.id ? Color.accentColor.opacity(0.18) : .clear)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(session.selectedID == snippet.id ? .isSelected : [])
                        }
                    }
                }
                .id(session.search)
                Divider()
                HStack {
                    Button(action: model.add) { Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle()) }.help("New snippet")
                        .disabled(model.availability != .ready)
                    Button { if let id = session.selectedID { model.requestDelete(id) } } label: { Image(systemName: "minus").frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .disabled(session.selectedID == nil).help("Delete selected snippet")
                    Spacer()
                }.buttonStyle(.borderless).padding(12)
            }
            .searchable(text: $model.search, prompt: "Find a snippet")
            .navigationSplitViewColumnWidth(min: 230, ideal: 265, max: 350)
        } detail: {
            GeometryReader { detail in
                VStack(spacing: 0) {
                    HealthView(model: model, keyboard: keyboard)
                    Divider()
                    detailContent(session, visible: visible)
                }
                .frame(width: detail.size.width, height: detail.size.height, alignment: .top)
            }
        }
        .frame(minWidth: 820, minHeight: 590)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: model.add) { Label("New snippet", systemImage: "plus") }
                    .disabled(model.availability != .ready)
            }
            ToolbarItem(placement: .automatic) {
                Menu {
                    Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin != .off }, set: model.setLaunchAtLogin))
                    Button("Recover keyboard listener", action: keyboard.recover).disabled(!keyboard.wantsExpansion)
                    Button("Open library folder") { NSWorkspace.shared.open(model.store.folder) }
                    Divider()
                    Button("Quit SwiftSnips") { NSApplication.shared.terminate(nil) }
                } label: { Label("Settings", systemImage: "gearshape") }
            }
        }
        .alert("SwiftSnips", isPresented: Binding(get: { notice != nil }, set: { if !$0 { model.dismissNotice() } })) {
            Button("OK", action: model.dismissNotice)
        } message: { Text(notice ?? "") }
        // `presenting` hands the snippet to the button, so Delete acts on the snippet that was
        // confirmed even if SwiftUI dismisses the dialog before it runs the action.
        .confirmationDialog("Delete \(deletionTarget?.trigger ?? "this snippet")?",
                            isPresented: Binding(get: { deletionTarget != nil }, set: { if !$0 { model.dismissDeleteConfirmation() } }),
                            presenting: deletionTarget) { target in
            Button("Delete snippet", role: .destructive) { model.delete(target.id) }
        } message: { _ in Text("A copy of the library is kept in the Backups folder.") }
    }

    private var notice: String? {
        if case .notice(let text) = model.prompt { return text }
        return nil
    }

    private var deletionTarget: Snippet? {
        if case .confirmDelete(let id) = model.prompt { return model.session.saved(id) }
        return nil
    }

    @ViewBuilder
    private func detailContent(_ session: LibrarySession, visible: [Snippet]) -> some View {
        if case .unreadable(let reason) = model.availability {
            ContentUnavailableView {
                Label("The library could not be read", systemImage: "exclamationmark.triangle")
            } description: {
                Text("\(reason)\nYour file has not been changed. Fix or restore it from the Backups folder, then try again.")
            } actions: {
                Button("Try again", action: model.reload)
                Button("Open library folder") { NSWorkspace.shared.open(model.store.folder) }
            }
        } else if let id = session.selectedID, let snippet = session.working(id) {
            SnippetEditor(snippet: Binding(get: { model.session.working(id) ?? snippet }, set: model.edit),
                          status: session.status(of: id), save: { model.save(id) }).id(id)
        } else if session.isSearching && visible.isEmpty {
            ContentUnavailableView {
                Label("No matching shortcuts", systemImage: "magnifyingglass")
            } description: {
                Text("Try another search, or clear it to see all \(session.snippets.count) shortcuts.")
            } actions: {
                Button("Clear search") { model.search = "" }
            }
        } else {
            ContentUnavailableView {
                Label("Your shortcuts, your Mac", systemImage: "text.cursor")
            } description: {
                Text("Create a text or date shortcut. Shell commands are disabled.")
            } actions: {
                Button("New snippet", action: model.add)
            }
        }
    }

    private func sidebarRow(_ snippet: Snippet, unsaved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(snippet.trigger).font(.system(.body, design: .monospaced).weight(.semibold))
                Spacer()
                if unsaved {
                    Image(systemName: "pencil.circle").foregroundStyle(.secondary).help("Unsaved changes")
                        .accessibilityLabel("Unsaved changes")
                }
                switch snippet.availability {
                case .active: EmptyView()
                case .disabled: Image(systemName: "pause.circle").foregroundStyle(.secondary).accessibilityLabel("Disabled")
                case .blockedLegacyShell: Image(systemName: "terminal").foregroundStyle(.secondary).accessibilityLabel("Blocked shell snippet")
                }
            }
            Text(snippet.replacement.replacingOccurrences(of: "\n", with: " "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }.padding(.vertical, 4)
    }
}

private struct HealthView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var keyboard: KeyboardService

    var body: some View {
        let status = keyboard.status
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: symbol(status))
                    .font(.title2).foregroundStyle(status == .ready ? .green : status.needsAttention ? .orange : .secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.title).font(.headline)
                    Text(keyboard.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if status == .permissionNeeded {
                    Button("Allow Accessibility", action: keyboard.requestPermission).buttonStyle(.borderedProminent)
                } else if keyboard.wantsExpansion {
                    Button("Pause", action: keyboard.stop)
                } else {
                    Button("Turn on", action: model.turnOn).disabled(model.session.snippets.isEmpty).buttonStyle(.borderedProminent)
                }
            }
            if keyboard.expansions > 0 {
                Text("\(keyboard.expansions) expansions this session · \(keyboard.recoveries) listener recoveries")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(20)
    }

    private func symbol(_ status: ListenerStatus) -> String {
        switch status {
        case .ready: "checkmark.circle.fill"
        case .permissionNeeded, .listenerUnavailable: "exclamationmark.triangle.fill"
        case .secureInput: "lock.circle"
        case .paused: "pause.circle"
        }
    }
}

private struct SnippetEditor: View {
    @Binding var snippet: Snippet
    let status: EditorStatus
    let save: () -> Void

    var body: some View {
        VStack(spacing: 0) {
          ScrollView {
           VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Shortcut").font(.title2.weight(.semibold))
                Spacer()
                Toggle("Enabled", isOn: Binding(get: { snippet.availability == .active }, set: { snippet.enabled = $0 }))
                    .toggleStyle(.switch).controlSize(.small).disabled(snippet.availability == .blockedLegacyShell)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Trigger").font(.headline)
                TextField("/shortcut", text: $snippet.trigger).textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                Text("Expands as soon as you finish typing the trigger. Matching is case-sensitive.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Replacement").font(.headline)
                TextEditor(text: $snippet.replacement)
                    .font(.system(size: 14)).scrollContentBackground(.hidden)
                    .padding(8).background(.background)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                    .frame(height: 250)
            }
            if !snippet.variables.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Variables").font(.headline)
                    ForEach($snippet.variables) { $variable in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("{{\(variable.name)}}").font(.system(.callout, design: .monospaced)).frame(width: 120, alignment: .leading)
                            TextField(variable.kind == .date ? "%Y-%m-%d" : "Shell command", text: $variable.value)
                                .textFieldStyle(.roundedBorder)
                            Text(variable.kind == .date ? "Date" : "Shell").font(.caption).foregroundStyle(.secondary).frame(width: 35)
                        }
                    }
                    if snippet.availability == .blockedLegacyShell {
                        Text("This legacy shell snippet is blocked. SwiftSnips never executes commands. Create a text/date snippet to replace it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
           }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
          }
          Divider()
          HStack {
                Menu("Add variable") {
                    Button("Date") { addVariable(.date) }
                }.fixedSize()
                Spacer()
                switch status {
                case .clean: EmptyView()
                case .unsaved: Text("Unsaved changes").font(.callout).foregroundStyle(.secondary)
                case .saved: Text("Saved").font(.callout).foregroundStyle(.secondary)
                }
                Button("Save shortcut", action: save)
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(status != .unsaved)
          }.padding(20)
        }
    }

    private func addVariable(_ kind: SnippetVariable.Kind) {
        var index = 1
        while snippet.variables.contains(where: { $0.name == "value\(index)" }) { index += 1 }
        let name = "value\(index)"
        var edited = snippet
        edited.variables.append(.init(name: name, kind: kind, value: kind == .date ? "%Y-%m-%d" : "printf 'Hello'"))
        edited.replacement += "{{\(name)}}"
        snippet = edited
    }
}
