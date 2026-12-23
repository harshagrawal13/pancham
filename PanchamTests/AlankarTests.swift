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

    func testTheOpeningIsSpelledOut() {
        XCTAssertEqual(Alankar(direction: .aaroh, length: 3).opening, "Sa Re Ga")
        XCTAssertEqual(Alankar(direction: .avroh, length: 4).opening, "Sa Ni Dha Pa")
    }

    func testEveryAlankarOpensWithSaOnTheFirstBeatOfAGroupOfFour() {
        let notes = Alankar.all.flatMap(\.beats)
        for (alankar, start) in zip(Alankar.all, Alankar.starts) {
            XCTAssertTrue(start.isMultiple(of: 4))
            XCTAssertEqual(notes[start], alankar.direction == .aaroh ? "S" : "^S")
            let sung = alankar.beats.prefix { !$0.isEmpty }
            XCTAssertEqual(sung.count, alankar.length * (9 - alankar.length), "no rest inside a run")
            XCTAssertLessThan(alankar.beats.count - sung.count, 4)
        }
        XCTAssertTrue(notes.count.isMultiple(of: 16), "the repeat starts on sam")
    }

    func testTheNotationHoldsOneNotePerMatra() {
        let composition = Alankar.composition()
        XCTAssertEqual(composition.taal, .teentaal)
        XCTAssertEqual(composition.sections.flatMap(\.lines).flatMap(\.cellTexts), Alankar.all.flatMap(\.beats))
    }

    func testAMatraBelongsToTheAlankarThatCoversIt() {
        for (index, start) in Alankar.starts.enumerated() {
            XCTAssertEqual(Alankar.index(atMatra: start), index)
            XCTAssertEqual(Alankar.index(atMatra: start + Alankar.all[index].beats.count - 1), index)
        }
    }
}
