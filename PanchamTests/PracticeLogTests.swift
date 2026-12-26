import XCTest

/// Practice is kept for years: it has to come back as it was, and nothing may be lost on the way.
@MainActor
final class PracticeLogTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pn-practice-\(UUID().uuidString.prefix(8))")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_798_000_000 + seconds) }

    private func reloaded() -> PracticeLog {
        let log = PracticeLog(folder: folder)
        log.load()
        return log
    }

    func testSessionsComeBackOldestFirst() {
        let log = PracticeLog(folder: folder)
        let late = PracticeSession(start: at(9000), seconds: 600, bpm: 85, breakdown: Breakdown([], date: at(9600)))
        let early = PracticeSession(start: at(0), seconds: 300, bpm: 80, breakdown: nil)
        log.keep(late)
        log.keep(early)
        XCTAssertEqual(log.sessions, [early, late])
        XCTAssertEqual(reloaded().sessions, [early, late])
        XCTAssertFalse(log.couldNotSave)
    }

    func testTheGradedVersionReplacesTheUngradedOne() {
        let log = PracticeLog(folder: folder)
        var session = PracticeSession(start: at(0), seconds: 300, bpm: 80, breakdown: nil)
        log.keep(session)
        session.breakdown = Breakdown([], date: at(300))
        log.keep(session)
        XCTAssertEqual(reloaded().sessions, [session])
    }

    func testAFewSecondsAreNotPractice() {
        let log = PracticeLog(folder: folder)
        log.keep(PracticeSession(start: at(0), seconds: 20, bpm: 80, breakdown: nil))
        XCTAssertTrue(log.sessions.isEmpty)
        XCTAssertTrue(reloaded().sessions.isEmpty)
    }

    func testAnUnreadableFileIsSkippedAndLeftInPlace() throws {
        PracticeLog(folder: folder).keep(PracticeSession(start: at(0), seconds: 300, bpm: 80, breakdown: nil))
        let broken = folder.appendingPathComponent("broken.json")
        try Data("{".utf8).write(to: broken)
        XCTAssertEqual(reloaded().sessions.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: broken.path))
    }

    func testASessionThatCannotBeWrittenIsStillShownAndSaidSo() throws {
        try Data().write(to: folder)            // a file where the folder should be
        let log = PracticeLog(folder: folder)
        log.keep(PracticeSession(start: at(0), seconds: 300, bpm: 80, breakdown: nil))
        XCTAssertEqual(log.sessions.count, 1)
        XCTAssertTrue(log.couldNotSave)
    }

    /// If this fails, sessions people already have can no longer be read. Make the new field optional.
    func testTheFirstFormatCanStillBeRead() throws {
        let aspect = #"{"score":81,"remark":"Steady."}"#
        let json = """
        {"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","start":"2026-12-24T18:05:00Z","seconds":1320,"bpm":85,"breakdown":{
        "date":"2026-12-24T18:27:00Z","bpm":85,"score":82,"headline":"A good session.","arrival":\(aspect),"hold":\(aspect),
        "consistency":\(aspect),"good":["Re was your most dependable swar."],"next":["Dha: hold it."],
        "weakMoves":[{"from":5,"to":9,"count":4,"score":60,"fault":"slide","faulty":3},{"to":0,"count":4,"score":60,"faulty":3}],
        "swaras":[{"swar":2,"count":40,"off":0,"spread":6.5,"score":97}]}}
        """
        let session = try JSONDecoder.iso.decode(PracticeSession.self, from: Data(json.utf8))
        XCTAssertEqual(session.score, 82)
        XCTAssertEqual(session.breakdown?.weakMoves.count, 2)
    }

    // MARK: - The calendar

    func testAMonthIsLaidOutFromTheFirstWeekday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25))!     // the 1st is a Tuesday
        for (firstWeekday, blank) in [(2, 1), (1, 2)] {
            calendar.firstWeekday = firstWeekday
            let month = PracticeMonth(of: date, in: [], calendar: calendar)
            XCTAssertEqual(month.weeks[0].prefix { $0 == nil }.count, blank)
            XCTAssertEqual(month.weeks.joined().compactMap { $0 }.count, 31)
            XCTAssertTrue(month.weeks.allSatisfy { $0.count == 7 })
        }
    }

    func testSessionsFallOnTheirOwnDayAndMonth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        func session(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> PracticeSession {
            let start = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
            return PracticeSession(start: start, seconds: 600, bpm: 80, breakdown: nil)
        }
        let all = [session(11, 30, 23, 59), session(12, 1, 0, 0), session(12, 31, 6, 0), session(12, 31, 23, 59)]
        let month = PracticeMonth(of: all[1].start, in: all, calendar: calendar)
        XCTAssertEqual(month.sessions.count, 2)
        XCTAssertEqual(month.seconds, 1800)
        XCTAssertEqual(month.lastDay.flatMap { month.sessions[$0] }?.count, 2)
    }
}
