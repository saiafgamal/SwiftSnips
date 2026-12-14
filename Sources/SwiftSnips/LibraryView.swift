import AppKit
import SwiftUI
import SwiftSnipsCore

/// The library studio window. It keeps no view-local state: everything shown comes from
/// `AppModel` and `KeyboardService`, so closing and reopening never loses edits.
struct LibraryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var keyboard: KeyboardService
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let session = model.session
        let visible = session.visible
        VStack(spacing: 0) {
            TopChromeBar(model: model, keyboard: keyboard)

            if keyboard.status.needsAttention || keyboard.status == .secureInput {
                AttentionCallout(keyboard: keyboard)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            HStack(spacing: 12) {
                TokenIndexPane(model: model, session: session, visible: visible)
                    .frame(width: 306)

                StudioWorkspacePane(model: model, session: session, visible: visible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Surface.canvas(colorScheme))
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 860, minHeight: 580)
        .background(keyboardShortcuts(session: session))
        .alert("SwiftSnips", isPresented: Binding(get: { notice != nil }, set: { if !$0 { model.dismissNotice() } })) {
            Button("OK", action: model.dismissNotice)
        } message: {
            Text(notice ?? "")
        }
        // `presenting` hands the snippet to the button, so Delete acts on the snippet that was
        // confirmed even if SwiftUI dismisses the dialog before it runs the action.
        .confirmationDialog("Delete \(deletionTarget?.trigger ?? "this shortcut")?",
                            isPresented: Binding(get: { deletionTarget != nil }, set: { if !$0 { model.dismissDeleteConfirmation() } }),
                            presenting: deletionTarget) { target in
            Button("Delete shortcut", role: .destructive) { model.delete(target.id) }
        } message: { _ in
            Text("A backup of your library is saved automatically in the Backups folder.")
        }
    }

    private var notice: String? {
        if case .notice(let text) = model.prompt { return text }
        return nil
    }

    private var deletionTarget: Snippet? {
        if case .confirmDelete(let id) = model.prompt { return model.session.saved(id) }
        return nil
    }

    private func keyboardShortcuts(session: LibrarySession) -> some View {
        Group {
            Button("") { model.focusSearch() }
                .keyboardShortcut("k", modifiers: .command)
            Button("") { model.selectAdjacent(-1) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button("") { model.selectAdjacent(1) }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Button("") { if let id = session.selectedID { model.duplicate(id) } }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(session.selectedID == nil || model.availability != .ready)
            Button("") { if let id = session.selectedID { model.requestDelete(id) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(session.selectedID == nil)
        }
        .labelsHidden()
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Unified Frameless Header Chrome

private struct TopChromeBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var keyboard: KeyboardService
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 12) {
                // Leading optical clearance for macOS traffic lights.
                HStack(spacing: 10) {
                    Text("SwiftSnips")
                        .font(.system(size: 13.5, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(.primary.opacity(0.9))

                    statusPill
                }
                .padding(.leading, 82)

                Spacer(minLength: 8)

                commandSearchField
                    .frame(maxWidth: 340)

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    newButton
                    settingsMenu
                }
                .padding(.trailing, 14)
            }
        }
        .frame(height: 52)
    }

    private var statusPill: some View {
        let status = keyboard.status
        let hovered = model.hoveredTarget == .control("status-pill")
        let tint: Color = {
            switch status {
            case .ready: .green
            case .secureInput: .blue
            case .paused: .secondary
            case .permissionNeeded, .listenerUnavailable: .orange
            }
        }()
        let label: String = {
            switch status {
            case .ready: return "Active"
            case .paused: return "Paused"
            case .secureInput:
                if let app = keyboard.secureInputApp { return "Secure Input · \(app)" }
                return "Secure Input"
            case .permissionNeeded: return "Permission Needed"
            case .listenerUnavailable: return "Recover Listener"
            }
        }()

        return Button(action: model.toggleStatusAction) {
            HStack(spacing: 6) {
                ZStack {
                    if status == .ready {
                        Circle()
                            .fill(tint.opacity(0.26))
                            .frame(width: 12, height: 12)
                    }
                    Circle()
                        .fill(tint)
                        .frame(width: 6.5, height: 6.5)
                }

                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(status.needsAttention ? tint : .primary)

                if status == .ready && keyboard.expansions > 0 {
                    Text("· \(keyboard.expansions)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(status.needsAttention
                          ? Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.12)
                          : (hovered ? Surface.hover(colorScheme) : Surface.pill(colorScheme)))
            )
            .overlay(
                Capsule()
                    .strokeBorder(status.needsAttention ? Color.orange.opacity(0.35) : Surface.border(colorScheme), lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(TactileButtonStyle(pressScale: 0.96))
        .help("\(status.title): \(keyboard.detail)\nClick to \(keyboard.wantsExpansion ? "pause" : "turn on").")
        .onHover { isOver in
            model.hoveredTarget = isOver ? .control("status-pill") : (hovered ? nil : model.hoveredTarget)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: status)
    }

    private var commandSearchField: some View {
        let focusToken: Int? = {
            if case .search(let token) = model.focusRequest { return token }
            return nil
        }()
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            FocusableTextField(
                text: $model.search,
                placeholder: "Search triggers or text…",
                font: .systemFont(ofSize: 12.5),
                focusToken: focusToken,
                selectAllOnFocus: true,
                onEscape: { model.search = "" },
                onMoveUp: { model.selectAdjacent(-1) },
                onMoveDown: { model.selectAdjacent(1) }
            )
            .frame(height: 18)

            if model.session.isSearching {
                Button { model.search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear search (Esc)")
            } else {
                Text("⌘K")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Surface.pill(colorScheme), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Surface.well(colorScheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Surface.border(colorScheme), lineWidth: 1)
        )
    }

    private var newButton: some View {
        let hovered = model.hoveredTarget == .control("top-new")
        let disabled = model.availability != .ready
        return Button(action: model.add) {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                Text("New")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.white))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(disabled
                          ? Surface.pill(colorScheme)
                          : Color.accentColor.opacity(hovered ? 0.92 : 1.0))
                    .shadow(color: disabled ? .clear : Color.accentColor.opacity(0.28), radius: 5, x: 0, y: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(TactileButtonStyle(pressScale: 0.96))
        .disabled(disabled)
        .keyboardShortcut("n", modifiers: .command)
        .help("Create a new shortcut (⌘N)")
        .onHover { isOver in
            model.hoveredTarget = isOver ? .control("top-new") : (hovered ? nil : model.hoveredTarget)
        }
    }

    private var settingsMenu: some View {
        let hovered = model.hoveredTarget == .control("top-settings")
        return Menu {
            Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin != .off }, set: model.setLaunchAtLogin))
            Divider()
            Button(keyboard.wantsExpansion ? "Pause expansion" : "Turn on expansion", action: model.toggleStatusAction)
            Button("Recover keyboard listener", action: keyboard.recover)
                .disabled(!keyboard.wantsExpansion)
            Divider()
            Button("Reload library", action: model.reload)
            Button("Open library folder") { NSWorkspace.shared.open(model.store.folder) }
            Divider()
            Button("Quit SwiftSnips") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovered ? .primary : .secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 30, height: 30)
        .background(
            hovered ? Surface.hover(colorScheme) : Surface.pill(colorScheme),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Surface.border(colorScheme), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help("Settings & diagnostics")
        .onHover { isOver in
            model.hoveredTarget = isOver ? .control("top-settings") : (hovered ? nil : model.hoveredTarget)
        }
    }
}

// MARK: - Conditional Attention Strip (only when action is required)

private struct AttentionCallout: View {
    @ObservedObject var keyboard: KeyboardService
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let status = keyboard.status
        let isSecure = status == .secureInput
        let accent: Color = isSecure ? .blue : .orange
        let heading: String = {
            if isSecure, let app = keyboard.secureInputApp {
                if let pid = keyboard.secureInputPID { return "Paused by Secure Input — \(app) (PID \(pid))" }
                return "Paused by Secure Input — \(app)"
            }
            return status.title
        }()

        HStack(spacing: 12) {
            Image(systemName: isSecure ? "lock.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(heading)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(keyboard.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)

            if status == .permissionNeeded {
                Button("Allow Accessibility", action: keyboard.requestPermission)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else if status == .listenerUnavailable {
                Button("Recover Listener", action: keyboard.recover)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(accent.opacity(colorScheme == .dark ? 0.13 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(accent.opacity(0.32), lineWidth: 1)
        )
    }
}

// MARK: - Left Token Index & Built-in Live Sandbox

private struct TokenIndexPane: View {
    @ObservedObject var model: AppModel
    let session: LibrarySession
    let visible: [Snippet]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            filterHeader

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if visible.isEmpty {
                            emptyIndexState
                        } else {
                            ForEach(visible) { snippet in
                                TokenRow(model: model, snippet: snippet, session: session)
                                    .id(snippet.id)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onChange(of: session.selectedID) { _, newID in
                    guard let newID else { return }
                    if reduceMotion {
                        proxy.scrollTo(newID, anchor: .center)
                    } else {
                        withAnimation(.easeOut(duration: 0.16)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }

            liveSandboxBar
        }
    }

    private var filterHeader: some View {
        let filters: [SnippetFilter] = {
            var list: [SnippetFilter] = [.all, .active]
            if session.inactiveCount > 0 || session.filter == .inactive { list.append(.inactive) }
            if session.hasUnsavedChanges || session.filter == .unsaved { list.append(.unsaved) }
            return list
        }()

        return HStack(spacing: 4) {
            ForEach(filters, id: \.self) { item in
                let selected = session.filter == item
                let hovered = model.hoveredTarget == .filter(item)
                let count = filterCount(item)

                Button { model.filter = item } label: {
                    HStack(spacing: 4) {
                        if item == .unsaved {
                            Circle().fill(Color.orange).frame(width: 5, height: 5)
                        }
                        Text(item.title)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        if count > 0 && (item == .all || item == .unsaved || selected) {
                            Text("\(count)")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(selected ? .secondary : .tertiary)
                        }
                    }
                    .foregroundStyle(selected ? .primary : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(selected ? Surface.selectedRow(colorScheme) : (hovered ? Surface.hover(colorScheme) : .clear))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(selected ? Surface.border(colorScheme) : .clear, lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(TactileButtonStyle(pressScale: 0.96))
                .onHover { isOver in
                    model.hoveredTarget = isOver ? .filter(item) : (hovered ? nil : model.hoveredTarget)
                }
            }
            Spacer(minLength: 0)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: session.filter)
    }

    private func filterCount(_ item: SnippetFilter) -> Int {
        switch item {
        case .all: session.snippets.count
        case .active: session.activeCount
        case .inactive: session.inactiveCount
        case .unsaved: session.unsavedCount
        }
    }

    private var emptyIndexState: some View {
        VStack(spacing: 8) {
            Image(systemName: session.isFiltered ? "magnifyingglass" : "text.cursor")
                .font(.system(size: 18))
                .foregroundStyle(.tertiary)
            Text(session.isFiltered ? "No matching shortcuts" : "No shortcuts yet")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            if session.isFiltered {
                Button("Reset filters", action: model.clearFilters)
                    .buttonStyle(.link)
                    .font(.system(size: 12))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    private var liveSandboxBar: some View {
        let matched = model.sandboxExpandedTrigger
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: matched != nil ? "checkmark.circle.fill" : "bolt.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(matched != nil ? .green : .secondary)

                Text(matched.map { "Expanded \($0)" } ?? "Live Test")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(matched != nil ? .green : .secondary)

                Spacer()

                if !model.sandboxText.isEmpty {
                    Button("Clear", action: model.clearSandbox)
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 2)

            FocusableTextField(
                text: Binding(get: { model.sandboxText }, set: model.updateSandbox),
                placeholder: "Type any saved trigger to test…",
                font: .systemFont(ofSize: 12.5),
                onEscape: model.clearSandbox
            )
            .frame(height: 18)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Surface.well(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(matched != nil ? Color.green.opacity(0.45) : Surface.border(colorScheme), lineWidth: 1)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: matched)
    }
}

private struct TokenRow: View {
    @ObservedObject var model: AppModel
    let snippet: Snippet
    let session: LibrarySession
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isSelected = session.selectedID == snippet.id
        let isHovered = model.hoveredTarget == .snippet(snippet.id)
        let working = session.working(snippet.id) ?? snippet
        let unsaved = session.status(of: snippet.id) == .unsaved
        let dimmed = working.availability != .active
        let copied = model.copyFeedback == .replacement(snippet.id)
        let preview = working.replacement
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)

        HStack(spacing: 0) {
            Button {
                model.select(snippet.id)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        KeycapBadge(text: working.trigger, highlighted: isSelected, dimmed: dimmed, size: 12)

                        Spacer(minLength: 4)

                        if working.variables.contains(where: { $0.kind == .date }) {
                            Image(systemName: "calendar")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .help("Dynamic date snippet")
                        }

                        switch working.availability {
                        case .active:
                            EmptyView()
                        case .disabled:
                            Text("Off")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 2)
                                .background(Surface.pill(colorScheme), in: Capsule())
                        case .blockedLegacyShell:
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .help("Blocked legacy shell snippet")
                        }

                        if unsaved {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6.5, height: 6.5)
                                .help("Unsaved changes")
                        }

                        if (isHovered || copied) && working.availability != .blockedLegacyShell {
                            Button {
                                model.copyRendered(snippet.id)
                            } label: {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(copied ? .green : .secondary)
                                    .frame(width: 22, height: 22)
                                    .background(
                                        copied ? Color.green.opacity(0.14) : Surface.pill(colorScheme),
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(TactileButtonStyle(pressScale: 0.9))
                            .help(copied ? "Copied" : "Copy expanded text")
                        }
                    }

                    Text(preview.isEmpty ? "Empty expansion" : preview)
                        .font(.system(size: 12))
                        .foregroundStyle(preview.isEmpty ? .tertiary : .secondary)
                        .italic(preview.isEmpty)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .opacity(dimmed ? 0.68 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isSelected ? Surface.selectedRow(colorScheme) : (isHovered ? Surface.hover(colorScheme) : .clear))
                        .shadow(color: isSelected ? Surface.cardShadow(colorScheme).opacity(0.45) : .clear, radius: 4, x: 0, y: 1.5)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(isSelected ? Surface.border(colorScheme) : .clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(TactileButtonStyle(pressScale: 0.985))
        }
        .onHover { isOver in
            model.hoveredTarget = isOver ? .snippet(snippet.id) : (isHovered ? nil : model.hoveredTarget)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Copy Trigger") { model.copyTrigger(snippet.id) }
            if working.availability != .blockedLegacyShell {
                Button("Copy Expanded Text") { model.copyRendered(snippet.id) }
            }
            Divider()
            if working.availability != .blockedLegacyShell {
                Button(working.enabled ? "Disable Shortcut" : "Enable Shortcut") {
                    model.toggleEnabled(snippet.id)
                }
            }
            Button("Duplicate") { model.duplicate(snippet.id) }
            if unsaved {
                Button("Discard Unsaved Changes") { model.discardDraft(snippet.id) }
            }
            Divider()
            Button("Delete…", role: .destructive) { model.requestDelete(snippet.id) }
        }
    }
}

// MARK: - Right Floating Studio Card

private struct StudioWorkspacePane: View {
    @ObservedObject var model: AppModel
    let session: LibrarySession
    let visible: [Snippet]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if case .unreadable(let reason) = model.availability {
                emptyCard(
                    symbol: "exclamationmark.triangle",
                    title: "Library could not be read",
                    message: "\(reason)\nYour file was untouched. Restore it from Backups, then reload.",
                    primaryTitle: "Reload Library",
                    primaryAction: model.reload,
                    secondaryTitle: "Open Folder",
                    secondaryAction: { NSWorkspace.shared.open(model.store.folder) }
                )
            } else if let id = session.selectedID, let snippet = session.working(id) {
                SnippetStudioCard(
                    model: model,
                    snippet: Binding(get: { model.session.working(id) ?? snippet }, set: model.edit),
                    status: session.status(of: id),
                    validationError: session.validationError(for: id),
                    canSave: session.canSave(id),
                    save: { model.save(id) },
                    discard: { model.discardDraft(id) },
                    duplicate: { model.duplicate(id) },
                    requestDelete: { model.requestDelete(id) }
                )
                .id(id)
            } else if session.isFiltered && visible.isEmpty {
                emptyCard(
                    symbol: "magnifyingglass",
                    title: "No matching shortcuts",
                    message: "Nothing matches your current search or filter across \(session.snippets.count) shortcuts.",
                    primaryTitle: "Reset Filters",
                    primaryAction: model.clearFilters
                )
            } else {
                emptyCard(
                    symbol: "text.cursor",
                    title: "Your shortcuts, your Mac",
                    message: "Turn short triggers like /em or :date into full text anywhere you type.",
                    primaryTitle: "Create First Shortcut",
                    primaryAction: model.add
                )
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Surface.card(colorScheme))
                .shadow(color: Surface.cardShadow(colorScheme), radius: 14, x: 0, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Surface.border(colorScheme), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func emptyCard(
        symbol: String,
        title: String,
        message: String,
        primaryTitle: String,
        primaryAction: @escaping () -> Void,
        secondaryTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(Surface.pill(colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Surface.subtleBorder(colorScheme), lineWidth: 1)
                )

            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }

            HStack(spacing: 10) {
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(.borderedProminent)
                if let secondaryTitle, let secondaryAction {
                    Button(secondaryTitle, action: secondaryAction)
                        .buttonStyle(.bordered)
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SnippetStudioCard: View {
    @ObservedObject var model: AppModel
    @Binding var snippet: Snippet
    let status: EditorStatus
    let validationError: String?
    let canSave: Bool
    let save: () -> Void
    let discard: () -> Void
    let duplicate: () -> Void
    let requestDelete: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let quickPrefixes = ["/", ":", ";"]

    var body: some View {
        VStack(spacing: 0) {
            heroFlowHeader

            Divider().opacity(0.5)

            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if snippet.availability == .blockedLegacyShell {
                            legacyShellCallout
                        }

                        triggerBlock

                        expansionBlock(minHeight: snippet.variables.isEmpty ? max(220, geo.size.height - 230) : 175)

                        if !snippet.variables.isEmpty {
                            variablesBlock
                            if !snippet.hasShell {
                                liveOutputPreviewBlock
                            }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Divider().opacity(0.5)

            cardFooter
        }
    }

    // MARK: Hero Trigger -> Output Flow Header

    private var heroFlowHeader: some View {
        let copiedOutput = model.copyFeedback == .replacement(snippet.id)
        let previewText: String = {
            if snippet.hasShell { return "Blocked legacy shell" }
            let rendered = (try? TemplateRenderer.render(snippet)) ?? snippet.replacement
            let flat = rendered
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
            return flat.isEmpty ? "Empty expansion" : flat
        }()

        return HStack(spacing: 10) {
            HStack(spacing: 8) {
                KeycapBadge(
                    text: snippet.trigger,
                    highlighted: snippet.availability == .active,
                    dimmed: snippet.availability != .active,
                    size: 13
                )

                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)

                Text(previewText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(snippet.hasShell ? .orange : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 260, alignment: .leading)

                statePill
            }

            Spacer(minLength: 10)

            Toggle("Active", isOn: Binding(
                get: { snippet.availability == .active },
                set: { snippet.enabled = $0 }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .help(snippet.enabled ? "Shortcut is active" : "Shortcut is paused")
            .disabled(snippet.availability == .blockedLegacyShell)

            Divider().frame(height: 16).opacity(0.5)

            HStack(spacing: 4) {
                if snippet.availability != .blockedLegacyShell {
                    cardIconButton(
                        id: "studio-copy",
                        symbol: copiedOutput ? "checkmark" : "doc.on.doc",
                        tint: copiedOutput ? .green : nil,
                        help: copiedOutput ? "Copied expansion" : "Copy expanded text"
                    ) {
                        model.copyRendered(snippet.id)
                    }
                }
                cardIconButton(
                    id: "studio-duplicate",
                    symbol: "plus.square.on.square",
                    help: "Duplicate shortcut (⌘D)",
                    action: duplicate
                )
                cardIconButton(
                    id: "studio-delete",
                    symbol: "trash",
                    destructive: true,
                    help: "Delete shortcut (⌘⌫)",
                    action: requestDelete
                )
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 56)
        .background(
            LinearGradient(
                colors: [Surface.topHighlight(colorScheme), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 1),
            alignment: .top
        )
    }

    @ViewBuilder
    private var statePill: some View {
        if snippet.availability == .blockedLegacyShell {
            badge("Blocked", color: .orange, dot: false)
        } else if status == .unsaved {
            badge("Unsaved", color: .orange, dot: true)
        } else if status == .saved {
            badge("Saved", color: .green, dot: false)
        } else if snippet.availability == .disabled {
            badge("Paused", color: .secondary, dot: false)
        }
    }

    private func badge(_ title: String, color: Color, dot: Bool) -> some View {
        HStack(spacing: 4) {
            if dot { Circle().fill(color).frame(width: 5, height: 5) }
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(color.opacity(0.13), in: Capsule())
    }

    private func cardIconButton(
        id: String,
        symbol: String,
        tint: Color? = nil,
        destructive: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = model.hoveredTarget == .control(id)
        let fg: Color = {
            if let tint { return tint }
            if destructive && hovered { return .red }
            return hovered ? .primary : .secondary
        }()
        let bg: Color = {
            if destructive && hovered { return Color.red.opacity(0.12) }
            if hovered { return Surface.hover(colorScheme) }
            return .clear
        }()

        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(fg)
                .frame(width: 28, height: 28)
                .background(bg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(TactileButtonStyle(pressScale: 0.92))
        .help(help)
        .onHover { isOver in
            model.hoveredTarget = isOver ? .control(id) : (hovered ? nil : model.hoveredTarget)
        }
    }

    // MARK: Legacy Shell Callout

    private var legacyShellCallout: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 16))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("Legacy shell snippet blocked")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("SwiftSnips blocks shell commands for safety. Remove the shell variable to convert this into a normal text shortcut.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Remove Shell Variable") {
                var edited = snippet
                let shellNames = Set(edited.variables.filter { $0.kind == .shell }.map(\.name))
                edited.variables.removeAll { $0.kind == .shell }
                for name in shellNames {
                    edited.replacement = edited.replacement.replacingOccurrences(of: "{{\(name)}}", with: "")
                }
                snippet = edited
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color.orange.opacity(colorScheme == .dark ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: Trigger Block

    private var triggerBlock: some View {
        let focusToken: Int? = {
            if case .trigger(let targetID, let token) = model.focusRequest, targetID == snippet.id {
                return token
            }
            return nil
        }()
        let copiedTrigger = model.copyFeedback == .trigger(snippet.id)
        let copyHovered = model.hoveredTarget == .control("copy-trigger")
        let hasTriggerIssue = snippet.trigger.isEmpty || snippet.trigger.count > 128
            || (validationError?.localizedCaseInsensitiveContains("trigger") == true)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                sectionTitle("TRIGGER")

                HStack(spacing: 4) {
                    ForEach(Self.quickPrefixes, id: \.self) { prefix in
                        let active = snippet.trigger.hasPrefix(prefix)
                        Button {
                            applyPrefix(prefix)
                        } label: {
                            Text(prefix)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(active ? .primary : .tertiary)
                                .frame(width: 20, height: 18)
                                .background(
                                    active ? Surface.pill(colorScheme) : .clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(active ? Surface.border(colorScheme) : Surface.subtleBorder(colorScheme), lineWidth: 1)
                                )
                        }
                        .buttonStyle(TactileButtonStyle(pressScale: 0.92))
                        .help("Start trigger with \(prefix)")
                    }
                }

                Spacer()

                Text("\(snippet.trigger.count) / 128")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(snippet.trigger.count > 128 ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary))
            }

            HStack(spacing: 8) {
                FocusableTextField(
                    text: $snippet.trigger,
                    placeholder: "/shortcut",
                    font: .monospacedSystemFont(ofSize: 15, weight: .medium),
                    focusToken: focusToken,
                    selectAllOnFocus: true
                )
                .frame(height: 22)

                Button {
                    model.copyTrigger(snippet.id)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copiedTrigger ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                        if copiedTrigger {
                            Text("Copied")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(copiedTrigger ? .green : (copyHovered ? .primary : .secondary))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        copiedTrigger ? Color.green.opacity(0.13) : (copyHovered ? Surface.hover(colorScheme) : .clear),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(TactileButtonStyle(pressScale: 0.94))
                .disabled(snippet.trigger.isEmpty)
                .help("Copy trigger")
                .onHover { isOver in
                    model.hoveredTarget = isOver ? .control("copy-trigger") : (copyHovered ? nil : model.hoveredTarget)
                }
            }
            .padding(.leading, 13)
            .padding(.trailing, 7)
            .padding(.vertical, 8)
            .background(Surface.well(colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hasTriggerIssue ? Color.red.opacity(0.75) : Surface.border(colorScheme), lineWidth: 1)
            )

            if hasTriggerIssue, let validationError {
                inlineError(validationError)
            }
        }
    }

    private func applyPrefix(_ prefix: String) {
        var edited = snippet
        if edited.trigger.hasPrefix(prefix) { return }
        if let first = edited.trigger.first, Self.quickPrefixes.contains(String(first)) {
            edited.trigger = prefix + edited.trigger.dropFirst()
        } else {
            edited.trigger = prefix + edited.trigger
        }
        snippet = edited
    }

    // MARK: Expansion Block

    private func expansionBlock(minHeight: CGFloat) -> some View {
        let chars = snippet.replacement.count
        let lines = snippet.replacement.isEmpty ? 0 : snippet.replacement.components(separatedBy: "\n").count
        let now = Date()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                sectionTitle("EXPANSION")

                Spacer()

                Text(lines <= 1 ? "\(chars) chars" : "\(lines) lines · \(chars) chars")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)

                let dateHovered = model.hoveredTarget == .control("insert-date")
                Menu {
                    ForEach(DateFormatPreset.all) { preset in
                        let sample = (try? TemplateRenderer.formatDate(now, format: preset.format)) ?? preset.format
                        Button("\(preset.label)  —  \(sample)") {
                            addDateVariable(format: preset.format)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar.badge.plus")
                            .font(.system(size: 11, weight: .medium))
                        Text("Insert Date")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(dateHovered ? .primary : .secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    dateHovered ? Surface.hover(colorScheme) : Surface.pill(colorScheme),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Surface.border(colorScheme), lineWidth: 1)
                )
                .disabled(snippet.variables.count >= 16)
                .help("Insert a live dynamic date token")
                .onHover { isOver in
                    model.hoveredTarget = isOver ? .control("insert-date") : (dateHovered ? nil : model.hoveredTarget)
                }
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $snippet.replacement)
                    .font(.system(size: 13.5))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 9)
                    .frame(minHeight: minHeight)

                if snippet.replacement.isEmpty {
                    Text("Write what this shortcut expands into…")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .allowsHitTesting(false)
                }
            }
            .background(Surface.well(colorScheme), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Surface.border(colorScheme), lineWidth: 1)
            )
        }
    }

    // MARK: Variables & Live Output Preview

    private var variablesBlock: some View {
        let now = Date()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                sectionTitle("DYNAMIC TOKENS")
                Text("\(snippet.variables.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1)
                    .background(Surface.pill(colorScheme), in: Capsule())
                Spacer()
            }

            VStack(spacing: 6) {
                ForEach(Array(snippet.variables.enumerated()), id: \.element.id) { index, variable in
                    variableTokenRow(index: index, variable: variable, now: now)
                }
            }
        }
    }

    private func variableTokenRow(index: Int, variable: SnippetVariable, now: Date) -> some View {
        let removeID = "remove-var-\(variable.id)"
        let removeHovered = model.hoveredTarget == .control(removeID)
        let formatBinding = Binding<String>(
            get: { index < snippet.variables.count ? snippet.variables[index].value : "" },
            set: { newValue in
                guard index < snippet.variables.count else { return }
                var edited = snippet
                edited.variables[index].value = newValue
                snippet = edited
            }
        )
        let sample = variable.kind == .date ? (try? TemplateRenderer.formatDate(now, format: variable.value)) : nil

        return HStack(spacing: 8) {
            Button {
                var edited = snippet
                edited.replacement += "{{\(variable.name)}}"
                snippet = edited
            } label: {
                Text("{{\(variable.name)}}")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(variable.kind == .shell ? .orange : .primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(Surface.pill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Surface.subtleBorder(colorScheme), lineWidth: 1)
                    )
            }
            .buttonStyle(TactileButtonStyle(pressScale: 0.95))
            .help("Click to append {{\(variable.name)}} into expansion")

            TextField(variable.kind == .date ? "%Y-%m-%d" : "Shell command (blocked)", text: formatBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(Surface.well(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Surface.border(colorScheme), lineWidth: 1)
                )

            if let sample, !sample.isEmpty {
                Text(sample)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Surface.pill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            if variable.kind == .date {
                Menu {
                    ForEach(DateFormatPreset.all) { preset in
                        let presetSample = (try? TemplateRenderer.formatDate(now, format: preset.format)) ?? preset.format
                        Button("\(preset.label)  (\(presetSample))") {
                            formatBinding.wrappedValue = preset.format
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 24, height: 24)
                .background(Surface.pill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Surface.subtleBorder(colorScheme), lineWidth: 1)
                )
                .help("Pick a date format preset")
            }

            Button {
                removeVariable(named: variable.name)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(removeHovered ? .red : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        removeHovered ? Color.red.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(TactileButtonStyle(pressScale: 0.9))
            .help("Remove token")
            .onHover { isOver in
                model.hoveredTarget = isOver ? .control(removeID) : (removeHovered ? nil : model.hoveredTarget)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Surface.pill(colorScheme).opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Surface.subtleBorder(colorScheme), lineWidth: 1)
        )
    }

    private var liveOutputPreviewBlock: some View {
        let rendered = Result { try TemplateRenderer.render(snippet) }
        return VStack(alignment: .leading, spacing: 6) {
            sectionTitle("RENDERED PREVIEW")
            switch rendered {
            case .success(let output):
                Text(output.isEmpty ? "Empty output" : output)
                    .font(.system(size: 13))
                    .foregroundStyle(output.isEmpty ? .tertiary : .primary)
                    .italic(output.isEmpty)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(Surface.pill(colorScheme).opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Surface.subtleBorder(colorScheme), lineWidth: 1)
                    )
            case .failure(let error):
                inlineError(error.localizedDescription)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.26), lineWidth: 1)
                    )
            }
        }
    }

    // MARK: Card Footer

    private var cardFooter: some View {
        HStack(spacing: 10) {
            if let validationError {
                inlineError(validationError)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(validationError)
            } else {
                switch status {
                case .unsaved:
                    HStack(spacing: 6) {
                        Circle().fill(Color.orange).frame(width: 6.5, height: 6.5)
                        Text("Unsaved changes")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                case .saved:
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.green)
                        Text("Saved to library")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                case .clean:
                    Text("⌘S Save  ·  ⌘K Search  ·  ⌘↑↓ Switch")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 12)

            if status == .unsaved {
                let discardHovered = model.hoveredTarget == .control("studio-discard")
                Button(action: discard) {
                    Text("Discard")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(discardHovered ? .primary : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(discardHovered ? Surface.hover(colorScheme) : Surface.pill(colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Surface.border(colorScheme), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(TactileButtonStyle(pressScale: 0.96))
                .onHover { isOver in
                    model.hoveredTarget = isOver ? .control("studio-discard") : (discardHovered ? nil : model.hoveredTarget)
                }
            }

            Button(action: save) {
                HStack(spacing: 5) {
                    Text("Save")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("⌘S")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .opacity(0.75)
                }
                .foregroundStyle(canSave ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(canSave ? Color.accentColor : Surface.pill(colorScheme))
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(TactileButtonStyle(pressScale: 0.96))
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!canSave)
        }
        .padding(.horizontal, 22)
        .frame(height: 54)
        .background(Surface.cardFooter(colorScheme))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: status)
    }

    // MARK: Helpers

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.65)
            .foregroundStyle(.secondary)
    }

    private func inlineError(_ message: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.red)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.red)
        }
    }

    private func addDateVariable(format: String) {
        var index = 1
        while snippet.variables.contains(where: { $0.name == "date\(index)" }) { index += 1 }
        let name = "date\(index)"
        var edited = snippet
        edited.variables.append(.init(name: name, kind: .date, value: format))
        edited.replacement += "{{\(name)}}"
        snippet = edited
    }

    private func removeVariable(named name: String) {
        var edited = snippet
        edited.variables.removeAll { $0.name == name }
        edited.replacement = edited.replacement.replacingOccurrences(of: "{{\(name)}}", with: "")
        snippet = edited
    }
}
