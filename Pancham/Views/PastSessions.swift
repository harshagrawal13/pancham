import SwiftUI

/// How the last few sessions went, over the alankars. Each opens as its breakdown.
struct PastSessions: View {
    let log: PracticeLog
    let onOpen: (Breakdown) -> Void
    let onAll: () -> Void

    var body: some View {
        let graded = log.sessions.filter { $0.score != nil }.suffix(5).reversed()
        VStack(spacing: 6) {
            HStack(spacing: 20) {
                Text("Past sessions").font(Theme.ui(.body, weight: .medium)).foregroundStyle(Theme.ink)
                if !log.sessions.isEmpty { WordButton("See all", action: onAll) }
            }
            if graded.isEmpty {
                Text("Finish a session and its score stands here.").font(Theme.ui(.body)).foregroundStyle(Theme.soft)
            } else {
                HStack(spacing: 6) {
                    ForEach(Array(graded)) { PastSession(session: $0, onOpen: onOpen) }
                }
            }
        }
    }
}

private struct PastSession: View {
    let session: PracticeSession
    let onOpen: (Breakdown) -> Void

    @State private var hovering = false

    var body: some View {
        if let breakdown = session.breakdown, let score = breakdown.score {
            Button { onOpen(breakdown) } label: {
                HStack(alignment: .center, spacing: 10) {
                    Text("\(score)").font(Theme.serif(.title)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(day).foregroundStyle(Theme.ink)
                        Text("\(session.bpm) BPM").foregroundStyle(Theme.soft)
                    }
                    .font(Theme.ui(.label))
                    .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(hovering ? Theme.selected.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(breakdown.headline)
            .accessibilityLabel("\(score) out of 100, \(day)")
        }
    }

    private var day: String {
        let time = session.start.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(session.start) { return "Today, \(time)" }
        if Calendar.current.isDateInYesterday(session.start) { return "Yesterday" }
        return session.start.formatted(.dateTime.day().month(.abbreviated))
    }
}
