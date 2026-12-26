import Foundation
import Observation

/// One riyaz that was done: when, for how long, at what tempo and how it went. Never the singing itself.
///
/// These are kept for years, so a field added here or to `Breakdown` later has to be optional, or older sessions
/// can no longer be read.
struct PracticeSession: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    let start: Date
    /// How long the music played. Nil for a session from before this was kept.
    let seconds: Int?
    let bpm: Int
    /// Nil when it wasn't graded, because there was no microphone or Pancham was closed first.
    var breakdown: Breakdown?

    var score: Int? { breakdown?.score }

    /// Less than this is trying something out, unless there was enough in it to grade.
    static let least = 60
    var isWorthKeeping: Bool { score != nil || (seconds ?? 0) >= Self.least }
}

/// Every riyaz of one account, a file for each. A file is written once or twice, when its session ends, and never
/// touched again.
@MainActor @Observable
final class PracticeLog {
    /// Oldest first.
    private(set) var sessions: [PracticeSession] = []
    /// The last session is only in memory.
    private(set) var couldNotSave = false

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var isLoaded = false

    init(folder: URL) {
        self.folder = folder
    }

    /// Reads what is there. A file that can't be read is left alone.
    func load() {
        guard !isLoaded else { return }
        isLoaded = true
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        sessions = files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder.iso.decode(PracticeSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.start < $1.start }
    }

    /// Keeps a session, in place of an earlier version of the same one.
    func keep(_ session: PracticeSession) {
        guard session.isWorthKeeping else { return }
        load()
        sessions.removeAll { $0.id == session.id }
        sessions.insert(session, at: sessions.firstIndex { $0.start > session.start } ?? sessions.count)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(session.id.uuidString.lowercased()).appendingPathExtension("json")
            try JSONEncoder.iso.encode(session).write(to: file, options: .atomic)
            couldNotSave = false
        } catch {
            couldNotSave = true
        }
    }
}

/// A month as a calendar shows it, and the practice in it.
struct PracticeMonth {
    let start: Date
    /// Weeks from the calendar's own first weekday. Nil before the 1st and after the last.
    let weeks: [[Date?]]
    /// By the start of the day.
    let sessions: [Date: [PracticeSession]]

    init(of date: Date, in all: [PracticeSession], calendar: Calendar = .current) {
        let month = calendar.dateInterval(of: .month, for: date)!
        start = month.start
        let count = calendar.range(of: .day, in: .month, for: date)!.count
        let blank = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        var cells = [Date?](repeating: nil, count: blank)
        cells += (0..<count).map { calendar.date(byAdding: .day, value: $0, to: month.start).map(calendar.startOfDay) }
        while !cells.count.isMultiple(of: 7) { cells.append(nil) }
        weeks = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
        sessions = Dictionary(grouping: all.filter { $0.start >= month.start && $0.start < month.end }) { calendar.startOfDay(for: $0.start) }
    }

    var lastDay: Date? { sessions.keys.max() }
    var seconds: Int { sessions.values.joined().reduce(0) { $0 + ($1.seconds ?? 0) } }
}
