import SwiftUI

// What the riyaz draws the same way on the Mac and on the phone.

/// How high a note stands on the stage: steps above Sa. Nil holds the note before it.
func height(of note: String) -> Int? {
    [".N", "S", "R", "G", "M", "P", "D", "N", "^S", "^R"].firstIndex(of: note).map { $0 - 1 }
}

func heights(of phrase: [String]) -> [Int] {
    var last = 0
    return phrase.map { note in
        last = height(of: note) ?? last
        return last
    }
}

extension LiveMark {
    var color: Color { self == .inTune ? Theme.good : Theme.bad }
}

/// Which way to go for a note that was off.
struct MarkArrow: View {
    let mark: LiveMark?
    let size: CGFloat

    var body: some View {
        switch mark {
        case .low: symbol("arrow.up")
        case .high: symbol("arrow.down")
        case .missed: symbol("xmark")
        case .inTune, nil: EmptyView()
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .semibold)).foregroundStyle(Theme.bad)
    }
}

extension AlankarPass {
    /// Nil after the last alankar, where the session ends.
    var next: AlankarPass? { AlankarSession.passes.first { $0.start > start } }

    /// What is said in the rest after it.
    var restText: String {
        guard let next else { return "That was the last one" }
        if next.alankar != alankar { return "Then alankar \(next.alankar + 1)" }
        if next.voice != voice { return "Then the same in aakar" }
        if next.direction != direction { return "Then the avroh" }
        return "Then"
    }
}

/// A smooth line through the notes, level as it leaves one and as it reaches the next.
struct Glide: Shape {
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
struct WaitView: View {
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
            Columns(alignment: .center, spacing: 18, phoneAlignment: .center, phoneSpacing: 18) {
                Text(text).font(Theme.serif(.heading)).foregroundStyle(Theme.soft)
                if let notes = next?.phrases.first?.prefix(Device.isPhone ? 6 : 8) {
                    HStack(spacing: 18) {
                        ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                            if note != "-", let token = SwaraParser.parseToken(Substring(note)) { SwaraView(token: token, fontSize: 30) }
                        }
                    }
                }
            }
        }
    }
}

/// Whether the singer is being heard at all, so that a note without a colour isn't taken for a verdict.
struct HearingLine: View {
    let marks: LiveMarks

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(marks.isHearing ? Theme.good : .clear)
                .strokeBorder(marks.isHearing ? Theme.good : Theme.soft, lineWidth: 1.5)
                .frame(width: 9, height: 9)
            Text(marks.isDeaf ? "I can't hear you clearly. Come closer to the \(Device.name), or turn the sitar down."
                 : marks.isHearing ? "Hearing you. \(Device.isPhone ? "An" : "Green is in tune, an") arrow shows which way to go."
                 : "Listening. The colours start after a few seconds.")
                .font(Theme.ui(.label))
                .foregroundStyle(Theme.soft)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
    }
}
