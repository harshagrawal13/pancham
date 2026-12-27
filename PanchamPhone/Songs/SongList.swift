import SwiftUI

/// The songs in their folders, then the songs that have none. A song opens as a page of its own.
struct SongList: View {
    let ws: LibraryWorkspace
    let playback: PlaybackEngine
    let isShown: Bool
    let onSignOut: () -> Void

    @State private var isSongOpen = false
    /// A song that was just made, and opens for writing.
    @State private var newSong: URL?
    @State private var query = ""
    @State private var closed = Set(UserDefaults.standard.stringArray(forKey: "closedFolders") ?? [])
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: Deleting?
    @State private var isRecentlyDeletedOpen = false

    private enum Naming {
        case song(isGlobal: Bool, folder: LibraryFolder?)
        case folder(isGlobal: Bool)
        case rename(URL)

        var title: String {
            switch self {
            case .song(let isGlobal, let folder): folder.map { "New song in \($0.name)" } ?? (isGlobal ? "New shared song" : "New song")
            case .folder(let isGlobal): isGlobal ? "New shared folder" : "New folder"
            case .rename: "Rename"
            }
        }
    }

    private struct Deleting {
        let url: URL
        let name: String
        /// Nil for a song.
        let songs: Int?
    }

    var body: some View {
        NavigationStack {
            List {
                songs(in: ws.library, isGlobal: false, canEdit: true)
                if ws.account.isAdmin || ws.global.totalCount > 0 {
                    Text("Shared with everyone").font(Theme.ui(.label, weight: .medium)).foregroundStyle(Theme.soft).plainRow().padding(.top, 16)
                    songs(in: ws.global, isGlobal: true, canEdit: ws.account.isAdmin)
                }
                if !query.isEmpty, results(in: ws.library) + results(in: ws.global) == 0 { note("No song matches “\(query)”.") }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Songs")
            .searchable(text: $query, prompt: "Find a song")
            .refreshable { await ws.engine.syncNow() }
            .toolbar { tools }
            .navigationDestination(isPresented: $isSongOpen) {
                SongView(ws: ws, playback: playback, newSong: $newSong)
            }
        }
        .onChange(of: isSongOpen) { _, isOpen in
            if !isOpen { ws.flushEdits() }
        }
        .onChange(of: ws.selectedURL) { _, url in
            if url == nil { isSongOpen = false }                // deleted, here or on another device
            else if !ws.isSelectionLoaded { ws.loadSelected() }
        }
        .alert(naming?.title ?? "", isPresented: isPresent($naming)) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save", action: commitName).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog(deleting.map { "Delete “\($0.name)”?" } ?? "", isPresented: isPresent($deleting), titleVisibility: .visible,
                            presenting: deleting) { item in
            Button("Delete", role: .destructive) { ws.delete(item.url) }
        } message: { item in
            Text((item.songs.map { "The \($0 == 1 ? "song" : "\($0) songs") in it will be deleted too. " } ?? "")
                 + "Once synced, a song can be brought back from Recently deleted.")
        }
        .sheet(isPresented: $isRecentlyDeletedOpen, onDismiss: {
            ws.library.reloadAsync()
            ws.global.reloadAsync()
        }) { RecentlyDeletedView(engine: ws.engine) }
    }

    private func isPresent<Item>(_ item: Binding<Item?>) -> Binding<Bool> {
        Binding { item.wrappedValue != nil } set: { if !$0 { item.wrappedValue = nil } }
    }

    // MARK: - The bar

    @ToolbarContentBuilder
    private var tools: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu("Add", systemImage: "plus") {
                Button("New song", systemImage: "square.and.pencil") { ask(.song(isGlobal: false, folder: nil)) }
                Button("New folder", systemImage: "folder.badge.plus") { ask(.folder(isGlobal: false)) }
                if ws.account.isAdmin {
                    Section("Shared with everyone") {
                        Button("New shared song") { ask(.song(isGlobal: true, folder: nil)) }
                        Button("New shared folder") { ask(.folder(isGlobal: true)) }
                    }
                }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("Account and library", systemImage: ws.engine.hasProblem ? "exclamationmark.circle" : "ellipsis") {
                Section(ws.account.isAdmin ? "\(ws.account.email) (admin)" : ws.account.email) { Text(ws.engine.statusText) }
                if !ws.unsortedByRaga.isEmpty {
                    Button("Put loose songs into raag folders") { ws.sortByRaga() }
                }
                Button("Recently deleted") { isRecentlyDeletedOpen = true }
                Section { Button("Sign out", action: onSignOut) }
            }
        }
    }

    private func ask(_ next: Naming) {
        if case .rename(let url) = next {
            name = url.pathExtension == "pancham" ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        } else {
            name = ""
        }
        naming = next
    }

    private func commitName() {
        switch naming {
        case .song(let isGlobal, let folder):
            newSong = ws.createNotation(named: name, in: folder?.url, global: isGlobal)
            isSongOpen = newSong != nil
        case .folder(let isGlobal): ws.createFolder(named: name, global: isGlobal)
        case .rename(let url): ws.rename(url, to: name)
        case nil: break
        }
    }

    // MARK: - Songs

    private func matches(_ file: LibraryFile, in folder: String = "") -> Bool {
        query.isEmpty || [file.displayName, file.raga, file.taal, folder].contains { $0.localizedStandardContains(query) }
    }

    private func results(in library: Library) -> Int {
        library.folders.reduce(library.looseFiles.filter { matches($0) }.count) { count, folder in
            count + folder.files.filter { matches($0, in: folder.name) }.count
        }
    }

    @ViewBuilder
    private func songs(in library: Library, isGlobal: Bool, canEdit: Bool) -> some View {
        ForEach(library.folders) { folder in
            let files = folder.files.filter { matches($0, in: folder.name) }
            if query.isEmpty || !files.isEmpty {
                DisclosureGroup(isExpanded: isOpen(folder, isGlobal: isGlobal)) {
                    ForEach(files) { row($0, in: library, folder: folder, isGlobal: isGlobal, canEdit: canEdit) }
                    if files.isEmpty { note("Nothing in this folder yet") }
                } label: {
                    Text(folder.name).font(Theme.ui(.body, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: Theme.touch, alignment: .leading)
                        .contentShape(Rectangle())
                        .contextMenu {
                            if canEdit {
                                Button("New song here", systemImage: "square.and.pencil") { ask(.song(isGlobal: isGlobal, folder: folder)) }
                                Button("Rename", systemImage: "pencil") { ask(.rename(folder.url)) }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    if folder.files.isEmpty { ws.delete(folder.url) } else { deleting = Deleting(url: folder.url, name: folder.name, songs: folder.files.count) }
                                }
                            }
                        }
                }
                .plainRow()
            }
        }
        ForEach(library.looseFiles.filter { matches($0) }) { row($0, in: library, folder: nil, isGlobal: isGlobal, canEdit: canEdit) }
        if library.totalCount == 0, library.folders.isEmpty, query.isEmpty {
            if isGlobal {
                note("Nothing shared yet.")
            } else {
                VStack(spacing: 20) {
                    Text("Write your first song").font(Theme.serif(.title)).foregroundStyle(Theme.ink)
                    SolidButton("New song") { ask(.song(isGlobal: false, folder: nil)) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 80)
                .plainRow()
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.ui(.body)).foregroundStyle(Theme.soft).plainRow()
    }

    /// Kept by name rather than by path, because iOS moves the app's folder at every update.
    private func isOpen(_ folder: LibraryFolder, isGlobal: Bool) -> Binding<Bool> {
        let key = (isGlobal ? "shared/" : "") + folder.name
        return Binding { !query.isEmpty || !closed.contains(key) } set: { isOpen in
            if isOpen { closed.remove(key) } else { closed.insert(key) }
            UserDefaults.standard.set(closed.sorted(), forKey: "closedFolders")
        }
    }

    private func open(_ file: LibraryFile) {
        ws.selectedURL = file.url
        ws.loadSelected()
        isSongOpen = true
    }

    private func row(_ file: LibraryFile, in library: Library, folder: LibraryFolder?, isGlobal: Bool, canEdit: Bool) -> some View {
        Button { open(file) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName).font(Theme.serif(for: file.displayName, .heading)).foregroundStyle(Theme.ink)
                Text([folder == nil ? file.raga : "", file.subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(Theme.ui(.label))
                    .foregroundStyle(file.isCorrupt ? Theme.accent : Theme.soft)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .plainRow()
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canEdit {
                Button("Delete", systemImage: "trash") { deleting = Deleting(url: file.url, name: file.displayName, songs: nil) }.tint(Theme.bad)
                Button("Rename", systemImage: "pencil") { ask(.rename(file.url)) }.tint(Theme.soft)
            }
        }
        .contextMenu {
            if isGlobal {
                Button("Add to my library", systemImage: "plus") { Task { await ws.addToLibrary(file.url) } }
            }
            if canEdit {
                Button("Rename", systemImage: "pencil") { ask(.rename(file.url)) }
                Menu("Move to", systemImage: "folder") {
                    ForEach(library.folders.filter { $0.url != folder?.url }) { target in
                        Button(target.name) { ws.move(file.url, to: target.url) }
                    }
                    if folder != nil { Button("No folder") { ws.move(file.url, to: nil) } }
                }
                if !isGlobal, ws.account.isAdmin {
                    Button("Share a copy with everyone", systemImage: "person.2") { Task { await ws.publish(file.url) } }
                }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = Deleting(url: file.url, name: file.displayName, songs: nil) }
            }
        }
    }
}

private extension View {
    func plainRow() -> some View {
        listRowBackground(Color.clear).listRowSeparatorTint(Theme.line)
    }
}
