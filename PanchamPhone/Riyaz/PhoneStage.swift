import SwiftUI

/// The alankar being sung, a row at a time: the one to sing now is large, the one just sung keeps its colours over it,
/// and the next one waits below.
struct PhoneStage: View {
    let session: RiyazSession

    var body: some View {
        if session.isGrading {
            Text("Going over what you sang…").font(Theme.serif(.heading)).foregroundStyle(Theme.soft)
        } else {
            let pass = AlankarSession.passes[session.pass]
            let beat = session.matra.map { $0 - pass.start }
            let countdown = session.playback.countdown
            let marks = session.listener.marks

            VStack(spacing: 0) {
                heading(pass)
                Group {
                    if let beat, countdown == nil, beat < pass.sung {
                        Rows(pass: pass, beat: beat, marks: marks)
                    } else if let beat, countdown == nil {
                        WaitView(count: pass.rests, filled: beat - pass.sung, text: pass.restText, next: pass.next)
                    } else {
                        WaitView(count: 3, filled: 3 - (countdown ?? 4), text: "Get ready", next: pass)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HearingLine(marks: marks)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 12)
                    .opacity(session.isListening && session.trouble == nil && beat != nil && countdown == nil ? 1 : 0)
            }
            .padding(.horizontal, Theme.margin)
        }
    }

    private func heading(_ pass: AlankarPass) -> some View {
        VStack(spacing: 4) {
            Text("Alankar \(pass.alankar + 1) of \(Alankar.all.count)").font(Theme.serif(.heading)).foregroundStyle(Theme.ink)
            Text((pass.voice == .swar ? "Swar" : "Aakar, sing aa") + ", " + pass.direction.rawValue)
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.soft)
        }
        .padding(.top, 16)
    }
}

private struct Rows: View {
    let pass: AlankarPass
    let beat: Int
    let marks: LiveMarks

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How large the rows before and after the current one are.
    private static let small = 0.52

    var body: some View {
        let rows = StageRow.rows(of: pass.phrases)
        let current = rows.lastIndex { $0.start <= beat } ?? 0
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width, height: min(geo.size.height * 0.5, 280))
            ZStack {
                ForEach(rows.indices.filter { abs($0 - current) <= 1 }, id: \.self) { index in
                    let place = index - current
                    RowView(row: rows[index], isAakar: pass.voice == .aakar, now: place == 0 ? beat : nil, start: pass.start, marks: marks, size: size)
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(place == 0 ? 1 : Self.small)
                        .opacity(place == 0 ? 1 : place < 0 ? 0.8 : 0.4)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2 + CGFloat(place) * size.height * (0.5 + Self.small / 2) * 0.96)
                        .transition(.opacity)
                }
            }
            // A new pass is a new page: nothing slides over from the last one.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: current)
        }
        .id(pass.start)
        .accessibilityElement()
        .accessibilityLabel(rows[current].notes.joined(separator: " "))
    }
}

/// One row as it rises and falls, each swara as high as it sounds. In aakar the line is what to follow.
private struct RowView: View {
    let row: StageRow
    let isAakar: Bool
    /// The beat of the pass being played, in the current row.
    let now: Int?
    /// The matra of the session that the pass begins on.
    let start: Int
    let marks: LiveMarks
    let size: CGSize

    private static let gap: CGFloat = 0.6

    var body: some View {
        let slots = CGFloat(row.notes.count) + Self.gap * CGFloat(row.breaks.count)
        let step = min(size.width / slots, 92)
        let swaraSize = min(step * 0.72, 62)
        let left = (size.width - step * slots) / 2 + step / 2
        let rise = min(22, (size.height - swaraSize * 2) / 9)
        let points = heights(of: row.notes).enumerated().map { index, height in
            CGPoint(x: left + step * (CGFloat(index) + Self.gap * CGFloat(row.breaks.filter { $0 <= index }.count)),
                    y: size.height / 2 - (CGFloat(height) - 3.5) * rise)
        }
        let note = now.map { $0 - row.start }

        ZStack {
            if let note, points.indices.contains(note) {
                // A held note is marked where it begins.
                let sounding = row.notes.indices.prefix(note + 1).last { row.notes[$0] != "-" } ?? note
                let disc = isAakar ? 28 : min(swaraSize * 1.6, step + 10)
                Circle()
                    .fill(marks[start + row.start + sounding].map { $0.color.opacity(0.24) } ?? Theme.disc)
                    .frame(width: disc, height: disc)
                    .position(points[note])
                    .animation(.easeOut(duration: 0.07), value: points[note])
            }
            if isAakar {
                ForEach(phrases, id: \.lowerBound) { phrase in
                    Glide(points: Array(points[phrase])).stroke(Theme.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            ForEach(row.notes.indices, id: \.self) { i in
                let mark = marks[start + row.start + i]
                if isAakar {
                    Circle().fill(mark?.color ?? Theme.soft)
                        .frame(width: mark == nil ? 7 : 12, height: mark == nil ? 7 : 12)
                        .position(points[i])
                    swara(row.notes[i], min(24, step * 0.46), mark?.color ?? (i == note ? Theme.ink : Theme.soft))
                        .position(x: points[i].x, y: points[i].y + 32)
                    MarkArrow(mark: mark, size: 15).position(x: points[i].x, y: points[i].y - 22)
                } else {
                    swara(row.notes[i], swaraSize, mark?.color ?? Theme.ink).position(points[i])
                    MarkArrow(mark: mark, size: 16).position(x: points[i].x, y: points[i].y - swaraSize * 0.75 - 13)
                }
            }
        }
    }

    /// The notes of each phrase in the row.
    private var phrases: [Range<Int>] {
        zip([0] + row.breaks, row.breaks + [row.notes.count]).map { $0..<$1 }
    }

    @ViewBuilder
    private func swara(_ note: String, _ size: CGFloat, _ color: Color) -> some View {
        if let token = SwaraParser.parseToken(Substring(note)) {
            SwaraView(token: token, fontSize: size, color: color)
        }
    }
}
