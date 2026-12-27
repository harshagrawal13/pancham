import SwiftUI

/// One song: read it, play it from any matra, or write on it. The keys to write with take the place of the dock.
struct SongView: View {
    let ws: LibraryWorkspace
    let playback: PlaybackEngine
    @Binding var newSong: URL?

    @State private var writer = Writer()
    @State private var undo = UndoManager()
    @State private var open: Sheet?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Sheet: String, Identifiable {
        case details, order, history
        var id: Self { self }
    }

    /// The open song, once it can be played.
    private var song: Composition? {
        ws.selectedURL == nil || ws.loadError != nil || ws.isLoading ? nil : ws.composition
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let song {
                    if writer.isWriting {
                        WritingKeys(writer: writer, composition: song)
                    } else {
                        Dock(source: .song(song), playback: playback, onPlay: togglePlay)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { tools }
            .toolbarVisibility(.hidden, for: .tabBar)
            .onAppear {
                writer.onSwara = { [playback] in playback.audition($0) }
                playback.stop()
                playback.loop(nil)
                playback.tempoOverride = nil            // a tempo chosen for one song is not the next one's
                songLoaded()
            }
            .onDisappear {
                writer.end()
                playback.stop()
                playback.loop(nil)
                playback.tempoOverride = nil
            }
            .onChange(of: song.map(ObjectIdentifier.init)) { songLoaded() }
            .onChange(of: ws.composition.bpm) {
                if !playback.isPlaying, !playback.isPaused, let song { playback.cue(song) }
            }
            .sheet(item: $open) { sheet in
                switch sheet {
                case .details: SongDetails(composition: ws.composition)
                case .order: PerformanceEditorView(composition: ws.composition)
                case .history:
                    if let url = ws.selectedURL {
                        HistoryView(engine: ws.engine, url: url, name: ws.composition.title, canRestore: ws.canEdit(url: url))
                    }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let error = ws.loadError {
            VStack(spacing: 14) {
                Text("This song can't be read").font(Theme.serif(.heading)).foregroundStyle(Theme.ink)
                Text(error).font(Theme.ui(.body)).foregroundStyle(Theme.soft)
                WordButton("History") { open = .history }
            }
            .multilineTextAlignment(.center)
            .padding(Theme.margin)
        } else if let song {
            page(song)
        } else {
            ProgressView()
        }
    }

    private func page(_ song: Composition) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    heading(song).opacity(playback.isPlaying ? 0.35 : 1)
                    ForEach(Array(song.sections.enumerated()), id: \.element.id) { index, section in
                        VStack(alignment: .leading, spacing: 10) {
                            if !section.name.trimmingCharacters(in: .whitespaces).isEmpty {
                                Text(section.name).font(Theme.serif(for: section.name, .heading)).foregroundStyle(Theme.ink)
                                    .opacity(playback.isPlaying ? 0.35 : 1)
                            }
                            PhoneTable(section: section, index: index, composition: song, playback: playback, writer: writer,
                                       onMatra: { choose($0, $1) }, onLoop: loop)
                            if writer.isWriting {
                                WordButton("Add a line") { song.addLine(type: .notation, toSection: section.id) }
                            }
                        }
                    }
                    if writer.isWriting { WordButton("Add a section") { song.addSection() } }
                    if !song.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(song.notes).font(Theme.ui(.body)).lineSpacing(4).foregroundStyle(Theme.soft).textSelection(.enabled)
                            .opacity(playback.isPlaying ? 0.35 : 1)
                    }
                }
                .animation(.easeInOut(duration: 0.4), value: playback.isPlaying)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 32)
            }
            .onChange(of: playback.currentRow) { _, row in
                guard let row, playback.isPlaying else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { scroller.scrollTo(row, anchor: .center) }
            }
            .onChange(of: writer.row) { _, row in
                // Once a line that was just added has been laid out.
                if let row { DispatchQueue.main.async { withAnimation { scroller.scrollTo(row, anchor: .center) } } }
            }
        }
    }

    private func heading(_ song: Composition) -> some View {
        let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title.isEmpty ? "Untitled" : title)
                .font(Theme.serif(for: title, .display))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text([song.raga, song.taal.name, song.laya].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", "))
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.soft)
        }
    }

    @ToolbarContentBuilder
    private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if let song {
                if writer.isWriting {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo.undo() }
                    Button("Song details", systemImage: "info.circle") { open = .details }
                    Button("Done") { writer.end(); ws.flushEdits() }.fontWeight(.semibold)
                } else {
                    if ws.isReadOnly {
                        Button("Add to my library") {
                            if let url = ws.selectedURL { Task { await ws.addToLibrary(url) } }
                        }
                    } else {
                        Button("Write", systemImage: "square.and.pencil") { write(at: playback.currentRow, playback.current?.cell ?? 0) }
                    }
                    Menu("More for this song", systemImage: "ellipsis") {
                        Button("Play from the beginning", systemImage: "backward.end") { play(from: 0) }
                        if !ws.isReadOnly {
                            Button("Details", systemImage: "info.circle") { open = .details }
                            if song.form.isStructured {
                                Button("Playing order", systemImage: "list.number") { open = .order }
                            }
                        }
                        Button("History", systemImage: "clock") { ws.flushEdits(); open = .history }
                    }
                }
            }
        }
    }

    // MARK: - Playing

    private func togglePlay() {
        if playback.isPlaying || playback.isPaused {
            playback.togglePause(composition: ws.composition)
        } else {
            play(from: 0)
        }
    }

    /// From a matra of the song, or of the line it is staying on.
    private func play(from matra: Int) {
        guard let song else { return }
        ws.flushEdits()
        playback.play(song, countsInTime: true, from: playback.loopedStep == nil ? matra : matra % song.taal.matras)
    }

    /// Writes there, or plays from there.
    private func choose(_ row: Composition.Row, _ cell: Int) {
        guard let song else { return }
        if writer.isWriting { return writer.begin(song, at: row, cell: cell) }
        // A line of words belongs to the swaras above it.
        let swaras = song.rows(of: .notation).last { $0.section == row.section && $0.line <= row.line } ?? row
        // A line sung more than once stays in the round that is playing.
        guard let step = playback.currentRow == swaras ? playback.currentStep : song.step(playing: swaras) else { return }
        if playback.loopedStep != nil, playback.loopedStep != step { playback.loop(nil) }
        playback.seek(song, stepIndex: step, cell: cell)
    }

    private func loop(_ row: Composition.Row) {
        guard let song else { return }
        if let looped = playback.loopedStep, song.row(ofStep: looped) == row {
            playback.loop(nil)
        } else if let step = playback.currentRow == row ? playback.currentStep : song.step(playing: row) {
            playback.loop(step)
        }
    }

    // MARK: - Writing

    private func write(at row: Composition.Row? = nil, _ cell: Int = 0) {
        guard let song, !ws.isReadOnly else { return }
        playback.stop()
        writer.begin(song, at: row, cell: row == nil ? 0 : cell)
    }

    /// This song, or a newer copy of it from the server.
    private func songLoaded() {
        guard let song else { return }
        song.undoManager = undo
        if !playback.isPlaying, !playback.isPaused { playback.cue(song) }
        if newSong != nil, newSong?.standardizedFileURL == ws.selectedURL {
            newSong = nil
            write()
        } else if writer.isWriting {
            writer.begin(song, at: writer.row, cell: writer.cell)
        }
    }
}
