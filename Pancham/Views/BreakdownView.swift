import SwiftUI

/// What a teacher would say after the session: how it went first, then what to work on, then each swar.
struct BreakdownView: View {
    let breakdown: Breakdown
    /// The tempo the next session will open at.
    let tempo: Int
    let onTempo: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                title
                if let caveat = breakdown.caveat {
                    Text(caveat).font(Theme.ui(13)).foregroundStyle(Theme.muted)
                }
                if breakdown.score != nil {
                    if let faster = breakdown.suggestedBPM { tempoChoice(faster) }
                    aspects
                    HStack(alignment: .top, spacing: 36) {
                        points("Work on next", breakdown.next)
                        if !breakdown.good.isEmpty { points("What was good", breakdown.good) }
                    }
                    HStack(alignment: .top, spacing: 36) {
                        if !breakdown.weakMoves.isEmpty { moves }
                        if !breakdown.swaras.isEmpty { swaras }
                    }
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            if let score = breakdown.score {
                Text("\(score)")
                    .font(Theme.display(64, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel("\(score) out of 100")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(breakdown.score.map(Breakdown.grade) ?? "Not graded")
                    .font(Theme.display(30, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text(breakdown.headline)
                    .font(Theme.ui(14))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(breakdown.date.formatted(date: .abbreviated, time: .shortened)), \(breakdown.bpm) BPM")
                    .font(Theme.ui(12.5))
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.trailing, 40)
    }

    private func tempoChoice(_ faster: Int) -> some View {
        HStack(spacing: 14) {
            Text(tempo == faster ? "Your next session opens at \(faster) BPM." : "You are ready for a little more speed. Try \(faster) BPM next time?")
                .font(Theme.ui(13.5, weight: .medium))
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
            if tempo == faster {
                choice("Back to \(breakdown.bpm)", isMain: false) { onTempo(breakdown.bpm) }
            } else {
                choice("Use \(faster) BPM", isMain: true) { onTempo(faster) }
            }
        }
        .padding(14)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 6))
    }

    private func choice(_ title: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.ui(13, weight: .medium))
                .foregroundStyle(isMain ? Theme.paper : Theme.ink)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(isMain ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isMain ? Theme.accent : Theme.ruleFaint, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var aspects: some View {
        HStack(alignment: .top, spacing: 28) {
            aspect("Arrivals", breakdown.arrival)
            aspect("Holding", breakdown.hold)
            aspect("Consistency", breakdown.consistency)
        }
    }

    private func aspect(_ title: String, _ aspect: Breakdown.Aspect) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.ui(13, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer()
                Text(aspect.score.map(String.init) ?? "–").font(Theme.display(22, weight: .medium)).foregroundStyle(Theme.ink)
            }
            GeometryReader { geo in
                Capsule().fill(Theme.ruleFaint.opacity(0.7))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.accent).frame(width: geo.size.width * Double(aspect.score ?? 0) / 100)
                    }
            }
            .frame(height: 4)
            Text(aspect.remark)
                .font(Theme.ui(12.5))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func points(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            heading(title)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(Theme.ui(13.5))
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
                        .font(Theme.ui(13.5, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    Text("\(faultText(move.fault)) \(move.faulty) of \(move.count) times")
                        .font(Theme.ui(12.5))
                        .foregroundStyle(Theme.muted)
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
                        Text(SwarName.of(swar.swar).capitalized).font(Theme.ui(13, weight: .medium)).foregroundStyle(Theme.ink)
                        Text(place(swar)).font(Theme.ui(12.5)).foregroundStyle(Theme.ink)
                        Text(steadiness(swar)).font(Theme.ui(12.5)).foregroundStyle(Theme.muted)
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
        Text(text).font(Theme.display(19, weight: .medium)).foregroundStyle(Theme.ink)
    }
}
