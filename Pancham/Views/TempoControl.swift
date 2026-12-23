import SwiftUI

/// − and + move the tempo by 5; the number goes back to the notation's own tempo.
struct TempoControl: View {
    let playback: PlaybackEngine

    var body: some View {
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
}
