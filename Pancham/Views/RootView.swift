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
        .frame(minWidth: 1100, minHeight: 720)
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
    @State private var playback: PlaybackEngine
    @State private var riyaz: RiyazSession
    @State private var writer = Writer()
    @State private var window = PageWindow()
    /// A song that was just made, and opens for writing once it has loaded.
    @State private var newSong: URL?
    @State private var overSidebar = false
    @State private var showPerformanceEditor = false
    @State private var showRecentlyDeleted = false
    @State private var sheetRequest: SheetRequest?
    @State private var historyTarget: HistoryTarget?

    init(session: AuthSession, account: Account, prefs: Preferences) {
        self.session = session
        self.prefs = prefs
        let playback = PlaybackEngine()
        let ws = LibraryWorkspace(session: session, account: account)
        self._ws = State(initialValue: ws)
        self._playback = State(initialValue: playback)
        self._riyaz = State(initialValue: RiyazSession(playback: playback, tuner: TunerEngine(),
                                                       log: PracticeLog(folder: ws.storage.practiceRoot)))
    }

    /// The open song, once it can be played.
    private var song: Composition? {
        ws.selectedURL == nil || ws.loadError != nil || ws.isLoading ? nil : ws.composition
    }

    private var mode: Mode {
        !riyaz.isOpen ? .songs : riyaz.page.isTanpura ? .tanpura : .riyaz
    }

    private var source: SoundSource {
        if riyaz.isOpen { return .riyaz(riyaz) }
        return song.map(SoundSource.song) ?? .nothing
    }

    var body: some View {
        VStack(spacing: 0) {
            ModeBar(mode: mode, onMode: go) {
                AccountMenu(ws: ws, onRecentlyDeleted: { showRecentlyDeleted = true }, onSignOut: signOut)
            }
            HStack(spacing: 0) {
                // The tanpura has nothing to choose from a list.
                if mode != .tanpura { sidebar }
                page
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) { Notice(ws: ws) }
            }
            SoundBar(source: source, playback: playback, writer: writer, onPlay: togglePlay, onDone: writer.end)
        }
        .background(Theme.bg)
        .background(KeyMonitor(window: window, onKey: press))
        .onAppear {
            writer.onSwara = { [playback] in playback.audition($0) }
            riyaz.onLateBreakdown = { [ws] in ws.flash("Your riyaz is graded. Open Riyaz to see how it went.") }
            ws.start()
            if let last = Mode.last { go(to: last) }
            consumePendingURLs()
        }
        .onDisappear {
            riyaz.close()
            playback.stop()
            ws.stop()
        }
        .onChange(of: ws.selectedURL) { _, _ in
            guard !ws.isSelectionLoaded else { return }     // renamed or moved: still the same song
            writer.end()
            resetPlayback()
            ws.loadSelected()
        }
        .onChange(of: ObjectIdentifier(ws.composition)) { _, _ in compositionLoaded() }
        .onChange(of: playback.tempoOverride) { riyaz.keepTempo() }
        .onChange(of: mode) { _, mode in Mode.last = mode }
        .onChange(of: riyaz.isOpen) { _, isOpen in
            if !isOpen, let song { playback.cue(song) }         // the bar shows the song's own tempo again
        }
        .onChange(of: ws.composition.bpm) { _, _ in
            if !riyaz.isOpen, !playback.isPlaying, !playback.isPaused, let song { playback.cue(song) }
        }
        .onChange(of: prefs.pendingOpenURLs) { _, _ in
            consumePendingURLs()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            ws.engine.kick(after: .milliseconds(200))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            riyaz.setAside()
            ws.flushEdits()
        }
        .sheet(item: $sheetRequest) { req in
            NameSheet(request: req) { value in
                switch req {
                case .newFile(let isGlobal, let folder):
                    riyaz.close()
                    newSong = ws.createNotation(named: value, in: folder?.url, global: isGlobal)
                case .newFolder(let isGlobal):
                    _ = ws.createFolder(named: value, global: isGlobal)
                case .rename(let target):
                    ws.rename(target.url, to: value)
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

    @ViewBuilder
    private var sidebarContent: some View {
        if mode == .riyaz { AlankarList(session: riyaz) } else { songList }
    }

    private var sidebar: some View {
        sidebarContent
            .frame(width: 284)
            // The music has the room while it plays.
            .opacity(playback.isPlaying && !overSidebar ? 0.45 : 1)
            .animation(.easeInOut(duration: 0.4), value: playback.isPlaying && !overSidebar)
            .background(Theme.side)
            .onHover { overSidebar = $0 }
    }

    private var songList: some View {
        LibrarySidebar(
            ws: ws,
            actions: SidebarActions(
                onSelect: { ws.selectedURL = $0 },
                onNewSong: { isGlobal, folder in sheetRequest = .newFile(isGlobal: isGlobal, folder: folder) },
                onNewFolder: { sheetRequest = .newFolder(isGlobal: $0) },
                onRename: { sheetRequest = .rename($0) },
                onDelete: { ws.delete($0) }
            )
        )
    }

    private func signOut() {
        riyaz.close()
        playback.stop()
        ws.stop()
        Task { await session.signOut() }
    }

    private func go(to next: Mode) {
        guard next != mode else { return }
        if mode == .songs {
            writer.end()
            ws.flushEdits()
        }
        switch next {
        case .tanpura: riyaz.openTanpura()
        case .riyaz: riyaz.openRiyaz()
        case .songs: riyaz.close()
        }
    }

    @ViewBuilder
    private var page: some View {
        if mode == .tanpura {
            TanpuraStage(session: riyaz)
        } else if mode == .riyaz {
            RiyazStage(session: riyaz)
        } else if ws.selectedURL == nil {
            VStack(spacing: 20) {
                Text(ws.library.totalCount == 0 ? "Write your first song" : "Choose a song")
                    .font(Theme.serif(.title))
                    .foregroundStyle(Theme.ink)
                if ws.library.totalCount == 0 {
                    SolidButton("New song") { sheetRequest = .newFile(isGlobal: false, folder: nil) }
                }
            }
        } else if let error = ws.loadError {
            VStack(spacing: 16) {
                Text("This song can't be read").font(Theme.serif(.title)).foregroundStyle(Theme.ink)
                Text(error).font(Theme.ui(.body)).foregroundStyle(Theme.soft)
                HStack(spacing: 20) {
                    WordButton("History…", action: showHistory)
                    if let url = ws.selectedURL {
                        WordButton("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                }
            }
            .multilineTextAlignment(.center)
            .padding(40)
        } else if ws.isLoading {
            ProgressView().controlSize(.small)
        } else {
            SongPage(
                composition: ws.composition,
                playback: playback,
                writer: writer,
                isReadOnly: ws.isReadOnly,
                actions: PageActions(onMatra: chooseMatra, onLoop: loop, onDone: writer.end),
                onWrite: { writer.isWriting ? writer.end() : write() },
                onAddToLibrary: {
                    guard let url = ws.selectedURL else { return }
                    Task { await ws.addToLibrary(url) }
                },
                onRestart: { play(from: 0) },
                onPlayingOrder: { showPerformanceEditor = true },
                onHistory: showHistory,
                isSaved: { ws.isSaved }
            )
            .id(ws.selectedURL)
        }
    }

    // MARK: - Playing

    private func togglePlay() {
        if riyaz.isOpen {
            riyaz.togglePlay()
        } else if playback.isPlaying || playback.isPaused {
            playback.togglePause(composition: ws.composition)
        } else if let song {
            play(from: writer.row.flatMap { song.matra(of: writer.cell, in: swaras(over: $0)) } ?? 0)
        }
    }

    /// From a matra of the song, or of the line it is staying on.
    private func play(from matra: Int) {
        guard let song else { return }
        writer.end()
        ws.flushEdits()
        playback.play(song, countsInTime: true, from: playback.loopedStep == nil ? matra : matra % song.taal.matras)
    }

    private func resetPlayback() {
        guard !riyaz.isOpen else { return }
        playback.stop()
        playback.loop(nil)
        playback.tempoOverride = nil        // a tempo chosen for one song is not the next one's
        if let song { playback.cue(song) }
    }

    private func chooseMatra(_ row: Composition.Row, _ cell: Int) {
        guard playback.isPlaying || ws.isReadOnly else { return write(at: row, cell) }
        let swaras = swaras(over: row)
        // A line sung more than once stays in the round that is playing.
        guard let step = playback.currentRow == swaras ? playback.currentStep : ws.composition.step(playing: swaras) else { return }
        if playback.loopedStep != nil, playback.loopedStep != step { playback.loop(nil) }
        playback.seek(ws.composition, stepIndex: step, cell: cell)
    }

    private func loop(_ row: Composition.Row) {
        let song = ws.composition
        if let looped = playback.loopedStep, song.row(ofStep: looped) == row {
            playback.loop(nil)
        } else if let step = playback.currentRow == row ? playback.currentStep : song.step(playing: row) {
            playback.loop(step)
        }
    }

    // MARK: - Writing

    private func write(at row: Composition.Row? = nil, _ cell: Int = 0) {
        guard let song, !ws.isReadOnly else { return }
        let here = row ?? playback.currentRow
        let cell = row == nil ? playback.current?.cell ?? 0 : cell
        playback.stop()
        window.takeKeys()           // the search, the title or another field may have had them
        writer.begin(song, at: here, cell: cell)
    }

    /// A line of words belongs to the swaras above it.
    private func swaras(over row: Composition.Row) -> Composition.Row {
        ws.composition.rows(of: .notation).last { $0.section == row.section && $0.line <= row.line } ?? row
    }

    /// Another song, or a newer copy of this one from the server.
    private func compositionLoaded() {
        if let song, !riyaz.isOpen, !playback.isPlaying, !playback.isPaused { playback.cue(song) }
        if newSong != nil, newSong == ws.selectedURL {
            newSong = nil
            write()
        } else if writer.isWriting {
            writer.begin(ws.composition, at: writer.row, cell: writer.cell)
        }
    }

    /// Keys that no text field has taken.
    private func press(_ event: NSEvent) -> Bool {
        let isEscape = event.characters == "\u{1B}"
        if writer.isWriting {
            if isEscape { writer.end(); return true }
            guard let key = Writer.Key(event) else { return false }
            writer.press(key)
            return true
        }
        switch Writer.Key(event) {
        case .space:
            if !event.isARepeat { togglePlay() }
            return true
        case .up where mode == .riyaz, .down where mode == .riyaz:
            let next = AlankarSession.passes[riyaz.pass].alankar + (event.specialKey == .downArrow ? 1 : -1)
            if Alankar.all.indices.contains(next) { riyaz.go(toAlankar: next) }
            return true
        default:
            return false
        }
    }

    // MARK: - Sheets

    private func showHistory() {
        guard let url = ws.selectedURL else { return }
        writer.end()
        ws.flushEdits()
        let title = ws.composition.title.trimmingCharacters(in: .whitespacesAndNewlines)
        historyTarget = HistoryTarget(
            url: url,
            name: title.isEmpty ? url.deletingPathExtension().lastPathComponent : title,
            canRestore: ws.canEdit(url: url)
        )
    }

    private func consumePendingURLs() {
        let urls = prefs.drainPendingOpenURLs()
        if !urls.isEmpty { riyaz.close() }
        for url in urls {
            ws.importExternal(url)
        }
    }
}

/// A line of news over the page, gone after a few seconds.
private struct Notice: View {
    let ws: LibraryWorkspace

    var body: some View {
        if let notice = ws.notice {
            Text(notice)
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.bg)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Theme.ink, in: Capsule())
                .padding(.bottom, 16)
                .transition(.opacity)
        }
    }
}

// MARK: - Names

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

    private var title: String {
        switch request {
        case .newFile(let isGlobal, let folder):
            if let folder { return "New song in \(folder.name)" }
            return isGlobal ? "New shared song" : "New song"
        case .newFolder(let isGlobal):
            return isGlobal ? "New shared folder" : "New folder"
        case .rename(let target):
            return target.isFolder ? "Rename folder" : "Rename song"
        }
    }

    /// Only where it isn't plain from the title.
    private var subtitle: String? {
        switch request {
        case .newFile(isGlobal: true, _), .newFolder(isGlobal: true): "Everyone who uses Pancham sees this."
        default: nil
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
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(Theme.serif(.heading))
                .foregroundStyle(Theme.ink)

            if let subtitle {
                Text(subtitle).font(Theme.ui(.body)).foregroundStyle(Theme.soft)
            }

            TextField("Name", text: $text)
                .font(Theme.ui(.body))
                .ruledField(isFocused: fieldFocused)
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
        .background(Theme.bg)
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
