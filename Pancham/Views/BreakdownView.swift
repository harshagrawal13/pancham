import SwiftUI

/// What a teacher would say after the session: how it went first, then what to work on, then each swar.
struct BreakdownView: View {
    let breakdown: Breakdown
    /// The tempo the next session will open at.
    let tempo: Int
    /// An earlier session has no say in the next one's tempo.
    let isLatest: Bool
    let onBack: () -> Void
    let onTempo: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                VStack(alignment: .leading, spacing: 6) {
                    if !Device.isPhone { WordButton("All sessions", action: onBack) }
                    title
                }
                if let caveat = breakdown.caveat {
                    Text(caveat).font(Theme.ui(.body)).foregroundStyle(Theme.soft)
                }
                if breakdown.score != nil {
                    if isLatest, let faster = breakdown.suggestedBPM { tempoChoice(faster) }
                    aspects
                    Columns(spacing: 36) {
                        points("Work on next", breakdown.next)
                        if !breakdown.good.isEmpty { points("What was good", breakdown.good) }
                    }
                    Columns(spacing: 36) {
                        if !breakdown.weakMoves.isEmpty { moves }
                        if !breakdown.swaras.isEmpty { swaras }
                    }
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(EdgeInsets(top: Device.isPhone ? 8 : 24, leading: Theme.margin, bottom: 48, trailing: Theme.margin))
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            if let score = breakdown.score {
                Text("\(score)")
                    .font(Theme.serif(.score))
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel("\(score) out of 100")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(breakdown.score.map(Breakdown.grade) ?? "Not graded")
                    .font(Theme.serif(.title))
                    .foregroundStyle(Theme.ink)
                Text(breakdown.headline)
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(breakdown.date.formatted(date: .abbreviated, time: .shortened)), \(breakdown.bpm) BPM")
                    .font(Theme.ui(.label))
                    .foregroundStyle(Theme.soft)
            }
        }
    }

    private func tempoChoice(_ faster: Int) -> some View {
        Columns(alignment: .center, spacing: 18, phoneSpacing: 12) {
            Text(tempo == faster ? "Your next session opens at \(faster) BPM." : "You are ready for a little more speed. Try \(faster) BPM next time?")
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.ink)
            if tempo == faster {
                WordButton("Back to \(breakdown.bpm)") { onTempo(breakdown.bpm) }
            } else {
                SolidButton("Use \(faster) BPM") { onTempo(faster) }
            }
        }
    }

    private var aspects: some View {
        Columns(spacing: 28) {
            aspect("Arrivals", breakdown.arrival)
            aspect("Holding", breakdown.hold)
            aspect("Consistency", breakdown.consistency)
        }
    }

    private func aspect(_ title: String, _ aspect: Breakdown.Aspect) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.ui(.body, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer()
                Text(aspect.score.map(String.init) ?? "–").font(Theme.serif(.heading)).foregroundStyle(Theme.ink)
            }
            GeometryReader { geo in
                Capsule().fill(Theme.line)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.accent).frame(width: geo.size.width * Double(aspect.score ?? 0) / 100)
                    }
            }
            .frame(height: 3)
            Text(aspect.remark)
                .font(Theme.ui(.label))
                .foregroundStyle(Theme.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func points(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            heading(title)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var moves: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("Moves to clean up")
            ForEach(breakdown.weakMoves) { move in
                VStack(alignment: .leading, spacing: 1) {
                    Text(move.name.prefix(1).uppercased() + move.name.dropFirst())
                        .font(Theme.ui(.body, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    Text("\(faultText(move.fault)) \(move.faulty) of \(move.count) times")
                        .font(Theme.ui(.label))
                        .foregroundStyle(Theme.soft)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func faultText(_ fault: JudgedNote.Fault?) -> String {
        switch fault {
        case .slide: "Slid into it"
        case .overshoot: "Went past it"
        case .search, nil: "Searched for it"
        }
    }

    private var swaras: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("Each swar")
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                ForEach(breakdown.swaras) { swar in
                    GridRow {
                        Text(SwarName.of(swar.swar).capitalized).font(Theme.ui(.body, weight: .medium)).foregroundStyle(Theme.ink)
                        Text(place(swar)).font(Theme.ui(.body)).foregroundStyle(Theme.ink)
                        Text(steadiness(swar)).font(Theme.ui(.body)).foregroundStyle(Theme.soft)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func place(_ swar: Breakdown.Swar) -> String {
        if abs(swar.off) < 8 { return "In tune" }
        return "\(abs(swar.off) < 20 ? "A little" : "Too") \(swar.off < 0 ? "low" : "high")"
    }

    private func steadiness(_ swar: Breakdown.Swar) -> String {
        switch swar.spread {
        case ..<12: "same place each time"
        case ..<22: "moves a little"
        default: "moves around"
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(Theme.serif(.heading)).foregroundStyle(Theme.ink)
    }
}
