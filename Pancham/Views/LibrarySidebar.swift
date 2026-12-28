import SwiftUI

struct RenameTarget: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let originalName: String
    let isFolder: Bool
    let isGlobal: Bool
}

struct SidebarActions {
    let onSelect: (URL) -> Void
    let onNewSong: (_ isGlobal: Bool, _ folder: LibraryFolder?) -> Void
    let onNewFolder: (_ isGlobal: Bool) -> Void
    let onRename: (RenameTarget) -> Void
    let onDelete: (URL) -> Void
}

/// The songs in their folders, then the songs that have none.
struct LibrarySidebar: View {
    let ws: LibraryWorkspace
    let actions: SidebarActions

    @State private var query = ""
    @FocusState private var isSearching: Bool
    /// Folders the person has closed, by path. Kept between launches.
    @State private var closed = Set(UserDefaults.standard.stringArray(forKey: "closedFolders") ?? [])
    @State private var folderPendingDelete: LibraryFolder?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            search
                .padding(.horizontal, 12)
                .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    songs(in: ws.library, isGlobal: false, canEdit: true)
                    if ws.account.isAdmin || ws.global.totalCount > 0 { shared }
                    if !query.isEmpty, results(in: ws.library).isEmpty, results(in: ws.global).isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            note("No song matches “\(query)”.")
                            WordButton("Clear the search", isOn: true) { query = "" }.padding(.horizontal, 12)
                        }
                    }
                }
                .padding(.bottom, 16)
            }
            .scrollIndicators(.automatic)

            SyncTrouble(engine: ws.engine)
            HStack(spacing: 20) {
                WordButton("New song") { actions.onNewSong(false, openFolder) }
                    .keyboardShortcut("n", modifiers: .command)
                WordButton("New folder") { actions.onNewFolder(false) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(Theme.side)
        .alert(
            "Move folder to Trash?",
            isPresented: Binding { folderPendingDelete != nil } set: { if !$0 { folderPendingDelete = nil } },
            presenting: folderPendingDelete
        ) { folder in
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { actions.onDelete(folder.url) }
        } message: { folder in
            Text("“\(folder.name)” holds \(folder.files.count) \(folder.files.count == 1 ? "song" : "songs"). All of them will be moved to Trash.")
        }
    }

    // MARK: - Search

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.soft).accessibilityHidden(true)
            TextField("Find a song", text: $query, prompt: Text("Find a song").foregroundStyle(Theme.soft))
                .focused($isSearching)
                .font(Theme.ui(.body))
                .textFieldStyle(.plain)
            if query.isEmpty {
                Text("⌘K").font(Theme.ui(.label)).foregroundStyle(Theme.soft).accessibilityHidden(true)
            } else {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.soft).frame(width: 20, height: 20)
                }
                .buttonStyle(PressedStyle())
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
            .frame(height: 20)
            .ruledField(isFocused: isSearching)
            .onSubmit {
                if let first = (results(in: ws.library) + results(in: ws.global)).first { open(first.url) }
            }
            .onKeyPress(.escape) { endSearch(); return .handled }
            .background {
                Button("") { isSearching = true }
                    .keyboardShortcut("k", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
    }

    private func endSearch() {
        query = ""
        isSearching = false
    }

    private func matches(_ file: LibraryFile, in folder: String = "") -> Bool {
        query.isEmpty || [file.displayName, file.raga, file.taal, folder].contains { $0.localizedStandardContains(query) }
    }

    private func results(in library: Library) -> [LibraryFile] {
        library.folders.flatMap { folder in folder.files.filter { matches($0, in: folder.name) } } + library.looseFiles.filter { matches($0) }
    }

    private func open(_ url: URL) {
        endSearch()
        actions.onSelect(url)
    }

    // MARK: - Songs

    private var shared: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Shared with everyone").font(Theme.ui(.label, weight: .medium)).foregroundStyle(Theme.soft)
                Spacer(minLength: 0)
                if ws.account.isAdmin {
                    MoreMenu(label: "Add to the shared library") {
                        Button("New shared song…") { actions.onNewSong(true, nil) }
                        Button("New shared folder…") { actions.onNewFolder(true) }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            songs(in: ws.global, isGlobal: true, canEdit: ws.account.isAdmin)
        }
    }

    @ViewBuilder
    private func songs(in library: Library, isGlobal: Bool, canEdit: Bool) -> some View {
        ForEach(library.folders) { folder in
            let files = folder.files.filter { matches($0, in: folder.name) }
            if query.isEmpty || !files.isEmpty {
                let isOpen = !query.isEmpty || isOpen(folder)
                FolderBlock(folder: folder, isOpen: isOpen, canEdit: canEdit,
                            onToggle: { toggle(folder) },
                            onNewSong: { actions.onNewSong(isGlobal, folder) },
                            onRename: {
                                actions.onRename(RenameTarget(url: folder.url, originalName: folder.name, isFolder: true, isGlobal: isGlobal))
                            },
                            onDelete: { folder.files.isEmpty ? actions.onDelete(folder.url) : (folderPendingDelete = folder) },
                            onDrop: { drop($0, on: folder.url, in: library, canEdit: canEdit) }) {
                    if files.isEmpty { note("Drag a song here").padding(.leading, 16) }
                    ForEach(files) { row($0, in: library, folder: folder, isGlobal: isGlobal, canEdit: canEdit) }
                }
            }
        }
        let loose = library.looseFiles.filter { matches($0) }
        if !loose.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(loose) { row($0, in: library, folder: nil, isGlobal: isGlobal, canEdit: canEdit) }
            }
        } else if library.totalCount == 0, library.folders.isEmpty, query.isEmpty {
            note(isGlobal ? "Nothing shared yet." : "No songs yet.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.ui(.body)).foregroundStyle(Theme.soft).padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func row(_ file: LibraryFile, in library: Library, folder: LibraryFolder?, isGlobal: Bool, canEdit: Bool) -> some View {
        SongRow(file: file, isSelected: ws.selectedURL == file.url, isIndented: folder != nil) { open(file.url) }
            .draggable(file.url.path)
            .contextMenu {
                if isGlobal {
                    Button("Add to my library") { Task { await ws.addToLibrary(file.url) } }
                }
                if canEdit {
                    Button("Rename…") {
                        actions.onRename(RenameTarget(url: file.url, originalName: file.url.deletingPathExtension().lastPathComponent,
                                                      isFolder: false, isGlobal: isGlobal))
                    }
                    Menu("Move to") {
                        ForEach(library.folders.filter { $0.url != folder?.url }) { target in
                            Button(target.name) { ws.move(file.url, to: target.url) }
                        }
                        if folder != nil {
                            Divider()
                            Button("No folder") { ws.move(file.url, to: nil) }
                        }
                    }
                    if !isGlobal, ws.account.isAdmin {
                        Button("Share a copy with everyone") { Task { await ws.publish(file.url) } }
                    }
                    Divider()
                    Button("Move to Trash", role: .destructive) { actions.onDelete(file.url) }
                }
            }
    }

    private func drop(_ paths: [String], on folder: URL, in library: Library, canEdit: Bool) -> Bool {
        let urls = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }.filter(library.contains)
        guard canEdit, !urls.isEmpty else { return false }
        for url in urls { ws.move(url, to: folder) }
        closed.remove(key(folder))
        keepClosed()
        return true
    }

    // MARK: - Folders

    private func key(_ url: URL) -> String { url.standardizedFileURL.path }

    private func isOpen(_ folder: LibraryFolder) -> Bool {
        !closed.contains(key(folder.url))
    }

    private func toggle(_ folder: LibraryFolder) {
        closed.formSymmetricDifference([key(folder.url)])
        keepClosed()
    }

    private func keepClosed() { UserDefaults.standard.set(closed.sorted(), forKey: "closedFolders") }

    /// Where a new song goes: beside the one that is open.
    private var openFolder: LibraryFolder? {
        guard let parent = ws.selectedURL?.deletingLastPathComponent() else { return nil }
        return ws.library.folders.first { key($0.url) == key(parent) }
    }
}

// MARK: - Rows

struct SidebarRow<Label: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isSelected ? Theme.selected : hovering ? Theme.selected.opacity(0.55) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SongRow: View {
    let file: LibraryFile
    let isSelected: Bool
    let isIndented: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        // A tap rather than a button: a button would keep the drag for itself.
        VStack(alignment: .leading, spacing: 1) {
            Text(file.displayName)
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.ink)
            Text(file.subtitle)
                .font(Theme.ui(.label))
                .foregroundStyle(file.isCorrupt ? Theme.accent : Theme.soft)
        }
        .lineLimit(1)
        .padding(.leading, isIndented ? 30 : 12)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Theme.selected : hovering ? Theme.selected.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
    }
}

private struct FolderBlock<Songs: View>: View {
    let folder: LibraryFolder
    let isOpen: Bool
    let canEdit: Bool
    let onToggle: () -> Void
    let onNewSong: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let onDrop: ([String]) -> Bool
    @ViewBuilder let songs: Songs

    @State private var hovering = false
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onToggle) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.soft)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .frame(width: 8)
                        Text(folder.name).font(Theme.ui(.body, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Open" : "Closed")

                if hovering && canEdit {
                    Button(action: onNewSong) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.soft).frame(width: 24, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help("New song in \(folder.name)")
                }
            }
            .padding(.horizontal, 12)
            .background(hovering ? Theme.selected.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .onHover { hovering = $0 }
            .contextMenu {
                if canEdit {
                    Button("New song here…", action: onNewSong)
                    Button("Rename…", action: onRename)
                    Divider()
                    Button("Move to Trash", role: .destructive, action: onDelete)
                }
            }

            if isOpen { songs }
        }
        .background(isTargeted && canEdit ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 9))
        .dropDestination(for: String.self) { paths, _ in onDrop(paths) } isTargeted: { isTargeted = $0 }
    }
}

// MARK: - The foot of the sidebar

/// Says nothing while the songs are in step with the server. Apart from the list, so that a sync never redraws it.
private struct SyncTrouble: View {
    let engine: SyncEngine

    var body: some View {
        if engine.hasProblem || engine.status == .offline {
            Text(engine.statusText)
                .font(Theme.ui(.label))
                .foregroundStyle(engine.hasProblem ? Theme.accent : Theme.soft)
                .lineLimit(2)
                .help(engine.statusText)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
    }
}

struct AccountMenu: View {
    let ws: LibraryWorkspace
    let onRecentlyDeleted: () -> Void
    let onSignOut: () -> Void

    var body: some View {
        MoreMenu(label: "Account and library") {
            Section(ws.account.isAdmin ? "\(ws.account.email) (admin)" : ws.account.email) {
                Text(ws.engine.statusText)
            }
            if !ws.unsortedByRaga.isEmpty {
                Button("Put loose songs into raag folders") { ws.sortByRaga() }
            }
            Button("Recently deleted…", action: onRecentlyDeleted)
            Divider()
            Button("Sign out", action: onSignOut)
        }
    }
}
