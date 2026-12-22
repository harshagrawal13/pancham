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

private struct AlankarView: View {
    let playback: PlaybackEngine

    @State private var compositions = Alankar.all.map { $0.composition() }
    @State private var selected = 0
    /// The tempo last practised at.
    @AppStorage("riyazBPM") private var bpm = Double(Alankar.bpm)
    @State private var notationTempo: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(Array(Alankar.all.enumerated()), id: \.element.id) { index, alankar in
                    choice(alankar, isSelected: index == selected) {
                        selected = index
                        playback.play(compositions[index], loops: true)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 12)

            NowPlayingView(composition: compositions[selected], playback: playback, isPractice: true)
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

    private func choice(_ alankar: Alankar, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(alankar.name)
                    .font(Theme.ui(12, weight: .medium))
                Text(alankar.opening)
                    .font(Theme.ui(10.5))
                    .opacity(0.75)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Theme.paper : Theme.ink)
            .background(isSelected ? Theme.ink : Theme.paper)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isSelected ? Theme.ink : Theme.ruleFaint, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Play \(alankar.name)")
    }
}
