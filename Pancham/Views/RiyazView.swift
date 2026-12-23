import SwiftUI

/// The practice screen: alankars on the sitar in Teentaal, or the tanpura alone with the vocal tuner.
struct RiyazView: View {
    let tuner: TunerEngine
    let playback: PlaybackEngine
    let onClose: () -> Void

    private enum Tab: String, CaseIterable {
        case alankars = "Alankars"
        case tanpura = "Tanpura"
    }

    @AppStorage("riyazTab") private var tab = Tab.alankars

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Riyaz")
                    .font(Theme.display(22, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Picker("Practice", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)

                Button {
                    playback.stop()
                    tuner.end()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .padding(7)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Close (Esc)")
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 10)
            .background(Theme.paper)
            Rectangle().fill(Theme.ruleFaint).frame(height: 1)

            switch tab {
            case .alankars: AlankarView(playback: playback)
            case .tanpura:  TanpuraView(tuner: tuner)
            }
        }
        .background(Theme.canvas)
    }
}

/// All the alankars as one practice, with a button for each that jumps to it.
private struct AlankarView: View {
    let playback: PlaybackEngine

    @State private var composition = Alankar.composition()
    /// The tempo last practised at.
    @AppStorage("riyazBPM") private var bpm = Double(Alankar.bpm)
    @State private var notationTempo: Double?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                ForEach(Alankar.Direction.allCases, id: \.self) { direction in
                    HStack(spacing: 8) {
                        Text(direction.rawValue.capitalized)
                            .font(Theme.ui(12, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 44, alignment: .leading)
                        ForEach(Array(zip(Alankar.all, Alankar.starts)), id: \.0) { alankar, start in
                            if alankar.direction == direction {
                                choice(alankar, start: start)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 12)

            NowPlayingView(composition: composition, playback: playback, isPractice: true)
        }
        .onAppear {
            notationTempo = playback.tempoOverride
            playback.tempoOverride = bpm == Double(Alankar.bpm) ? nil : bpm
        }
        .onChange(of: playback.tempoOverride) { _, tempo in
            bpm = tempo ?? Double(Alankar.bpm)
        }
        .onDisappear {
            playback.tempoOverride = notationTempo
        }
    }

    /// The alankar being played, or the first one before anything is.
    private var playing: Alankar {
        guard let row = playback.currentStep, let cell = playback.current?.cell else { return Alankar.all[0] }
        let matra = row * TaalID.teentaal.matras + cell
        return Alankar.all[Alankar.starts.lastIndex { $0 <= matra } ?? 0]
    }

    private func choice(_ alankar: Alankar, start: Int) -> some View {
        let isSelected = alankar == playing
        return Button {
            let (row, cell) = start.quotientAndRemainder(dividingBy: TaalID.teentaal.matras)
            playback.seek(composition, stepIndex: row, cell: cell, loops: true)
        } label: {
            Text(alankar.opening)
                .font(Theme.ui(11.5, weight: isSelected ? .medium : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Theme.paper : Theme.ink)
                .background(isSelected ? Theme.ink : Theme.paper)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isSelected ? Theme.ink : Theme.ruleFaint, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Play from this \(alankar.direction.rawValue)")
    }
}
