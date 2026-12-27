import SwiftUI

/// The three modes of one account, as tabs. What sounds is shared by all of them, and only one of them sounds at a time.
struct PhoneLibrary: View {
    let session: AuthSession
    let prefs: Preferences

    @State private var ws: LibraryWorkspace
    @State private var playback: PlaybackEngine
    @State private var riyaz: RiyazSession
    @State private var sounds: SoundGuard
    /// Whether Songs shows a song rather than the list.
    @State private var isSongOpen = false

    @Environment(\.scenePhase) private var phase

    init(session: AuthSession, account: Account, prefs: Preferences) {
        self.session = session
        self.prefs = prefs
        let playback = PlaybackEngine()
        let ws = LibraryWorkspace(session: session, account: account)
        let riyaz = RiyazSession(playback: playback, tuner: TunerEngine(), log: PracticeLog(folder: ws.storage.practiceRoot))
        self._ws = State(initialValue: ws)
        self._playback = State(initialValue: playback)
        self._riyaz = State(initialValue: riyaz)
        self._sounds = State(initialValue: SoundGuard(playback: playback, riyaz: riyaz))
    }

    private var mode: Mode {
        !riyaz.isOpen ? .songs : riyaz.page.isTanpura ? .tanpura : .riyaz
    }

    var body: some View {
        TabView(selection: Binding { mode } set: { go(to: $0) }) {
            Tab(Mode.tanpura.name, systemImage: "tuningfork", value: Mode.tanpura) {
                PhoneTanpura(session: riyaz)
            }
            Tab(Mode.riyaz.name, systemImage: "music.microphone", value: Mode.riyaz) {
                PhoneRiyaz(session: riyaz)
            }
            Tab(Mode.songs.name, systemImage: "music.note.list", value: Mode.songs) {
                SongList(ws: ws, playback: playback, isShown: mode == .songs, isSongOpen: $isSongOpen, onSignOut: signOut)
            }
        }
        .overlay(alignment: .top) { Notice(ws: ws) }
        .onAppear {
            riyaz.onLateBreakdown = { [ws] in ws.flash("Your riyaz is graded. Open Riyaz to see how it went.") }
            ws.start()
            go(to: Mode.last ?? .riyaz)
            openPending()
        }
        .onDisappear {
            riyaz.close()
            playback.stop()
            ws.stop()
        }
        .onChange(of: playback.tempoOverride) { riyaz.keepTempo() }
        .onChange(of: mode) { _, mode in Mode.last = mode }
        .onChange(of: sounds.isSounding, initial: true) { sounds.update() }
        .onChange(of: prefs.pendingOpenURLs) { openPending() }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: ws.engine.kick(after: .milliseconds(200))
            case .background: syncBeforeSleep()
            default: break
            }
        }
    }

    private func go(to next: Mode) {
        guard next != mode else { return }
        switch next {
        case .tanpura: riyaz.openTanpura()
        case .riyaz: riyaz.openRiyaz()
        case .songs: riyaz.close()
        }
    }

    private func signOut() {
        riyaz.close()
        playback.stop()
        ws.stop()
        Task { await session.signOut() }
    }

    private func openPending() {
        let urls = prefs.drainPendingOpenURLs()
        if !urls.isEmpty { go(to: .songs) }
        for url in urls {
            let isScoped = url.startAccessingSecurityScopedResource()
            if ws.importExternal(url) { isSongOpen = true }
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
    }

    /// iOS stops the app soon after it is left, so what was just written goes to the server first.
    private func syncBeforeSleep() {
        ws.flushEdits()
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName: "Sync", expirationHandler: end)
        Task {
            await ws.engine.syncNow()
            end()
        }
    }
}

/// A line of news over the page, gone after a few seconds.
private struct Notice: View {
    let ws: LibraryWorkspace

    var body: some View {
        ZStack {
            if let notice = ws.notice {
                Text(notice)
                    .font(Theme.ui(.label))
                    .foregroundStyle(Theme.bg)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal, Theme.margin)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: ws.notice)
    }
}
