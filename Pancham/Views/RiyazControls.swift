import SwiftUI

/// The bar under the alankars: play them, finish the session, and set its tempo, Sa and the volume of each sound.
struct AlankarControls: View {
    @Bindable var playback: PlaybackEngine
    @Binding var sa: Int
    let onPlay: () -> Void
    let onRestart: () -> Void
    /// Nil before a session has begun.
    let onFinish: (() -> Void)?

    var body: some View {
        let isRunning = playback.isPlaying || playback.countdown != nil
        ControlBar {
            BarButton(title: isRunning ? "Pause" : (playback.isPaused ? "Resume" : "Play"),
                      icon: isRunning ? "pause.fill" : "play.fill", color: Theme.ink, action: onPlay)
                .help("Space")

            Button(action: onRestart) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Start this alankar again")
            .accessibilityLabel("Start this alankar again")

            if let onFinish {
                Button("Finish", action: onFinish)
                    .buttonStyle(.plain)
                    .font(Theme.ui(14, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(height: 36)
                    .help("End the session and see how it went")
            }

            Labelled("Tempo") { TempoControl(playback: playback) }
            Labelled("Sa") { SaControl(sa: $sa) }
            Spacer(minLength: 0)
            Labelled("Sitar") { VolumeSlider(volume: $playback.sitarVolume) }
            Labelled("Tanpura", isOn: $playback.droneEnabled) {
                VolumeSlider(volume: $playback.droneVolume).disabled(!playback.droneEnabled)
            }
            VStack(alignment: .leading, spacing: 5) {
                Picker("Beat", selection: $playback.beat) {
                    ForEach(PlaybackEngine.Beat.allCases) { Text($0 == .off ? "No beat" : $0.rawValue).tag($0) }
                }
                .labelsHidden()
                .controlSize(.mini)
                .fixedSize()
                .frame(height: 16)
                VolumeSlider(volume: playback.beat == .click ? $playback.metronomeVolume : $playback.tablaVolume)
                    .disabled(playback.beat == .off)
            }
        }
    }
}

/// The bar under the tuner: score a session, and set the tanpura.
struct TanpuraControls: View {
    @Bindable var tuner: TunerEngine
    @Binding var sa: Int

    var body: some View {
        ControlBar {
            BarButton(title: tuner.sessionActive ? "Finish" : "Score my singing",
                      icon: tuner.sessionActive ? "stop.fill" : "mic.fill",
                      color: tuner.sessionActive ? Theme.danger : Theme.ink) {
                tuner.sessionActive ? tuner.endSession() : tuner.startSession()
            }
            .disabled(!tuner.isListening)
            .opacity(tuner.isListening ? 1 : 0.45)

            Labelled("Sa") { SaControl(sa: $sa) }
            Spacer(minLength: 0)
            Labelled("First string") {
                Picker("First string", selection: $tuner.topString) {
                    ForEach(TanpuraTuning.FirstString.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 132)
            }
            Labelled("Tanpura", isOn: $tuner.droneOn) {
                VolumeSlider(volume: $tuner.droneVolume).disabled(!tuner.droneOn)
            }
        }
    }
}

// MARK: - Parts

private struct ControlBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .bottom, spacing: 22) { content }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(Theme.paper)
    }
}

private struct BarButton: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(Theme.ui(14, weight: .medium))
                .frame(minWidth: 92)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .foregroundStyle(Theme.paper)
                .background(color, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A control under its name, with a switch beside the name for a sound that can be off.
private struct Labelled<Content: View>: View {
    let title: String
    var isOn: Binding<Bool>?
    let content: Content

    init(_ title: String, isOn: Binding<Bool>? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.isOn = isOn
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title)
                    .font(Theme.ui(11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                if let isOn {
                    Toggle(title, isOn: isOn)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                }
            }
            .frame(height: 16)
            content.frame(height: 27)
        }
        .fixedSize(horizontal: true, vertical: true)
    }
}

private struct VolumeSlider: View {
    @Binding var volume: Float

    var body: some View {
        Slider(value: $volume, in: 0...1)
            .controlSize(.small)
            .frame(width: 112, height: 27)
    }
}

/// Moves Sa by a semitone, named as a note and as the harmonium key.
private struct SaControl: View {
    @Binding var sa: Int

    var body: some View {
        HStack(spacing: 2) {
            step("minus", by: -1, help: "Lower Sa")
            Text("\(TunerEngine.noteName(sa)) · \(TunerEngine.harmoniumKey(sa))")
                .font(Theme.ui(12))
                .foregroundStyle(Theme.ink)
                .frame(width: 92)
            step("plus", by: 1, help: "Raise Sa")
        }
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ruleFaint, lineWidth: 1))
    }

    private func step(_ symbol: String, by delta: Int, help: String) -> some View {
        Button { sa += delta } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 26, height: 27)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!TunerEngine.saRange.contains(sa + delta))
        .help(help)
        .accessibilityLabel(help)
    }
}
