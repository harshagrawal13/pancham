import Charts
import SwiftUI

/// The days that were practised, the sessions of the chosen day, and how the grades and the tempo have moved.
struct PracticeView: View {
    let log: PracticeLog
    let onOpen: (Breakdown) -> Void

    @State private var shown = Date.now
    /// Nil shows the last day practised in the month.
    @State private var chosen: Date?

    private let calendar = Calendar.current

    var body: some View {
        let month = PracticeMonth(of: shown, in: log.sessions, calendar: calendar)
        let day = chosen ?? month.lastDay
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 4) {
                    if !Device.isPhone { Text("Your practice").font(Theme.serif(.title)).foregroundStyle(Theme.ink) }
                    if log.couldNotSave {
                        Text("The last session couldn't be saved on this \(Device.name).").font(Theme.ui(.body)).foregroundStyle(Theme.accent)
                    }
                }
                Columns(spacing: 56) {
                    days(month, chosen: day)
                    sessions(on: day, in: month)
                }
                PracticeTrend(sessions: log.sessions, onOpen: onOpen)
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(EdgeInsets(top: Device.isPhone ? 8 : 36, leading: Theme.margin, bottom: 48, trailing: Theme.margin))
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - The month

    private static let cell: CGFloat = 44
    /// On a phone the month is as wide as the page.
    private static let least: CGFloat = Device.isPhone ? 0 : cell
    private static let most: CGFloat = Device.isPhone ? .infinity : cell

    private func days(_ month: PracticeMonth, chosen: Date?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(month.start.formatted(.dateTime.month(.wide).year())).font(Theme.serif(.heading)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                turn("chevron.left", "Earlier month", by: -1, from: month,
                     isOn: log.sessions.first.map { $0.start < month.start } ?? false)
                turn("chevron.right", "Later month", by: 1, from: month,
                     isOn: !calendar.isDate(month.start, equalTo: .now, toGranularity: .month))
            }
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(0..<7, id: \.self) { index in
                        Text(calendar.veryShortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                            .font(Theme.ui(.label))
                            .foregroundStyle(Theme.soft)
                            .frame(minWidth: Self.least, maxWidth: Self.most, minHeight: 24, maxHeight: 24)
                    }
                }
                .accessibilityHidden(true)
                ForEach(month.weeks.indices, id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { index in
                            if let day = month.weeks[week][index] {
                                dayCell(day, sessions: month.sessions[day]?.count ?? 0, isChosen: day == chosen)
                            } else {
                                Color.clear.frame(minWidth: Self.least, maxWidth: Self.most, minHeight: Self.cell, maxHeight: Self.cell)
                            }
                        }
                    }
                }
            }
            Text(summary(month)).font(Theme.ui(.label)).foregroundStyle(Theme.soft)
        }
        .frame(minWidth: Self.least * 7, maxWidth: Self.most * 7)
    }

    private func summary(_ month: PracticeMonth) -> String {
        let count = month.sessions.count
        guard count > 0 else { return "No riyaz this month" }
        let days = "\(count) \(count == 1 ? "day" : "days")"
        return month.seconds > 0 ? "\(days), \(Self.length(month.seconds)) in all" : days
    }

    private func turn(_ symbol: String, _ label: String, by months: Int, from month: PracticeMonth, isOn: Bool) -> some View {
        Button {
            shown = calendar.date(byAdding: .month, value: months, to: month.start) ?? shown
            chosen = nil
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isOn ? Theme.soft : Theme.line)
                .frame(width: Device.isPhone ? 44 : 30, height: Device.isPhone ? 44 : 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .help(label)
        .accessibilityLabel(label)
    }

    private func dayCell(_ day: Date, sessions: Int, isChosen: Bool) -> some View {
        Button { chosen = day } label: {
            Text("\(calendar.component(.day, from: day))")
                .font(Theme.ui(.body, weight: sessions > 0 ? .medium : .regular))
                .monospacedDigit()
                .foregroundStyle(isChosen ? Theme.bg : sessions > 0 ? Theme.ink : day > .now ? Theme.faded : Theme.soft)
                .frame(width: 36, height: 36)
                .background(isChosen ? Theme.accent : sessions > 0 ? Theme.disc : .clear, in: Circle())
                .overlay {
                    if calendar.isDateInToday(day), sessions == 0 { Circle().strokeBorder(Theme.soft, lineWidth: 1) }
                }
                .frame(minWidth: Self.least, maxWidth: Self.most, minHeight: Self.cell, maxHeight: Self.cell)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(sessions > 0)          // disabling it would fade the number
        .accessibilityLabel(day.formatted(date: .long, time: .omitted))
        .accessibilityValue(sessions == 0 ? "No riyaz" : "\(sessions) \(sessions == 1 ? "session" : "sessions")")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: - The day

    @ViewBuilder
    private func sessions(on day: Date?, in month: PracticeMonth) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let day, let sessions = month.sessions[day] {
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(Theme.serif(.heading))
                    .foregroundStyle(Theme.ink)
                    .frame(minHeight: 30)
                VStack(spacing: 0) {
                    ForEach(sessions) { session in
                        SessionRow(session: session, onOpen: onOpen)
                    }
                }
                .padding(.horizontal, -12)
            } else if log.sessions.isEmpty {
                Text("Finish a riyaz and its day is marked here, with how it went.")
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.soft)
                    .frame(minHeight: 30)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    static func length(_ seconds: Int) -> String {
        let minutes = max(1, Int((Double(seconds) / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

private struct SessionRow: View {
    let session: PracticeSession
    let onOpen: (Breakdown) -> Void

    @State private var hovering = false

    var body: some View {
        Button { if let breakdown = session.breakdown { onOpen(breakdown) } } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.start.formatted(date: .omitted, time: .shortened))
                        .font(Theme.ui(.body, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    Text([session.seconds.map(PracticeView.length), "\(session.bpm) BPM"].compactMap { $0 }.joined(separator: ", "))
                        .font(Theme.ui(.label))
                        .foregroundStyle(Theme.soft)
                }
                Spacer(minLength: 0)
                Text(session.score.map(Breakdown.grade) ?? "Not graded").font(Theme.ui(.body)).foregroundStyle(Theme.soft)
                if let score = session.score {
                    Text("\(score)").font(Theme.serif(.title)).foregroundStyle(Theme.ink).frame(minWidth: 38, alignment: .trailing)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(hovering && session.breakdown != nil ? Theme.selected.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(session.breakdown != nil)
        .onHover { hovering = $0 }
    }
}

/// One measure at a time over the last year, a point for each session.
private struct PracticeTrend: View {
    let sessions: [PracticeSession]
    let onOpen: (Breakdown) -> Void

    private enum Measure: String, CaseIterable {
        case grade = "Grade", arrivals = "Arrivals", holding = "Holding", consistency = "Consistency", tempo = "Tempo"

        func value(_ session: PracticeSession) -> Int? {
            switch self {
            case .grade: session.score
            case .arrivals: session.breakdown?.arrival.score
            case .holding: session.breakdown?.hold.score
            case .consistency: session.breakdown?.consistency.score
            case .tempo: session.bpm
            }
        }
    }

    private struct Point: Identifiable {
        let session: PracticeSession
        let value: Int
        var id: UUID { session.id }
    }

    @State private var measure = Measure.grade
    @State private var pointed: UUID?

    private static let day: TimeInterval = 86_400

    var body: some View {
        let points = sessions.filter { $0.start > .now - 365 * Self.day }
            .compactMap { session in measure.value(session).map { Point(session: session, value: $0) } }
        if sessions.count > 1 {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    Text("Over time").font(Theme.serif(.heading)).foregroundStyle(Theme.ink)
                    if !Device.isPhone { choices }
                    Spacer(minLength: 0)
                    if let point = points.first(where: { $0.id == pointed }) {
                        Text("\(point.session.start.formatted(.dateTime.day().month(.abbreviated))): \(point.value)\(measure == .tempo ? " BPM" : "")")
                            .font(Theme.ui(.body))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                    }
                }
                if Device.isPhone {
                    ScrollView(.horizontal) { HStack(spacing: 20) { choices } }.scrollIndicators(.hidden)
                }
                if points.count > 1 {
                    chart(points)
                } else {
                    Text("This fills in once two sessions have been graded.").font(Theme.ui(.body)).foregroundStyle(Theme.soft)
                }
            }
        }
    }

    private var choices: some View {
        ForEach(Measure.allCases, id: \.self) { choice in
            WordButton(choice.rawValue, isOn: measure == choice, onColor: Theme.accent) { measure = choice }
        }
    }

    private func chart(_ points: [Point]) -> some View {
        // Never less than two weeks, so that two sessions of one day don't look like a long climb.
        let first = min(points[0].session.start, .now - 14 * Self.day)
        let isLong = Date.now.timeIntervalSince(first) > 120 * Self.day
        let dates: Date.FormatStyle = isLong ? .dateTime.month(.abbreviated) : .dateTime.day().month(.abbreviated)
        return Chart {
            ForEach(points) { point in
                LineMark(x: .value("Day", point.session.start), y: .value(measure.rawValue, point.value))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Theme.accent)
                if points.count <= 60 || point.id == pointed {
                    PointMark(x: .value("Day", point.session.start), y: .value(measure.rawValue, point.value))
                        .symbolSize(point.id == pointed ? 130 : 50)
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .chartXScale(domain: first...Date.now, range: .plotDimension(startPadding: 8, endPadding: 28))
        .chartYScale(domain: scale(points.map(\.value)))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: Device.isPhone ? 4 : 6)) { _ in
                AxisValueLabel(format: dates)
                    .font(Theme.ui(.label))
                    .foregroundStyle(Theme.soft)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.line)
                AxisValueLabel().font(Theme.ui(.label)).foregroundStyle(Theme.soft)
            }
        }
        .chartOverlay { chart in
            GeometryReader { geo in
                let point = { (x: CGFloat) in
                    guard let plot = chart.plotFrame else { return }
                    let x = x - geo[plot].minX
                    pointed = points.min { distance($0, x, chart) < distance($1, x, chart) }?.id
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let place) = phase else { return pointed = nil }
                        point(place.x)
                    }
                    .onTapGesture { place in
                        if Device.isPhone { return point(place.x) }         // a finger only asks what the point is
                        if let breakdown = points.first(where: { $0.id == pointed })?.session.breakdown { onOpen(breakdown) }
                    }
            }
        }
        .frame(height: 190)
    }

    private func distance(_ point: Point, _ x: CGFloat, _ chart: ChartProxy) -> CGFloat {
        chart.position(forX: point.session.start).map { abs($0 - x) } ?? .infinity
    }

    /// Grades up to 100 and from 50, or lower where they went lower. A tempo with some room around it.
    private func scale(_ values: [Int]) -> ClosedRange<Int> {
        let low = values.min() ?? 0, high = values.max() ?? 100
        return measure == .tempo ? (low / 10 * 10 - 10)...(high / 10 * 10 + 20) : min(50, low / 10 * 10)...100
    }
}
