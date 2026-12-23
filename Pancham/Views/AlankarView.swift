import SwiftUI

/// The pass being sung: which alankar and which of its four parts, the notes, and the beat under them.
struct AlankarView: View {
    /// Its place in `AlankarSession.passes`.
    let index: Int
    /// The matra being played, counted from the start of the session. Nil before anything is.
    let matra: Int?
    let countdown: Int?
    let error: String?
    /// Whether the session is being heard. Nil before one begins.
    let listening: String?
    let onPass: (Int) -> Void
    let onMatra: (Int) -> Void

    var body: some View {
        let pass = AlankarSession.passes[index]
        let beat = matra.map { $0 - pass.start }

        VStack(alignment: .leading, spacing: 16) {
            StageTitle(title: "Alankar \(pass.alankar + 1)", detail: Alankar.all[pass.alankar].name)
            HStack(spacing: 24) {
                PartPicker(pass: pass, onSelect: onPass)
                Spacer(minLength: 0)
                if let listening {
                    Text(listening)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.muted)
                }
            }

            if let error {
                AudioErrorBanner(message: error)
            }

            VStack(spacing: 14) {
                PhraseGrid(phrases: pass.phrases, beat: beat) { onMatra(pass.start + $0) }
                if pass.rests > 0 {
                    RestRow(text: restText, rests: pass.rests, beat: beat.map { $0 - pass.sung })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(countdown == nil ? 1 : 0.35)
            .overlay {
                if let countdown {
                    Text("\(countdown)")
                        .font(Theme.display(120, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
            }

            TeentaalStrip(matra: matra.map { $0 % TaalID.teentaal.matras })
        }
    }

    /// What the rest at the end of this pass leads to.
    private var restText: String {
        let passes = AlankarSession.passes
        let pass = passes[index], next = passes[(index + 1) % passes.count]
        if next.alankar != pass.alankar { return "Rest, then alankar \(next.alankar + 1)" }
        if next.voice != pass.voice { return "Rest, then again in aakar" }
        if next.direction != pass.direction { return "Rest, then the avroh" }
        return "Rest, then \(next.phrases[0].count) notes at a time"
    }
}

/// The four parts of an alankar, in the order they are sung.
private struct PartPicker: View {
    let pass: AlankarPass
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 24) {
            ForEach(AlankarPass.Voice.allCases, id: \.self) { voice in
                HStack(spacing: 6) {
                    Text(voice == .swar ? "Swar" : "Aakar (aa)")
                        .font(Theme.ui(13, weight: .medium))
                        .foregroundStyle(pass.voice == voice ? Theme.ink : Theme.muted)
                        .padding(.trailing, 4)
                    ForEach(AlankarPass.Direction.allCases, id: \.self) { direction in
                        part(voice, direction)
                    }
                }
            }
        }
    }

    private func part(_ voice: AlankarPass.Voice, _ direction: AlankarPass.Direction) -> some View {
        let isCurrent = pass.voice == voice && pass.direction == direction
        return Button {
            onSelect(AlankarSession.firstPass(of: pass.alankar, voice, direction))
        } label: {
            Text(direction.rawValue.capitalized)
                .font(Theme.ui(13, weight: isCurrent ? .medium : .regular))
                .foregroundStyle(isCurrent ? Theme.paper : Theme.ink)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(isCurrent ? Theme.accent : Theme.paper, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isCurrent ? Theme.accent : Theme.ruleFaint, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(voice.rawValue.capitalized), \(direction.rawValue)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// One phrase per row, and the row being sung stands out. Phrases that climb a step at a time are set as a
/// staircase, so that each note keeps its column.
private struct PhraseGrid: View {
    let phrases: [[String]]
    /// The beat being played, counted from the first note. Past the last one, the rest is on.
    let beat: Int?
    let onSelect: (Int) -> Void

    private static let widest = 12

    var body: some View {
        let longest = phrases.map(\.count).max() ?? 0
        let isStaircase = isClimb && longest + phrases.count - 1 <= Self.widest
        let columns = isStaircase ? longest + phrases.count - 1 : longest
        let starts = phrases.indices.map { p in phrases[..<p].reduce(0) { $0 + $1.count } }
        let row = beat.flatMap { beat in starts.lastIndex { $0 <= beat } }

        Grid(horizontalSpacing: columns > Self.widest ? 4 : 6, verticalSpacing: 8) {
            ForEach(phrases.indices, id: \.self) { p in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        let place = column - (isStaircase ? p : 0)
                        if phrases[p].indices.contains(place) {
                            note(phrases[p][place], isNow: beat == starts[p] + place, inRow: row == p)
                                .onTapGesture { onSelect(starts[p] + place) }
                        } else {
                            Color.clear.frame(maxWidth: 88, maxHeight: 60)
                        }
                    }
                }
                .opacity(row == nil || row == p ? 1 : 0.55)
            }
        }
    }

    /// Whether every phrase opens on the note its predecessor sang second.
    private var isClimb: Bool {
        zip(phrases, phrases.dropFirst()).allSatisfy { $0.count == $1.count && $0.count > 1 && $0.dropFirst().elementsEqual($1.dropLast()) }
    }

    private func note(_ text: String, isNow: Bool, inRow: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(isNow ? Theme.accent : Theme.gridBg)
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isNow ? Theme.accent : (inRow ? Theme.ink : Theme.ruleFaint), lineWidth: inRow ? 1.25 : 1)
            RenderedCell(text: text, baseSize: phrases.count > 7 ? 21 : 25, color: isNow ? Theme.paper : Theme.ink)
                .offset(y: 4)       // the font leaves more room below the letters than above
        }
        .frame(maxWidth: 88, maxHeight: 60)
        .contentShape(Rectangle())
    }
}

/// The beats of rest that end a pass, and what comes after them.
private struct RestRow: View {
    let text: String
    let rests: Int
    /// Negative while the notes are still being sung.
    let beat: Int?

    var body: some View {
        let isOn = (beat ?? -1) >= 0
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<rests, id: \.self) { rest in
                    Circle()
                        .fill(isOn && rest <= beat ?? -1 ? Theme.accent : .clear)
                        .strokeBorder(isOn ? Theme.accent : Theme.muted.opacity(0.6), lineWidth: 1)
                        .frame(width: 11, height: 11)
                }
            }
            Text(text)
                .font(Theme.ui(13, weight: isOn ? .medium : .regular))
                .foregroundStyle(isOn ? Theme.accent : Theme.muted)
        }
        .frame(height: 20)
    }
}

/// The cycle's sixteen beats in their four groups, with the one being played filled in.
private struct TeentaalStrip: View {
    let matra: Int?

    var body: some View {
        let taal = TaalID.teentaal
        HStack(spacing: 18) {
            ForEach(0..<4, id: \.self) { group in
                VStack(alignment: .leading, spacing: 5) {
                    Text(["Sam", "2", "Khali", "3"][group])
                        .font(Theme.ui(10.5, weight: .medium))
                        .foregroundStyle(group == 0 ? Theme.accent : Theme.muted)
                    HStack(spacing: 4) {
                        ForEach(0..<(taal.matras / 4), id: \.self) { beat in
                            let isNow = matra == group * 4 + beat
                            Capsule()
                                .fill(isNow ? (group == 0 && beat == 0 ? Theme.accent : Theme.ink) : Theme.ruleFaint.opacity(0.7))
                                .frame(height: 6)
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
