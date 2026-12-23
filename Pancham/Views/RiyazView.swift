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

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                RiyazList(
                    selected: onTanpura ? nil : AlankarSession.passes[index].alankar,
                    onTanpura: openTanpura,
                    onAlankar: { open(AlankarSession.firstPass(of: $0)) }
                )
                    .frame(width: 248)

                Group {
                    if onTanpura {
                        TanpuraView(tuner: tuner)
                    } else {
                        AlankarView(index: index, matra: matra, countdown: playback.countdown, error: playback.audioError,
                                    onPass: open, onMatra: jump)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .topTrailing) { closeButton.padding(14) }
            }

            Rectangle().fill(Theme.ruleFaint).frame(height: 1)
            if onTanpura {
                TanpuraControls(tuner: tuner, sa: $sa)
            } else {
                AlankarControls(
                    playback: playback,
                    sa: $sa,
                    onPlay: { togglePlay(index) },
                    onRestart: { start(AlankarSession.firstPass(of: AlankarSession.passes[index].alankar)) }
                )
            }
        }
        .background(Theme.canvas)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard !onTanpura else { return .ignored }
            togglePlay(index)
            return .handled
        }
        .onAppear {
            notationTempo = playback.tempoOverride
            notationSa = playback.tonicMidi
            playback.tempoOverride = bpm == Double(AlankarSession.bpm) ? nil : bpm
            playback.cue(composition)
            tune()
        }
        .onChange(of: sa) { _, _ in tune() }
        .onChange(of: playback.tempoOverride) { _, tempo in
            bpm = tempo ?? Double(AlankarSession.bpm)
        }
        .onDisappear {
            playback.stop()
            playback.tempoOverride = notationTempo
            if let notationSa { playback.tonicMidi = notationSa }
        }
    }

    private var closeButton: some View {
        Button {
            playback.stop()
            tuner.end()
            onClose()
        } label: {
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

    private func openTanpura() {
        playback.stop()
        onTanpura = true
    }

    /// Carries on from the pass while the music plays; otherwise only shows it, for Play to start from.
    private func open(_ index: Int) {
        let playing = playback.isPlaying && playback.countdown == nil && !onTanpura
        onTanpura = false
        chosen = index
        if playing {
            jump(to: AlankarSession.passes[index].start)
        } else {
            playback.stop()
        }
    }

    private func start(_ index: Int) {
        chosen = index
        playback.play(composition, withCountdown: true, loops: true, from: AlankarSession.passes[index].start)
    }

    private func togglePlay(_ index: Int) {
        if playback.isPlaying || playback.isPaused {
            playback.togglePause(composition: composition, loops: true)
        } else {
            start(index)
        }
    }

    private func jump(to matra: Int) {
        let (row, cell) = matra.quotientAndRemainder(dividingBy: Self.matras)
        playback.seek(composition, stepIndex: row, cell: cell, loops: true)
    }
}

/// Everything there is to practise. The alankars follow one another in this order.
private struct RiyazList: View {
    /// Nil while the tanpura is open.
    let selected: Int?
    let onTanpura: () -> Void
    let onAlankar: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Riyaz")
                .font(Theme.display(24, weight: .medium))
                .foregroundStyle(Theme.paper)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)

            row("Tanpura and tuner", isSelected: selected == nil, action: onTanpura)
                .padding(.bottom, 8)

            ForEach(Alankar.all.indices, id: \.self) { index in
                row("Alankar \(index + 1)", detail: Alankar.all[index].name, isSelected: selected == index) { onAlankar(index) }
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
