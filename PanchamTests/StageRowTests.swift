import XCTest

/// How a pass is laid out on a phone.
final class StageRowTests: XCTestCase {
    func testEveryNoteOfEveryPassIsShownOnceInItsPlace() {
        for pass in AlankarSession.passes {
            let rows = StageRow.rows(of: pass.phrases)
            XCTAssertEqual(rows.flatMap(\.notes), pass.phrases.flatMap { $0 })
            var beat = 0
            for row in rows {
                XCTAssertEqual(row.start, beat)
                XCTAssertTrue((1...8).contains(row.notes.count), "\(row.notes.count) notes don't fit a phone")
                beat = row.beats.upperBound
            }
            XCTAssertEqual(beat, pass.sung)
        }
    }

    func testShortPhrasesShareARowAndLongOnesTakeTwo() {
        let short = StageRow.rows(of: [["S", "R"], ["R", "G"], ["G", "M"], ["M", "P"]])
        XCTAssertEqual(short, [StageRow(start: 0, notes: ["S", "R", "R", "G", "G", "M"], breaks: [2, 4]), StageRow(start: 6, notes: ["M", "P"])])
        let long = StageRow.rows(of: [Array(repeating: "S", count: 9), ["R"]])
        XCTAssertEqual(long.map(\.notes.count), [5, 5])
        XCTAssertEqual(long.map(\.breaks), [[], [4]])
    }
}
