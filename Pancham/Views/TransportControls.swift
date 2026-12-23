import SwiftUI

/// Tempo, play and pause, restart, and the sound settings.
struct TransportControls: View {
    let composition: Composition
    @Bindable var playback: PlaybackEngine
    /// Riyaz: repeats until stopped.
    var loops = false

    @State private var showSettings = false

    private static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    var body: some View {
        HStack(spacing: 8) {
            tempoControl

            Button {
                playback.togglePause(composition: composition, loops: loops)
            } label: {
                Label(
                    (playback.isPlaying || playback.countdown != nil) ? "Pause" : (playback.isPaused ? "Resume" : (loops ? "Play" : "Replay")),
                    systemImage: (playback.isPlaying || playback.countdown != nil) ? "pause.fill" : "play.fill"
                )
                .font(Theme.ui(12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Theme.ink)
                .foregroundStyle(Theme.paper)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)

            Button {
                playback.restart(composition, loops: loops)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .padding(7)
                    .background(Theme.paper)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ruleFaint, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Restart")

            Button {
                showSettings.toggle()
            } label: {
                Label("Sound", systemImage: "slider.horizontal.3")
                    .font(Theme.ui(12))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.paper)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ruleFaint, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showSettings, arrowEdge: .bottom) {
                settingsPopover
            }
        }
    }

    /// − and + move the tempo by 5; the number goes back to the notation's own tempo.
    private var tempoControl: some View {
        HStack(spacing: 2) {
            tempoStep("minus", by: -5, help: "Slower")
            Button {
                playback.tempoOverride = nil
            } label: {
                Text("\(Int(playback.effectiveBPM)) BPM")
                    .font(Theme.mono(12))
                    .foregroundStyle(playback.tempoOverride == nil ? Theme.ink : Theme.accent)
                    .frame(width: 62)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(playback.tempoOverride != nil)
            .help(playback.tempoOverride == nil ? "Tempo" : "Back to the written tempo")
            tempoStep("plus", by: 5, help: "Faster")
        }
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ruleFaint, lineWidth: 1))
    }

    private func tempoStep(_ symbol: String, by delta: Double, help: String) -> some View {
        Button {
            playback.tempoOverride = min(PlaybackEngine.maxBPM, max(PlaybackEngine.minBPM, playback.effectiveBPM + delta))
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 26, height: 27)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func beatVolume(_ label: String, _ volume: Binding<Float>) -> some View {
        HStack {
            Text(label).font(Theme.ui(12)).frame(width: 56, alignment: .leading)
            Slider(value: volume, in: 0...1)
        }
    }

    private var settingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SOUND")
                .font(Theme.ui(10, weight: .medium))
                .tracking(2.0)
                .foregroundStyle(Theme.muted)

            // Sa (Scale)
            HStack {
                Text("Sa").font(Theme.ui(12)).foregroundStyle(Theme.ink)
                Spacer()
                Picker("", selection: $playback.tonicMidi) {
                    ForEach(Array(PlaybackEngine.tonicRange), id: \.self) { midi in
                        let name = Self.noteNames[midi % 12]
                        let oct = (midi / 12) - 1
                        Text("\(name)\(oct)").tag(midi)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
            }

            Divider()

            HStack {
                Text("Sitar").font(Theme.ui(12)).frame(width: 56, alignment: .leading)
                Slider(value: $playback.sitarVolume, in: 0...1)
            }

            // Tanpura on/off and its volume
            HStack {
                Text("Tanpura").font(Theme.ui(12)).frame(width: 56, alignment: .leading)
                Slider(value: $playback.droneVolume, in: 0...1)
                    .disabled(!playback.droneEnabled)
                Toggle("Tanpura", isOn: $playback.droneEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }

            // Beat: tabla theka or click, and its volume
            HStack {
                Text("Beat").font(Theme.ui(12)).foregroundStyle(Theme.ink)
                Spacer()
                Picker("", selection: $playback.beat) {
                    ForEach(PlaybackEngine.Beat.allCases) { beat in
                        Text(beat.rawValue).tag(beat)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170, alignment: .trailing)
            }

            switch playback.beat {
            case .tabla: beatVolume("Tabla", $playback.tablaVolume)
            case .click: beatVolume("Click", $playback.metronomeVolume)
            case .off:   EmptyView()
            }
        }
        .padding(16)
        .frame(width: 290)
        .background(Theme.paper)
    }
}

/// 3-2-1 over the whole screen, before the music starts.
struct CountdownOverlay: View {
    let playback: PlaybackEngine

    var body: some View {
        if let count = playback.countdown {
            ZStack {
                Theme.ink.opacity(0.28).ignoresSafeArea()
                VStack(spacing: 8) {
                    Text("\(count)")
                        .font(Theme.display(84, weight: .medium))
                        .foregroundStyle(Theme.paper)
                    Text("Starting in \(Int(playback.effectiveBPM)) BPM")
                        .font(Theme.ui(12))
                        .tracking(1.4)
                        .foregroundStyle(Theme.paper.opacity(0.85))
                }
                .padding(.horizontal, 48)
                .padding(.vertical, 32)
                .background(Theme.ink.opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .transition(.opacity)
        }
    }
}
