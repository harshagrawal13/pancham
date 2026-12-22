import XCTest

final class EventCursorTests: XCTestCase {
    private let beats: [(time: Double, action: String)] = [(0, "sam"), (0.5, "two"), (2, "end")]

    func testLoopsKeepExactTimeHoweverLateTheyAreAsked() {
        var cursor = EventCursor(beats, duration: 2, loops: true, from: 0)
        var heard: [(String, Double)] = []
        for now in [0.013, 0.6, 2.017, 2.51, 6.6] { cursor.advance(to: now) { heard.append(($0, $1)) } }
        XCTAssertEqual(heard.map(\.0), ["sam", "two", "end", "sam", "two", "end", "sam", "two", "end", "sam", "two"])
        XCTAssertEqual(heard.map(\.1), [0, 0.5, 2, 2, 2.5, 4, 4, 4.5, 6, 6, 6.5])
        XCTAssertFalse(cursor.isFinished(at: 100))
    }

    func testStartsPartWayAndFinishesWithoutLooping() {
        var cursor = EventCursor(beats, duration: 2, loops: false, from: 0.4)
        var heard: [(String, Double)] = []
        cursor.advance(to: 0.2) { heard.append(($0, $1)) }
        XCTAssertEqual(heard.map(\.0), ["two"])
        XCTAssertEqual(heard[0].1, 0.1, accuracy: 1e-9)
        XCTAssertFalse(cursor.isFinished(at: 1.5))
        cursor.advance(to: 5) { heard.append(($0, $1)) }
        XCTAssertEqual(heard.map(\.0), ["two", "end"])
        XCTAssertTrue(cursor.isFinished(at: 1.7))
    }
}
