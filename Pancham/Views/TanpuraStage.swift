import SwiftUI

/// The Tanpura mode: the tanpura alone, with the theka, or with a voice held against it.
struct TanpuraStage: View {
    let session: RiyazSession

    var body: some View {
        VStack(spacing: 0) {
            Choices(options: [.tanpura, .theka, .voice], chosen: session.page, width: Device.isPhone ? 113 : 150, name: name) { session.openTanpura($0) }
                .padding(.top, Device.isPhone ? 12 : 28)
            Group {
                switch session.page {
                case .theka: ThekaView(taal: RiyazSession.taal, matra: session.playback.current?.cell)
                case .voice: VoiceView(tuner: session.tuner)
                default: StringsView(tuner: session.tuner)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func name(_ page: RiyazSession.Page) -> String {
        switch page {
        case .theka: "With \(RiyazSession.taal.name.lowercased())"
        case .voice: "With my voice"
        default: "Alone"
        }
    }
}

/// The four strings, which tremble while the tanpura sounds.
private struct StringsView: View {
    let tuner: TunerEngine

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let spacing: CGFloat = Device.isPhone ? 80 : 110

    var body: some View {
        let isOn = tuner.droneOn
        VStack(spacing: 30) {
            TimelineView(.animation(paused: !isOn || reduceMotion)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    for string in 0..<4 {
                        let x = size.width / 2 + (CGFloat(string) - 1.5) * Self.spacing
                        // Each is plucked in its turn and dies away.
                        let since = (time - Double(string)).truncatingRemainder(dividingBy: 4)
                        let swing = isOn && !reduceMotion ? 7 * exp(-since * 0.9) * sin(time * 38) : 0
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addQuadCurve(to: CGPoint(x: x, y: size.height), control: CGPoint(x: x + 2 * swing, y: size.height / 2))
                        context.stroke(path, with: .color(isOn ? Theme.accent : Theme.faded), lineWidth: string == 3 ? 2.6 : 1.6)
                    }
                }
            }
            .frame(maxHeight: 380)
            HStack(spacing: 0) {
                ForEach(Array([tuner.topString.written, "S", "S", ".S"].enumerated()), id: \.offset) { _, note in
                    if let token = SwaraParser.parseToken(Substring(note)) {
                        SwaraView(token: token, fontSize: 32, color: isOn ? Theme.ink : Theme.soft).frame(width: Self.spacing, height: 54)
                    }
                }
            }
            .accessibilityHidden(true)
            FirstStringChoice(tuner: tuner)
            if let error = tuner.audioError {
                Text(error).font(Theme.ui(.body)).foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 28)
    }
}

struct FirstStringChoice: View {
    let tuner: TunerEngine

    var body: some View {
        HStack(spacing: 16) {
            Text("First string").font(Theme.ui(.body)).foregroundStyle(Theme.soft)
            ForEach(TanpuraTuning.FirstString.allCases) { string in
                WordButton(string.rawValue, isOn: tuner.topString == string) { tuner.topString = string }
            }
        }
    }
}

private extension TanpuraTuning.FirstString {
    /// As the songs write it, below the middle Sa.
    var written: String {
        switch self {
        case .pa: ".P"
        case .ma: ".M"
        case .ni: ".N"
        }
    }
}
