import SwiftUI

struct RenameTarget: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let originalName: String
    let isFolder: Bool
    let isGlobal: Bool
}

struct LibrarySidebar: View {
    let library: Library
    let global: Library
    let account: Account
    let engine: SyncEngine
    @Binding var selectedURL: URL?

    let onNewFile: (Library) -> Void
    let onNewFolder: (Library) -> Void
    let onNewFileIn: (Library, LibraryFolder) -> Void
    let onRename: (RenameTarget) -> Void
    let onDelete: (URL) -> Void
    let onAddToLibrary: (URL) -> Void
    let onPublish: (URL) -> Void
    let onRecentlyDeleted: () -> Void
    let onSignOut: () -> Void

    /// Keyed by folder path; users can freely collapse even the folder containing the active file.
    @State private var expandedFolders: Set<String> = []
    @State private var folderPendingDelete: LibraryFolder?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    librarySection(
                        title: "Library",
                        caption: "\(library.totalCount) \(library.totalCount == 1 ? "composition" : "compositions") · \(library.folders.count) \(library.folders.count == 1 ? "folder" : "folders")",
                        emptyText: "No notations yet.",
                        lib: library,
                        isGlobal: false,
                        canEdit: true
                    )

                    librarySection(
                        title: "Global library",
                        caption: "\(global.totalCount) shared · \(account.isAdmin ? "you manage these" : "read only")",
                        emptyText: "Nothing shared yet.",
                        lib: global,
                        isGlobal: true,
                        canEdit: account.isAdmin
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
            }

            Rectangle().fill(Theme.paper.opacity(0.12)).frame(height: 1)

            // Isolated footer so sync ticks never re-render the library tree above.
            SyncStatusFooter(
                email: account.email,
                isAdmin: account.isAdmin,
                engine: engine,
                onRecentlyDeleted: onRecentlyDeleted,
                onSignOut: onSignOut
            )
        }
        .frame(width: 248)
        .background(Theme.sidebar)
        .onChange(of: selectedURL) { _, newURL in
            guard let newURL else { return }
            let parentPath = newURL.deletingLastPathComponent().standardizedFileURL.path
            if parentPath != library.root.standardizedFileURL.path,
               parentPath != global.root.standardizedFileURL.path {
                expandedFolders.insert(parentPath)
            }
        }
        .alert(
            "Move folder to Trash?",
            isPresented: Binding(
                get: { folderPendingDelete != nil },
                set: { if !$0 { folderPendingDelete = nil } }
            ),
            presenting: folderPendingDelete
        ) { folder in
            Button("Cancel", role: .cancel) { folderPendingDelete = nil }
            Button("Move to Trash", role: .destructive) {
                let url = folder.url
                folderPendingDelete = nil
                onDelete(url)
            }
        } message: { folder in
            Text("“\(folder.name)” contains \(folder.files.count) \(folder.files.count == 1 ? "notation" : "notations"). All of them will be moved to Trash.")
        }
    }

    @ViewBuilder
    private func librarySection(
        title: String,
        caption: String,
        emptyText: String,
        lib: Library,
        isGlobal: Bool,
        canEdit: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased())
                        .font(Theme.ui(10, weight: .semibold))
                        .tracking(2.0)
                        .foregroundStyle(Theme.paper.opacity(0.85))
                    Text(caption)
                        .font(Theme.ui(10))
                        .foregroundStyle(Theme.paper.opacity(0.48))
                }
                Spacer()
                if canEdit {
                    HStack(spacing: 4) {
                        Button { onNewFolder(lib) } label: {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.paper.opacity(0.7))
                                .padding(4)
                        }
                        .buttonStyle(.plain)
                        .help("New folder")

                        Button { onNewFile(lib) } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.paper.opacity(0.85))
                                .padding(4)
                        }
                        .buttonStyle(.plain)
                        .help("New notation")
                    }
                }
            }
            .padding(.horizontal, 6)

            if lib.looseFiles.isEmpty && lib.folders.isEmpty {
                Text(emptyText)
                    .font(Theme.ui(11.5))
                    .foregroundStyle(Theme.paper.opacity(0.45))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lib.looseFiles) { file in
                        fileRow(file, isGlobal: isGlobal, canEdit: canEdit, indented: false)
                    }

                    if !lib.looseFiles.isEmpty && !lib.folders.isEmpty {
                        Rectangle()
                            .fill(Theme.paper.opacity(0.10))
                            .frame(height: 1)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 6)
                    }

                    ForEach(lib.folders) { folder in
                        let key = folder.url.standardizedFileURL.path
                        let isOpen = expandedFolders.contains(key)
                        FolderRowView(
                            folder: folder,
                            isOpen: isOpen,
                            canEdit: canEdit,
                            onToggle: {
                                if isOpen { expandedFolders.remove(key) }
                                else { expandedFolders.insert(key) }
                            },
                            onNewFile: { onNewFileIn(lib, folder) },
                            onRename: {
                                onRename(RenameTarget(
                                    url: folder.url,
                                    originalName: folder.name,
                                    isFolder: true,
                                    isGlobal: isGlobal
                                ))
                            },
                            onDelete: {
                                if folder.files.isEmpty {
                                    onDelete(folder.url)
                                } else {
                                    folderPendingDelete = folder
                                }
                            }
                        )

                        if isOpen {
                            if let hint = folder.ragaHint {
                                Text(hint.uppercased())
                                    .font(Theme.ui(9, weight: .medium))
                                    .tracking(1.6)
                                    .foregroundStyle(Theme.paper.opacity(0.42))
                                    .padding(.leading, 26)
                                    .padding(.top, 2)
                            }
                            ForEach(folder.files) { file in
                                fileRow(file, isGlobal: isGlobal, canEdit: canEdit, indented: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func fileRow(_ file: LibraryFile, isGlobal: Bool, canEdit: Bool, indented: Bool) -> some View {
        let isSelected = selectedURL?.standardizedFileURL == file.url.standardizedFileURL
        return Button {
            selectedURL = file.url
        } label: {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(isSelected ? Theme.paper : Color.clear)
                    .frame(width: 2.5)

                VStack(alignment: .leading, spacing: 2) {
                    Text(file.displayName)
                        .font(Theme.devanagari(13.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(file.isCorrupt ? Theme.danger : (isSelected ? Theme.paper : Theme.paper.opacity(0.86)))
                        .lineLimit(1)
                    Text(file.subtitle)
                        .font(Theme.ui(10))
                        .foregroundStyle(Theme.paper.opacity(isSelected ? 0.68 : 0.45))
                        .lineLimit(1)
                }
                .padding(.leading, indented ? 20 : 10)
                .padding(.trailing, 8)
                .padding(.vertical, 6)

                Spacer(minLength: 0)
            }
            .background(isSelected ? Theme.paper.opacity(0.13) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if isGlobal {
                Button("Add to my library") { onAddToLibrary(file.url) }
                if canEdit {
                    Divider()
                    Button("Rename…") {
                        onRename(RenameTarget(
                            url: file.url,
                            originalName: file.url.deletingPathExtension().lastPathComponent,
                            isFolder: false,
                            isGlobal: true
                        ))
                    }
                    Divider()
                    Button("Move to Trash", role: .destructive) { onDelete(file.url) }
                }
            } else {
                Button("Rename…") {
                    onRename(RenameTarget(
                        url: file.url,
                        originalName: file.url.deletingPathExtension().lastPathComponent,
                        isFolder: false,
                        isGlobal: false
                    ))
                }
                if account.isAdmin {
                    Divider()
                    Button("Publish a copy to the global library") { onPublish(file.url) }
                }
                Divider()
                Button("Move to Trash", role: .destructive) { onDelete(file.url) }
            }
        }
    }
}

private struct FolderRowView: View {
    let folder: LibraryFolder
    let isOpen: Bool
    let canEdit: Bool
    let onToggle: () -> Void
    let onNewFile: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Text(isOpen ? "▾" : "▸")
                        .font(Theme.ui(10))
                        .foregroundStyle(Theme.paper.opacity(0.55))
                        .frame(width: 10)
                    Text(folder.name)
                        .font(Theme.ui(12, weight: .medium))
                        .foregroundStyle(Theme.paper.opacity(0.86))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hovering && canEdit {
                Button(action: onNewFile) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.paper.opacity(0.85))
                        .padding(3)
                }
                .buttonStyle(.plain)
                .help("New notation in \(folder.name)")
            } else {
                Text("\(folder.files.count)")
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.paper.opacity(0.45))
                    .padding(.trailing, 3)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(hovering ? Theme.paper.opacity(0.07) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .onHover { hovering = $0 }
        .contextMenu {
            if canEdit {
                Button("New notation here…", action: onNewFile)
                Divider()
                Button("Rename…", action: onRename)
                Divider()
                Button("Move to Trash", role: .destructive, action: onDelete)
            }
        }
    }
}

/// Isolated sync status footer — only this tiny view re-renders on sync state changes.
private struct SyncStatusFooter: View {
    let email: String
    let isAdmin: Bool
    let engine: SyncEngine
    let onRecentlyDeleted: () -> Void
    let onSignOut: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(email)
                    .font(Theme.ui(11, weight: .medium))
                    .foregroundStyle(Theme.paper.opacity(0.86))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(engine.hasProblem ? Theme.danger : (engine.status == .syncing ? Color(hex: 0xD4A843) : Color(hex: 0x4E9F6E)))
                        .frame(width: 6, height: 6)
                    Text(engine.statusText)
                        .font(Theme.ui(10))
                        .foregroundStyle(Theme.paper.opacity(0.55))
                        .lineLimit(1)
                }
                .help(engine.statusText)
            }

            Spacer(minLength: 0)

            Menu {
                if isAdmin {
                    Text("Admin")
                    Divider()
                }
                Button("Recently deleted…", action: onRecentlyDeleted)
                Divider()
                Button("Sign out", role: .destructive, action: onSignOut)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.paper.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}
