import SwiftUI

/// The middle of the riyaz: the alankar being sung, the tanpura and voice, or how the last session went.
struct RiyazStage: View {
    let session: RiyazSession

    var body: some View {
        Group {
            if session.isGrading {
                Text("Going over what you sang…")
                    .font(Theme.serif(24))
                    .foregroundStyle(Theme.soft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.page == .breakdown, let breakdown = session.breakdown {
                BreakdownView(breakdown: breakdown, tempo: Int(session.playback.effectiveBPM)) { session.playback.tempoOverride = Double($0) }
            } else if session.page == .tanpura {
                TanpuraView(tuner: session.tuner)
            } else {
                AlankarStage(session: session)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: session.playback.tempoOverride) { session.keepTempo() }
    }
}

private struct AlankarStage: View {
    let session: RiyazSession

    var body: some View {
        let pass = AlankarSession.passes[session.pass]
        let beat = session.matra.map { $0 - pass.start }
        let countdown = session.playback.countdown
        let phrase = pass.phrase(at: beat)

        VStack(spacing: 0) {
            parts(pass)
            Group {
                if let countdown {
                    WaitView(count: 3, filled: 3 - countdown, text: "Get ready", next: pass)
                } else if let beat, beat >= pass.sung {
                    WaitView(count: pass.rests, filled: beat - pass.sung, text: rest(after: pass), next: next(after: pass))
                } else if let phrase, let beat {
                    PhraseView(pass: pass, phrase: phrase.index, note: beat - phrase.start)
                } else {
                    opening(pass)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PhraseMap(pass: pass, current: phrase?.index, isDone: beat.map { $0 >= pass.sung } ?? false) { session.go(to: pass.start + $0) }
        }
        .padding(EdgeInsets(top: 28, leading: 48, bottom: 20, trailing: 48))
    }

    private func parts(_ pass: AlankarPass) -> some View {
        HStack(spacing: 44) {
            ForEach(AlankarPass.Voice.allCases, id: \.self) { voice in
                HStack(spacing: 18) {
                    Text(voice.rawValue.capitalized)
                        .font(Theme.serif(20))
                        .foregroundStyle(pass.voice == voice ? Theme.ink : Theme.soft)
                    ForEach(AlankarPass.Direction.allCases, id: \.self) { direction in
                        WordButton(direction.rawValue.capitalized, isOn: pass.voice == voice && pass.direction == direction, onColor: Theme.accent) {
                            session.go(to: AlankarSession.passes[AlankarSession.firstPass(of: pass.alankar, voice, direction)].start)
                        }
                        .accessibilityLabel("\(voice.rawValue.capitalized), \(direction.rawValue)")
                    }
                }
            }
        }
    }

    private func opening(_ pass: AlankarPass) -> some View {
        let last = AlankarSession.passes.last.map { $0.start + $0.beats } ?? 0
        let bpm = session.playback.effectiveBPM
        return VStack(spacing: 24) {
            Text(Alankar.all[pass.alankar].name)
                .font(Theme.serif(42))
                .foregroundStyle(Theme.ink)
            Text(pass.alankar == 0
                 ? "Press play once and sing along: twelve alankars, each in swar and then aakar. About \(Int((Double(last) / bpm).rounded())) minutes at \(Int(bpm))."
                 : "Press play to carry on from alankar \(pass.alankar + 1).")
                .font(Theme.ui(15))
                .foregroundStyle(Theme.soft)
                .frame(maxWidth: 440)
        }
        .multilineTextAlignment(.center)
    }

    /// Nil after the last alankar, where the session ends.
    private func next(after pass: AlankarPass) -> AlankarPass? {
        AlankarSession.passes.first { $0.start > pass.start }
    }

    private func rest(after pass: AlankarPass) -> String {
        guard let next = next(after: pass) else { return "That was the last one" }
        if next.alankar != pass.alankar { return "Then alankar \(next.alankar + 1)" }
        if next.voice != pass.voice { return "Then the same in aakar" }
        if next.direction != pass.direction { return "Then the avroh" }
        return "Then"
    }
}

private extension AlankarPass {
    /// The phrase that a beat of this pass falls in, and the beat it starts on.
    func phrase(at beat: Int?) -> (index: Int, start: Int)? {
        guard let beat, beat < sung else { return nil }
        var start = 0
        for (index, phrase) in phrases.enumerated() {
            if beat < start + phrase.count { return (index, start) }
            start += phrase.count
        }
        return nil
    }
}

/// How high a note stands on the stage: steps above Sa. Nil holds the note before it.
private func height(of note: String) -> Int? {
    [".N", "S", "R", "G", "M", "P", "D", "N", "^S", "^R"].firstIndex(of: note).map { $0 - 1 }
}

private func heights(of phrase: [String]) -> [Int] {
    var last = 0
    return phrase.map { note in
        last = height(of: note) ?? last
        return last
    }
}

/// The phrase as it rises and falls: each swara stands as high as it sounds, and a disc moves to the one to sing.
/// In aakar there are no names to read, only the line to follow.
private struct PhraseView: View {
    let pass: AlankarPass
    let phrase: Int
    let note: Int

    /// Beyond this the notes get too small to read from a harmonium's distance.
    private static let widest = 13

    var body: some View {
        GeometryReader { geo in
            let notes = pass.phrases[phrase]
            let isAakar = pass.voice == .aakar
            let coming = pass.phrases.indices.contains(phrase + 1) && notes.count + pass.phrases[phrase + 1].count <= Self.widest
                ? pass.phrases[phrase + 1] : []
            // Short phrases keep room for the next one even when there is none, so that the notes stay one size.
            let room = coming.isEmpty ? (notes.count <= 6 ? CGFloat(notes.count) + 1 : 0.4) : CGFloat(coming.count) + 1
            let slots = CGFloat(notes.count) + room + (isAakar ? 1.2 : 0)
            let step = min(geo.size.width / slots, 150)
            let size = min(step * 0.7, 104, geo.size.height / 4.6)
            let left = (geo.size.width - step * slots) / 2 + step * (isAakar ? 1.7 : 0.5)
            let rise = min(36, (geo.size.height - size * 1.7) / 9)
            let place = { (slot: Int, height: Int) in
                CGPoint(x: left + CGFloat(slot) * step, y: geo.size.height / 2 - (CGFloat(height) - 3.5) * rise)
            }
            let points = heights(of: notes).enumerated().map { place($0.offset, $0.element) }
            let ahead = heights(of: coming).enumerated().map { place(notes.count + 1 + $0.offset, $0.element) }

            ZStack {
                if points.indices.contains(note) {
                    Circle()
                        .fill(Theme.disc)
                        .frame(width: isAakar ? 26 : size * 1.55, height: isAakar ? 26 : size * 1.55)
                        .position(points[note])
                        .animation(.easeOut(duration: 0.07), value: points[note])
                }
                if isAakar {
                    Glide(points: points).stroke(Theme.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    Glide(points: ahead).stroke(Theme.ink.opacity(0.18), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    ForEach(points.indices, id: \.self) { Circle().fill(Theme.soft).frame(width: 7, height: 7).position(points[$0]) }
                    Text("आ")
                        .font(Theme.devanagari(min(64, step * 0.8)))
                        .foregroundStyle(Theme.ink)
                        .position(x: left - step, y: points.first?.y ?? 0)
                } else {
                    ForEach(notes.indices, id: \.self) { swara(notes[$0], size, Theme.ink).position(points[$0]) }
                    ForEach(coming.indices, id: \.self) { swara(coming[$0], size * 0.8, Theme.soft.opacity(0.35)).position(ahead[$0]) }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(pass.phrases[phrase].joined(separator: " "))
    }

    @ViewBuilder
    private func swara(_ note: String, _ size: CGFloat, _ color: Color) -> some View {
        if let token = SwaraParser.parseToken(Substring(note)) {
            SwaraView(token: token, fontSize: size, color: color)
        }
    }
}

/// A smooth line through the notes, level as it leaves one and as it reaches the next.
private struct Glide: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for (from, to) in zip(points, points.dropFirst()) {
            let middle = (from.x + to.x) / 2
            path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
        }
        return path
    }
}

/// The beats before the next thing to sing, and how that begins.
private struct WaitView: View {
    let count: Int
    /// The beats gone by before this one.
    let filled: Int
    let text: String
    let next: AlankarPass?

    var body: some View {
        VStack(spacing: 32) {
            HStack(spacing: 26) {
                ForEach(0..<count, id: \.self) { beat in
                    Circle()
                        .fill(beat <= filled ? Theme.accent : .clear)
                        .strokeBorder(beat <= filled ? Theme.accent : Theme.soft, lineWidth: 1.5)
                        .frame(width: 18, height: 18)
                }
            }
            HStack(spacing: 18) {
                Text(text).font(Theme.serif(20)).foregroundStyle(Theme.soft)
                if let notes = next?.phrases.first?.prefix(8) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        if note != "-", let token = SwaraParser.parseToken(Substring(note)) { SwaraView(token: token, fontSize: 30) }
                    }
                }
            }
        }
    }
}

/// The whole pass in small, phrase by phrase. Clicking one goes there.
private struct PhraseMap: View {
    let pass: AlankarPass
    let current: Int?
    let isDone: Bool
    /// Given the beat that the phrase starts on.
    let onSelect: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 10
            let unit = (geo.size.width - gap * CGFloat(pass.phrases.count - 1)) / CGFloat(pass.sung)
            HStack(spacing: gap) {
                ForEach(pass.phrases.indices, id: \.self) { p in
                    let notes = pass.phrases[p]
                    Button { onSelect(pass.phrases[..<p].reduce(0) { $0 + $1.count }) } label: {
                        Canvas { context, size in
                            for (n, note) in notes.enumerated() {
                                guard let height = height(of: note) else { continue }
                                let center = CGPoint(x: (CGFloat(n) + 0.5) / CGFloat(notes.count) * size.width,
                                                     y: size.height * (0.84 - CGFloat(height + 1) * 0.076))
                                context.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)), with: .color(color(of: p)))
                            }
                        }
                        .frame(width: max(1, unit * CGFloat(notes.count)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Phrase \(p + 1)")
                }
            }
        }
        .frame(height: 58)
    }

    private func color(of phrase: Int) -> Color {
        if phrase == current { return Theme.accent }
        return isDone || phrase < current ?? 0 ? Theme.soft : Theme.faded.opacity(0.5)
    }
}
