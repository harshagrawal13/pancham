import SwiftUI

/// What the bar along the bottom plays: the open song, or the tanpura or riyaz.
enum SoundSource {
    case song(Composition)
    case riyaz(RiyazSession)
    case nothing

    /// The tanpura with no beat under it.
    @MainActor var isTanpura: Bool {
        if case .riyaz(let session) = self { return session.page.usesTuner }
        return false
    }

    @MainActor var isTheka: Bool {
        if case .riyaz(let session) = self { return session.page == .theka }
        return false
    }
}

/// The taal as a ring of dots, one for each matra, around the play button.
struct PlayRing: View {
    let source: SoundSource
    let playback: PlaybackEngine
    let action: () -> Void

    private static let size: CGFloat = 78

    var body: some View {
        let isTanpura = source.isTanpura
        let isOn = isTanpura ? tanpuraIsOn : playback.isPlaying || playback.countdown != nil
        Button(action: action) {
            ZStack {
                ring(taal: taal, at: isTanpura ? nil : playback.current?.cell)
                Image(systemName: isOn ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.ink)
                    .offset(x: isOn ? 0 : 2)
            }
            .frame(width: Self.size, height: Self.size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isOn ? "Pause (Space)" : "Play (Space)")
        .accessibilityLabel(isOn ? "Pause" : "Play")
    }

    private var tanpuraIsOn: Bool {
        if case .riyaz(let session) = source { return session.tuner.droneOn }
        return false
    }

    private var taal: TaalID? {
        switch source {
        case .song(let composition): composition.taal
        case .riyaz(let session): session.page.usesTuner ? nil : RiyazSession.taal
        case .nothing: nil
        }
    }

    /// The groups stand a little apart. Sam is filled in the accent, and a khali is hollow.
    private func ring(taal: TaalID?, at now: Int?) -> some View {
        Canvas { context, size in
            guard let taal else {       // no beat to count
                context.stroke(Path(ellipseIn: CGRect(x: size.width / 2 - 28, y: size.height / 2 - 28, width: 56, height: 56)),
                               with: .color(Theme.line), lineWidth: 1.5)
                return
            }
            let groups = taal.vibhags
            let gap = 0.55
            let unit = 2 * Double.pi / (Double(groups.reduce(0, +)) + gap * Double(groups.count))
            var angle = -Double.pi / 2, matra = 0
            for group in groups {
                for _ in 0..<group {
                    let marker = taal.markers[matra]
                    let radius = marker == "X" ? 3.2 : marker == "0" ? 2.4 : 2
                    let center = CGPoint(x: size.width / 2 + 34 * cos(angle), y: size.height / 2 + 34 * sin(angle))
                    let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
                    if marker == "X" {
                        context.fill(dot, with: .color(Theme.accent))
                    } else if matra == now {
                        context.fill(dot, with: .color(Theme.ink))
                    } else if marker == "0" {
                        context.stroke(dot, with: .color(Theme.soft), lineWidth: 1.1)
                    } else {
                        context.fill(dot, with: .color(Theme.soft.opacity(0.55)))
                    }
                    if marker == "X", matra == now {
                        context.stroke(Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)),
                                       with: .color(Theme.accent), lineWidth: 1.2)
                    }
                    angle += unit
                    matra += 1
                }
                angle += gap * unit
            }
        }
    }
}
