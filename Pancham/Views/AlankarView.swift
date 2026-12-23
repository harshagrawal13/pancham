import SwiftUI

/// The alankar being sung, the beat under it, and the one that follows.
struct AlankarView: View {
    let index: Int
    /// The matra being played, counted from the start of the practice. Nil before anything is.
    let matra: Int?
    let countdown: Int?
    let error: String?
    let onSelect: (Int) -> Void

    var body: some View {
        let alankar = Alankar.all[index]
        let next = Alankar.all[(index + 1) % Alankar.all.count]
        let start = Alankar.starts[index]

        VStack(alignment: .leading, spacing: 18) {
            StageTitle(title: "\(alankar.direction.rawValue.capitalized): \(alankar.opening)",
                       detail: "Next: \(next.direction == alankar.direction ? "" : "\(next.direction.rawValue), ")\(next.opening)")

            if let error {
                AudioErrorBanner(message: error)
            }

            PhraseStaircase(alankar: alankar, beat: matra.map { $0 - start }) { onSelect(start + $0) }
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
}

/// One phrase per row, each a note further along the saptak than the one above. The row being sung stands out.
private struct PhraseStaircase: View {
    let alankar: Alankar
    /// The beat being played, counted from the alankar's first note.
    let beat: Int?
    let onSelect: (Int) -> Void

    private static let saptak = 8

    var body: some View {
        let phrases = alankar.phrases
        let sung = phrases.count * alankar.length
        let rests = alankar.beats.count - sung
        let row = beat.map { min($0 / alankar.length, phrases.count - 1) }

        Grid(horizontalSpacing: 6, verticalSpacing: 8) {
            ForEach(phrases.indices, id: \.self) { p in
                GridRow {
                    ForEach(0..<(Self.saptak + rests), id: \.self) { column in
                        if phrases[p].indices.contains(column - p) {
                            let position = p * alankar.length + column - p
                            note(phrases[p][column - p], isNow: beat == position, inRow: row == p)
                                .onTapGesture { onSelect(position) }
                        } else if p == phrases.count - 1, column >= Self.saptak {
                            rest(isNow: beat == sung + column - Self.saptak)
                        } else {
                            Color.clear.frame(maxWidth: 88, maxHeight: 60)
                        }
                    }
                }
                .opacity(row == nil || row == p ? 1 : 0.55)
            }
        }
    }

    private func note(_ text: String, isNow: Bool, inRow: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(isNow ? Theme.accent : Theme.gridBg)
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isNow ? Theme.accent : (inRow ? Theme.ink : Theme.ruleFaint), lineWidth: inRow ? 1.25 : 1)
            RenderedCell(text: text, baseSize: 25, color: isNow ? Theme.paper : Theme.ink)
                .offset(y: 4)       // the font leaves more room below the letters than above
        }
        .frame(maxWidth: 88, maxHeight: 60)
        .contentShape(Rectangle())
    }

    private func rest(isNow: Bool) -> some View {
        Text("rest")
            .font(Theme.display(15, italic: true))
            .foregroundStyle(isNow ? Theme.accent : Theme.muted)
            .frame(maxWidth: 88, maxHeight: 60)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isNow ? Theme.accent : Theme.ruleFaint, style: StrokeStyle(lineWidth: isNow ? 1.5 : 1, dash: [4, 3]))
            )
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
