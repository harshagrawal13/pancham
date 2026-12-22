import AppKit
import SwiftUI

struct RootView: View {
    let prefs: Preferences
    @State private var session = AuthSession()

    var body: some View {
        Group {
            if let account = session.account {
                LibraryEditor(session: session, account: account, prefs: prefs)
                    .id("\(account.id.uuidString)-\(account.isAdmin)")
            } else {
                LoginView(session: session)
            }
        }
        .frame(minWidth: 1100, minHeight: 760)
        .preferredColorScheme(.light)
    }
}

private enum SheetRequest: Identifiable {
    case newFile(isGlobal: Bool, folder: LibraryFolder?)
    case newFolder(isGlobal: Bool)
    case rename(RenameTarget)

    var id: String {
        switch self {
        case .newFile(let g, let f): return "newFile-\(g)-\(f?.id.path ?? "root")"
        case .newFolder(let g):      return "newFolder-\(g)"
        case .rename(let t):         return "rename-\(t.id.uuidString)"
        }
    }
}

private struct HistoryTarget: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let canRestore: Bool
}

struct LibraryEditor: View {
    let session: AuthSession
    let prefs: Preferences

    @State private var ws: LibraryWorkspace
    @State private var playback = PlaybackEngine()
    @State private var tuner = TunerEngine()
    /// The notation being edited. Notations open for reading, and go back to it when another one is selected.
    @State private var editingURL: URL?
    @State private var showNowPlaying = false
    @State private var showRiyaz = false
    @State private var showPerformanceEditor = false
    @State private var showRecentlyDeleted = false
    @State private var sheetRequest: SheetRequest?
    @State private var historyTarget: HistoryTarget?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: AuthSession, account: Account, prefs: Preferences) {
        self.session = session
        self.prefs = prefs
        self._ws = State(initialValue: LibraryWorkspace(session: session, account: account))
    }

    private var overlayOpen: Bool { showNowPlaying || showRiyaz }

    private var isEditing: Bool { editingURL != nil && editingURL == ws.selectedURL }

    private var overlayTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom)
    }

    private var overlayAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 1.0)
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                LibrarySidebar(
                    library: ws.library,
                    global: ws.global,
                    account: ws.account,
                    engine: ws.engine,
                    selectedURL: $ws.selectedURL,
                    onNewFile: { lib in
                        sheetRequest = .newFile(isGlobal: lib === ws.global, folder: nil)
                    },
                    onNewFolder: { lib in
                        sheetRequest = .newFolder(isGlobal: lib === ws.global)
                    },
                    onNewFileIn: { lib, folder in
                        sheetRequest = .newFile(isGlobal: lib === ws.global, folder: folder)
                    },
                    onRename: { target in
                        sheetRequest = .rename(target)
                    },
                    onDelete: { url in
                        if ws.selectedURL == url.standardizedFileURL {
                            playback.stop()
                            showNowPlaying = false
                        }
                        ws.delete(url)
                    },
                    onAddToLibrary: { url in
                        Task { await ws.addToLibrary(url) }
                    },
                    onPublish: { url in
                        Task { await ws.publish(url) }
                    },
                    onRecentlyDeleted: {
                        showRecentlyDeleted = true
                    },
                    onSignOut: {
                        playback.stop()
                        tuner.end()
                        ws.stop()
                        Task { await session.signOut() }
                    }
                )
                .disabled(overlayOpen)      // its shortcuts must not act behind Play or Riyaz

                EditorPane(
                    ws: ws,
                    isEditing: isEditing,
                    toolbarDisabled: overlayOpen,
                    onToggleEditing: { editingURL = isEditing ? nil : ws.selectedURL },
                    onNewFile: { sheetRequest = .newFile(isGlobal: false, folder: nil) },
                    onPlay: {
                        ws.flushEdits()
                        withAnimation(overlayAnimation) { showNowPlaying = true }
                    },
                    onRiyaz: {
                        withAnimation(overlayAnimation) { showRiyaz = true }
                    },
                    onPerformance: {
                        showPerformanceEditor = true
                    },
                    onHistory: {
                        guard let url = ws.selectedURL else { return }
                        ws.flushEdits()
                        let title = ws.composition.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let display = title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
                        historyTarget = HistoryTarget(
                            url: url,
                            name: display,
                            canRestore: ws.canEdit(url: url)
                        )
                    },
                    onAddToLibrary: {
                        guard let url = ws.selectedURL else { return }
                        Task { await ws.addToLibrary(url) }
                    }
                )
            }

            if showNowPlaying, ws.selectedURL != nil {
                NowPlayingView(composition: ws.composition, playback: playback) {
                    withAnimation(overlayAnimation) { showNowPlaying = false }
                }
                .transition(overlayTransition)
                .zIndex(10)
            }

            if showRiyaz {
                RiyazView(tuner: tuner, playback: playback) {
                    withAnimation(overlayAnimation) { showRiyaz = false }
                }
                .transition(overlayTransition)
                .zIndex(11)
            }
        }
        .onAppear {
            ws.start()
            consumePendingURLs()
        }
        .onDisappear {
            playback.stop()
            tuner.end()
            ws.stop()
        }
        .onChange(of: ws.selectedURL) { oldURL, newURL in
            if oldURL != newURL {
                if newURL != editingURL { editingURL = nil }
                playback.stop()
                playback.tempoOverride = nil        // a tempo chosen for one notation is not the next one's
                if showNowPlaying {
                    withAnimation(overlayAnimation) { showNowPlaying = false }
                }
                ws.loadSelected()
            }
        }
        .onChange(of: prefs.pendingOpenURLs) { _, _ in
            consumePendingURLs()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            ws.engine.kick(after: .milliseconds(200))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            ws.flushEdits()
        }
        .sheet(item: $sheetRequest) { req in
            NameSheet(request: req) { value in
                switch req {
                case .newFile(let isGlobal, let folder):
                    if ws.createNotation(named: value, in: folder?.url, global: isGlobal) != nil {
                        editingURL = ws.selectedURL
                    }
                case .newFolder(let isGlobal):
                    _ = ws.createFolder(named: value, global: isGlobal)
                case .rename(let target):
                    let wasEditing = isEditing
                    ws.rename(target.url, to: value)
                    if wasEditing { editingURL = ws.selectedURL }
                }
            }
        }
        .sheet(isPresented: $showPerformanceEditor) {
            PerformanceEditorView(composition: ws.composition)
        }
        .sheet(item: $historyTarget) { target in
            HistoryView(
                engine: ws.engine,
                url: target.url,
                name: target.name,
                canRestore: target.canRestore
            )
        }
        .sheet(isPresented: $showRecentlyDeleted, onDismiss: {
            ws.library.reloadAsync()
            ws.global.reloadAsync()
        }) {
            RecentlyDeletedView(engine: ws.engine)
        }
    }

    private func consumePendingURLs() {
        let urls = prefs.drainPendingOpenURLs()
        for url in urls {
            ws.importExternal(url)
        }
    }
}

// MARK: - Editor Pane

private struct EditorPane: View {
    let ws: LibraryWorkspace
    let isEditing: Bool
    let toolbarDisabled: Bool
    let onToggleEditing: () -> Void
    let onNewFile: () -> Void
    let onPlay: () -> Void
    let onRiyaz: () -> Void
    let onPerformance: () -> Void
    let onHistory: () -> Void
    let onAddToLibrary: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(Theme.ruleFaint).frame(height: 1)

            ZStack {
                Theme.canvas.ignoresSafeArea()

                if ws.selectedURL == nil {
                    emptyState
                } else if let loadError = ws.loadError {
                    corruptFileState(loadError)
                } else if ws.isLoading {
                    ProgressView()
                } else {
                    ScrollView {
                        EditorView(
                            composition: ws.composition,
                            isRenderMode: !isEditing || ws.isReadOnly,
                            isReadOnly: ws.isReadOnly
                        )
                        .padding(.horizontal, 36)
                        .padding(.vertical, 32)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            PanchamHorizontalLockup(markSize: 22)

            ToolbarNotice(ws: ws)

            Spacer(minLength: 8)

            if ws.selectedURL != nil && ws.loadError == nil {
                toolbarButton("Play", systemImage: "play.fill", filled: true, action: onPlay)
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }

            toolbarButton("Riyaz", systemImage: "waveform", action: onRiyaz)
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .help("Alankars, and the tanpura with a tuner")

            if ws.selectedURL != nil && ws.loadError == nil {
                if ws.isReadOnly {
                    toolbarButton("Add to my library", systemImage: "plus.square.on.square", action: onAddToLibrary)
                } else {
                    toolbarButton(isEditing ? "Done" : "Edit", systemImage: isEditing ? "checkmark" : "pencil", action: onToggleEditing)
                        .keyboardShortcut("r", modifiers: [.command])
                }
            }

            if ws.selectedURL != nil && ws.loadError == nil {
                Menu {
                    if !ws.isReadOnly && ws.composition.form.isStructured {
                        Button("Playing order…", action: onPerformance)
                    }
                    Button("History…", action: onHistory)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Theme.paper)
        .disabled(toolbarDisabled)
    }

    private func toolbarButton(
        _ title: String,
        systemImage: String? = nil,
        filled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 10.5))
                }
                Text(title).font(Theme.ui(11.5, weight: filled ? .medium : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(filled ? Theme.ink : Theme.gridBg)
            .foregroundStyle(filled ? Theme.paper : Theme.ink)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(filled ? Theme.ink : Theme.ruleFaint, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Text("पंचम")
                .font(Theme.devanagari(56))
                .foregroundStyle(Theme.ink.opacity(0.16))
            Text("Select a notation from the sidebar, or start a new one.")
                .font(Theme.display(16))
                .foregroundStyle(Theme.muted)
            HStack(spacing: 12) {
                toolbarButton("+ New notation", filled: true, action: onNewFile)
                toolbarButton("Riyaz", systemImage: "waveform", action: onRiyaz)
            }
        }
    }

    private func corruptFileState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(Theme.danger)
            Text("This notation file could not be read.")
                .font(Theme.display(18, weight: .medium))
                .foregroundStyle(Theme.ink)
            Text(message)
                .font(Theme.ui(12))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Text("Pancham kept the file untouched on disk so no data is lost.")
                .font(Theme.ui(11.5))
                .foregroundStyle(Theme.muted)
        }
        .padding(32)
    }
}

/// Isolated so notices never invalidate `EditorView`. Sync status lives in the sidebar's footer.
private struct ToolbarNotice: View {
    let ws: LibraryWorkspace

    var body: some View {
        if let text = ws.notice ?? (ws.isReadOnly && ws.loadError == nil ? "Shared · read only" : nil) {
            Text(text)
                .font(Theme.ui(11))
                .foregroundStyle(ws.notice != nil ? Theme.accent : Theme.muted)
                .lineLimit(1)
        }
    }
}

// MARK: - Name Sheet (Auto-Focused, Keyboard-Driven)

private struct NameSheet: View {
    let request: SheetRequest
    let onCommit: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var fieldFocused: Bool

    init(request: SheetRequest, onCommit: @escaping (String) -> Void) {
        self.request = request
        self.onCommit = onCommit
        if case .rename(let target) = request {
            self._text = State(initialValue: target.originalName)
        } else {
            self._text = State(initialValue: "")
        }
    }

    private var eyebrow: String {
        switch request {
        case .newFile(let isGlobal, let folder):
            if let folder { return isGlobal ? "NEW GLOBAL NOTATION IN \(folder.name.uppercased())" : "NEW NOTATION IN \(folder.name.uppercased())" }
            return isGlobal ? "NEW GLOBAL NOTATION" : "NEW NOTATION"
        case .newFolder(let isGlobal):
            return isGlobal ? "NEW GLOBAL FOLDER" : "NEW FOLDER"
        case .rename(let target):
            return target.isFolder ? "RENAME FOLDER" : "RENAME NOTATION"
        }
    }

    private var subtitle: String {
        switch request {
        case .newFile(let isGlobal, _):
            return isGlobal ? "Shared with everyone in the global library." : "Saved privately in your library."
        case .newFolder(let isGlobal):
            return isGlobal ? "Folders live inside the global library." : "Folders live inside your library."
        case .rename:
            return "Choose a new name."
        }
    }

    private var confirmTitle: String {
        switch request {
        case .newFile, .newFolder: return "Create"
        case .rename: return "Rename"
        }
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(eyebrow)
                .font(Theme.ui(10, weight: .semibold))
                .tracking(2.0)
                .foregroundStyle(Theme.muted)

            Text(subtitle)
                .font(Theme.display(15))
                .foregroundStyle(Theme.ink)

            TextField("Name", text: $text)
                .textFieldStyle(.plain)
                .font(Theme.devanagari(16))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Theme.gridBg)
                .overlay(Rectangle().strokeBorder(Theme.ink, lineWidth: 1))
                .focused($fieldFocused)
                .onSubmit { submit() }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle) { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 400)
        .background(Theme.paper)
        .onAppear {
            DispatchQueue.main.async { fieldFocused = true }
        }
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        onCommit(trimmed)
        dismiss()
    }
}
