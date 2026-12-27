import SwiftUI

/// Everything that sounds, within reach of a thumb: play in the middle, Sa and the tempo beside it. Either of those
/// opens the rest.
struct Dock: View {
    let source: SoundSource
    @Bindable var playback: PlaybackEngine
    let onPlay: () -> Void

    @State private var isSoundOpen = false

    var body: some View {
        VStack(spacing: 0) {
            if let news {
                Text(news)
                    .font(Theme.ui(.label))
                    .foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 10)
            }
            HStack(spacing: 8) {
                leading.frame(maxWidth: .infinity)
                PlayRing(source: source, playback: playback, action: onPlay)
                trailing.frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.bg)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .sheet(isPresented: $isSoundOpen) { SoundSheet(source: source, playback: playback) }
    }

    private var session: RiyazSession? {
        if case .riyaz(let session) = source { session } else { nil }
    }

    private var news: String? { playback.audioError ?? session?.trouble }

    @ViewBuilder
    private var leading: some View {
        if let session, session.isListening {
            Button { session.leaveSession() } label: {
                Text("Finish")
                    .font(Theme.ui(.body, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            let sa = session?.sa ?? playback.tonicMidi
            value("Sa", "\(TunerEngine.noteName(sa)), \(TunerEngine.harmoniumKey(sa))")
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if source.isTanpura, let session {
            value("Volume", "\(Int((session.tuner.droneVolume * 100).rounded()))%")
        } else {
            value("Tempo", "\(Int(playback.effectiveBPM)) BPM")
        }
    }

    private func value(_ title: String, _ value: String) -> some View {
        Button { isSoundOpen = true } label: {
            VStack(spacing: 2) {
                Text(title).font(Theme.ui(.label)).foregroundStyle(Theme.soft)
                Text(value).font(Theme.ui(.body, weight: .medium)).monospacedDigit().foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
        .accessibilityHint("Opens the sound settings")
    }
}
