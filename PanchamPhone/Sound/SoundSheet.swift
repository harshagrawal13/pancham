import SwiftUI

/// Sa, the tempo and how loud each sound is. The page stays in view and in use above it.
struct SoundSheet: View {
    let source: SoundSource
    @Bindable var playback: PlaybackEngine

    @State private var height: CGFloat = 320

    var body: some View {
        VStack(spacing: 20) {
            if let session {
                @Bindable var session = session
                sa($session.sa, in: TunerEngine.saRange)
            } else {
                sa($playback.tonicMidi, in: PlaybackEngine.tonicRange)
            }
            if !source.isTanpura { tempo }
            Rectangle().fill(Theme.line).frame(height: 1)
            levels
        }
        .padding(.horizontal, 24)
        .padding(.top, 32)
        .padding(.bottom, 12)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.side)
        .presentationBackgroundInteraction(.enabled)
    }

    private var session: RiyazSession? {
        if case .riyaz(let session) = source { session } else { nil }
    }

    // MARK: - Sa and tempo

    private func sa(_ sa: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        StepRow(title: "Sa", value: "\(TunerEngine.noteName(sa.wrappedValue)), \(TunerEngine.harmoniumKey(sa.wrappedValue))",
                help: ("Lower Sa", "Raise Sa"), canStep: { range.contains(sa.wrappedValue + $0) }) { sa.wrappedValue += $0 }
    }

    private var tempo: some View {
        let range = PlaybackEngine.minBPM...PlaybackEngine.maxBPM
        return VStack(spacing: 4) {
            StepRow(title: "Tempo", value: "\(Int(playback.effectiveBPM)) BPM", help: ("Slower", "Faster"),
                    canStep: { $0 < 0 ? playback.effectiveBPM > range.lowerBound : playback.effectiveBPM < range.upperBound }) {
                playback.tempoOverride = min(range.upperBound, max(range.lowerBound, playback.effectiveBPM + Double($0) * 5))
            }
            if playback.tempoOverride != nil {
                WordButton(session == nil ? "Back to the written tempo" : "Back to \(AlankarSession.bpm)", onColor: Theme.accent) {
                    playback.tempoOverride = nil
                }
            }
        }
    }

    // MARK: - Volumes

    @ViewBuilder
    private var levels: some View {
        if let session, session.page.usesTuner {
            @Bindable var tuner = session.tuner
            LevelRow(name: "Tanpura", volume: $tuner.droneVolume)
        } else if source.isTheka {
            LevelRow(name: "Tabla", volume: $playback.tablaVolume)
            LevelRow(name: "Tanpura", volume: $playback.droneVolume)
        } else {
            LevelRow(name: "Sitar", isOn: $playback.sitarEnabled, volume: $playback.sitarVolume)
            LevelRow(name: "Tanpura", isOn: $playback.droneEnabled, volume: $playback.droneVolume)
            LevelRow(name: "Beat", volume: playback.beat == .click ? $playback.metronomeVolume : $playback.tablaVolume)
                .disabled(playback.beat == .off)
                .opacity(playback.beat == .off ? 0.4 : 1)
            Picker("Beat", selection: $playback.beat) {
                ForEach(PlaybackEngine.Beat.allCases) { Text($0 == .off ? "No beat" : $0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}

private struct StepRow: View {
    let title: String
    let value: String
    let help: (less: String, more: String)
    let canStep: (Int) -> Bool
    let onStep: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(title).font(Theme.ui(.body)).foregroundStyle(Theme.soft)
            Spacer(minLength: 12)
            step("minus", -1, help.less)
            Text(value).font(Theme.ui(.body, weight: .medium)).monospacedDigit().foregroundStyle(Theme.ink).frame(width: 118)
            step("plus", 1, help.more)
        }
    }

    private func step(_ symbol: String, _ delta: Int, _ help: String) -> some View {
        Button { onStep(delta) } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(canStep(delta) ? Theme.ink : Theme.faded)
                .frame(width: 52, height: 48)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!canStep(delta))
        .accessibilityLabel(help)
    }
}

/// A sound: its name turns it off and on, where it can be off.
private struct LevelRow: View {
    let name: String
    var isOn: Binding<Bool>?
    @Binding var volume: Float

    var body: some View {
        let sounds = isOn?.wrappedValue ?? true
        HStack(spacing: 14) {
            if let isOn {
                Button { isOn.wrappedValue.toggle() } label: { label(sounds) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(sounds ? "Turn the \(name.lowercased()) off" : "Turn the \(name.lowercased()) on")
            } else {
                label(true)
            }
            Slider(value: Binding { volume } set: { volume = $0; if !sounds { isOn?.wrappedValue = true } })
                .opacity(sounds ? 1 : 0.4)
                .accessibilityLabel("\(name) volume")
        }
    }

    private func label(_ sounds: Bool) -> some View {
        HStack(spacing: 6) {
            Text(name).font(Theme.ui(.body))
            if !sounds { Image(systemName: "speaker.slash.fill").font(.system(size: 12)) }
        }
        .foregroundStyle(sounds ? Theme.ink : Theme.soft)
        .frame(width: 96, height: Theme.touch, alignment: .leading)
        .contentShape(Rectangle())
    }
}
