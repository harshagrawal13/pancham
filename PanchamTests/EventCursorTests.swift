import XCTest

final class EventCursorTests: XCTestCase {
    private let beats: [(time: Double, action: String)] = [(0, "sam"), (0.5, "two"), (2, "end")]

    func testStartsPartWayAndFinishes() {
        var cursor = EventCursor(beats, duration: 2, from: 0.4)
        var heard: [(String, Double)] = []
        cursor.advance(to: 0.2) { heard.append(($0, $1)) }
        XCTAssertEqual(heard.map(\.0), ["two"])
        XCTAssertEqual(heard[0].1, 0.1, accuracy: 1e-9)
        XCTAssertFalse(cursor.isFinished(at: 1.5))
        cursor.advance(to: 5) { heard.append(($0, $1)) }
        XCTAssertEqual(heard.map(\.0), ["two", "end"])
        XCTAssertTrue(cursor.isFinished(at: 1.7))
    }

    func testStartingAtAnEventIncludesItDespiteRounding() {
        let beat = 60.0 / 70
        let accumulated = (0..<100).reduce(into: [0.0]) { times, _ in times.append(times.last! + beat) }
        for matra in 0..<100 {
            var cursor = EventCursor(accumulated.enumerated().map { (time: $1, action: $0) }, duration: 1000, from: Double(matra) * beat)
            var first: Int?
            cursor.advance(to: 0.001) { action, _ in first = first ?? action }
            XCTAssertEqual(first, matra)
        }
    }
}
