import XCTest

final class AlankarTests: XCTestCase {
    private func written(_ direction: Alankar.Direction, _ length: Int) -> String {
        Alankar(direction: direction, length: length).beats.map { $0.isEmpty ? "." : $0 }.joined(separator: " ")
    }

    func testPhrasesRunOnAndOnlyTheEndRests() {
        XCTAssertEqual(written(.aaroh, 2), "S R R G G M M P P D D N N ^S . .")
        XCTAssertEqual(written(.aaroh, 3), "S R G R G M G M P M P D P D N D N ^S . .")
        XCTAssertEqual(written(.avroh, 2), "^S N N D D P P M M G G R R S . .")
        XCTAssertEqual(written(.avroh, 3), "^S N D N D P D P M P M G M G R G R S . .")
        XCTAssertEqual(written(.aaroh, 8), "S R G M P D N ^S")
    }

    func testEveryAarohComesBeforeEveryAvroh() {
        XCTAssertEqual(Alankar.all.map(\.direction), Array(repeating: .aaroh, count: 7) + Array(repeating: .avroh, count: 7))
        XCTAssertEqual(Alankar.all.map(\.length), Array(2...8) + Array(2...8))
    }

    func testEveryAlankarOpensWithSaOnTheFirstBeatOfAGroupOfFour() {
        let notes = Alankar.all.flatMap(\.beats)
        for (alankar, start) in zip(Alankar.all, Alankar.starts) {
            XCTAssertTrue(start.isMultiple(of: 4), alankar.opening)
            XCTAssertEqual(notes[start], alankar.direction == .aaroh ? "S" : "^S")
            let sung = alankar.beats.prefix { !$0.isEmpty }
            XCTAssertEqual(sung.count, alankar.length * (9 - alankar.length), "no rest inside \(alankar.opening)")
            XCTAssertLessThan(alankar.beats.count - sung.count, 4)
        }
        XCTAssertTrue(notes.count.isMultiple(of: 16), "the repeat starts on sam")
    }

    func testTheNotationHoldsOneNotePerMatraAndMarksStartsAndRests() {
        let composition = Alankar.composition()
        let lines = composition.sections[0].lines
        let notes = Alankar.all.flatMap(\.beats)
        XCTAssertEqual(composition.taal, .teentaal)
        XCTAssertEqual(lines.filter { $0.type == .notation }.flatMap(\.cellTexts), notes)
        let words = lines.filter { $0.type == .lyric }.flatMap(\.cellTexts)
        XCTAssertEqual(words.indices.filter { words[$0] == "rest" }, notes.indices.filter { notes[$0].isEmpty })
        XCTAssertEqual(words.indices.filter { ["aaroh", "avroh"].contains(words[$0]) }, Alankar.starts)
    }
}
