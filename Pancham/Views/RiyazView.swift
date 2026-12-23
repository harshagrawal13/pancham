import SwiftUI

/// The practice screen. What to practise is on the left, what to sing in the middle, and how it sounds along the
/// bottom: the alankars on the sitar in Teentaal, or the tanpura alone with the vocal tuner.
struct RiyazView: View {
    let tuner: TunerEngine
    let playback: PlaybackEngine
    let onClose: () -> Void

    @AppStorage("riyazOnTanpura") private var onTanpura = false
    /// One Sa for the whole practice.
    @AppStorage("riyazSa") private var sa = 61
    /// The tempo last practised at.
    @AppStorage("riyazBPM") private var bpm = Double(AlankarSession.bpm)

    /// The breakdown of the last session, kept until the next one.
    @AppStorage("riyazBreakdown") private var lastBreakdown = Data()

    @State private var listener = RiyazListener()
    @State private var showsBreakdown = false
    @State private var composition = AlankarSession.composition()
    /// The pass to start from. Once the music plays, it decides which one is shown.
    @State private var chosen = 0
    @State private var notationTempo: Double?
    @State private var notationSa: Int?

    private static let matras = TaalID.teentaal.matras

    /// The matra being played, counted from the start of the practice. Nil before anything is.
    private var matra: Int? {
        guard let row = playback.currentStep, let cell = playback.current?.cell else { return nil }
        return row * Self.matras + cell
    }

    var body: some View {
        let index = matra.map(AlankarSession.index(atMatra:)) ?? chosen
        let breakdown = try? JSONDecoder().decode(Breakdown.self, from: lastBreakdown)
        let isReview = listener.state == .grading || (showsBreakdown && breakdown != nil)

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                RiyazList(
                    selected: isReview ? .breakdown : onTanpura ? .tanpura : .alankar(AlankarSession.passes[index].alankar),
                    breakdown: breakdown,
                    onTanpura: openTanpura,
                    onBreakdown: openBreakdown,
                    onAlankar: { open(AlankarSession.firstPass(of: $0)) }
                )
                    .frame(width: 248)

                Group {
                    if listener.state == .grading {
                        Text("Going over what you sang…")
                            .font(Theme.display(22))
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isReview, let breakdown {
                        BreakdownView(breakdown: breakdown, tempo: Int(playback.effectiveBPM)) { playback.tempoOverride = Double($0) }
                    } else if onTanpura {
                        TanpuraView(tuner: tuner)
                    } else {
                        AlankarView(index: index, matra: matra, countdown: playback.countdown, error: playback.audioError,
                                    listening: listening, onPass: open, onMatra: jump)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .topTrailing) { closeButton.padding(14) }
            }

            Rectangle().fill(Theme.ruleFaint).frame(height: 1)
            if onTanpura, !isReview {
                TanpuraControls(tuner: tuner, sa: $sa)
            } else {
                AlankarControls(
                    playback: playback,
                    sa: $sa,
                    onPlay: { togglePlay(index) },
                    onRestart: { start(AlankarSession.firstPass(of: AlankarSession.passes[index].alankar)) },
                    onFinish: listener.state == .listening ? finish : nil
                )
            }
        }
        .background(Theme.canvas)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard !onTanpura || showsBreakdown else { return .ignored }
            togglePlay(index)
            return .handled
        }
        .onAppear {
            notationTempo = playback.tempoOverride
            notationSa = playback.tonicMidi
            playback.tempoOverride = bpm == Double(AlankarSession.bpm) ? nil : bpm
            playback.cue(composition)
            tune()
            playback.onFinish = finish
        }
        .onChange(of: sa) { _, _ in tune() }
        .onChange(of: playback.tempoOverride) { _, tempo in
            bpm = tempo ?? Double(AlankarSession.bpm)
        }
        .onDisappear {
            playback.onFinish = nil
            listener.cancel(playback)
            playback.stop()
            playback.tempoOverride = notationTempo
            if let notationSa { playback.tonicMidi = notationSa }
        }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.escape, modifiers: [])
        .help("Close (Esc)")
        .accessibilityLabel("Close")
    }

    // MARK: - Practice

    /// The sitar and tabla reach one octave of Sas, so they play the same note in the octave they have.
    private func tune() {
        tuner.tonicMidi = sa
        let lowest = PlaybackEngine.tonicRange.lowerBound
        playback.tonicMidi = lowest + ((sa - lowest) % 12 + 12) % 12
    }

    private var listening: String? {
        guard listener.state == .listening else { return nil }
        return switch listener.trouble {
        case nil: "Listening"
        case .notAllowed: "Not graded: the microphone is off in System Settings"
        case .noMicrophone: "Not graded: no microphone"
        }
    }

    /// Someone who has sung for a while wants to hear how it went, however they stop.
    private var hasSung: Bool { listener.state == .listening && listener.trouble == nil && listener.matras >= 2 * Breakdown.enoughNotes }

    private func close() {
        playback.stop()
        if hasSung {
            finish()
        } else if listener.state != .grading {
            tuner.end()
            onClose()
        }
    }

    private func finish() {
        guard listener.state == .listening else { return }
        playback.stop()
        Task {
            let breakdown = await listener.finish(playback, sa: sa)
            lastBreakdown = (try? JSONEncoder().encode(breakdown)) ?? Data()
            showsBreakdown = true
        }
    }

    private func openBreakdown() {
        guard listener.state != .grading else { return }
        playback.stop()
        if hasSung { finish() } else { showsBreakdown = true }
    }

    private func openTanpura() {
        guard listener.state != .grading else { return }
        playback.stop()
        if hasSung {
            finish()
        } else {
            listener.cancel(playback)
            showsBreakdown = false
            onTanpura = true
        }
    }

    /// Carries on from the pass while the music plays; otherwise only shows it, for Play to start from.
    private func open(_ index: Int) {
        guard listener.state != .grading else { return }
        let playing = playback.isPlaying && playback.countdown == nil && !onTanpura
        onTanpura = false
        showsBreakdown = false
        chosen = index
        if playing {
            jump(to: AlankarSession.passes[index].start)
        } else {
            playback.stop()
        }
    }

    private func start(_ index: Int) {
        guard listener.state != .grading else { return }
        chosen = index
        onTanpura = false
        showsBreakdown = false
        Task {
            await listener.start(with: playback)
            // Closed while macOS was asking about the microphone.
            guard listener.state == .listening else { return }
            playback.play(composition, withCountdown: true, countsInTime: true, from: AlankarSession.passes[index].start)
        }
    }

    private func togglePlay(_ index: Int) {
        if playback.isPlaying || playback.isPaused {
            playback.togglePause(composition: composition)
        } else {
            start(index)
        }
    }

    private func jump(to matra: Int) {
        let (row, cell) = matra.quotientAndRemainder(dividingBy: Self.matras)
        playback.seek(composition, stepIndex: row, cell: cell)
    }
}

/// Everything there is to practise. The alankars follow one another in this order.
private struct RiyazList: View {
    enum Item: Equatable {
        case tanpura, breakdown, alankar(Int)
    }

    let selected: Item
    let breakdown: Breakdown?
    let onTanpura: () -> Void
    let onBreakdown: () -> Void
    let onAlankar: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Riyaz")
                .font(Theme.display(24, weight: .medium))
                .foregroundStyle(Theme.paper)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)

            row("Tanpura and tuner", isSelected: selected == .tanpura, action: onTanpura)
            if let breakdown {
                row("Last breakdown", detail: breakdown.score.map { "\($0), \(Breakdown.grade($0).lowercased()), at \(breakdown.bpm) BPM" } ?? "Not graded",
                    isSelected: selected == .breakdown, action: onBreakdown)
            }
            Spacer().frame(height: 8)

            ForEach(Alankar.all.indices, id: \.self) { index in
                row("Alankar \(index + 1)", detail: Alankar.all[index].name, isSelected: selected == .alankar(index)) { onAlankar(index) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 18)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
    }

    private func row(_ title: String, detail: String? = nil, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.ui(13, weight: .medium))
                    .foregroundStyle(Theme.paper)
                if let detail {
                    Text(detail)
                        .font(Theme.ui(11.5))
                        .foregroundStyle(Theme.paper.opacity(isSelected ? 0.9 : 0.62))
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What is being practised, above the notes.
struct StageTitle: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.display(30, weight: .medium))
                .foregroundStyle(Theme.ink)
            Text(detail)
                .font(Theme.ui(12.5))
                .foregroundStyle(Theme.muted)
        }
        .padding(.trailing, 40)
    }
}

struct AudioErrorBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(Theme.ui(12))
            .foregroundStyle(Theme.danger)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}
