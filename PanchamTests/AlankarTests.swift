import XCTest

final class AlankarTests: XCTestCase {
    private func written(_ beats: [String]) -> String {
        beats.map { $0.isEmpty ? "." : $0 }.joined(separator: " ")
    }

    func testPairsClimbToHighSaAndThenComeBackDown() {
        let pairs = Alankar.all[0]
        XCTAssertEqual(written(pairs.aaroh), "S R R G G M M P P D D N N ^S . .")
        XCTAssertEqual(written(pairs.avroh), "^S N N D D P P M M G G R R S . .")
    }

    func testThreeNotesRestForOneBeat() {
        XCTAssertEqual(written(Alankar.all[1].aaroh), "S R G . R G M . G M P . M P D . P D N . D N ^S .")
        XCTAssertEqual(written(Alankar.all[1].avroh), "^S N D . N D P . D P M . P M G . M G R . G R S .")
    }

    func testThePhraseGrowsByOneNoteUpToTheWholeSaptak() {
        XCTAssertEqual(Alankar.all.map(\.length), [2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(written(Alankar.all[6].aaroh + Alankar.all[6].avroh), "S R G M P D N ^S ^S N D P M G R S")
    }

    func testEveryPhraseFromThreeNotesStartsAGroupOfFour() {
        for alankar in Alankar.all.dropFirst() {
            for half in [alankar.aaroh, alankar.avroh] {
                let starts = half.indices.filter { !half[$0].isEmpty && ($0 == 0 || half[$0 - 1].isEmpty) }
                XCTAssertTrue(starts.allSatisfy { $0.isMultiple(of: 4) }, alankar.name)
                XCTAssertEqual(half.filter { !$0.isEmpty }.count, alankar.length * (9 - alankar.length), alankar.name)
            }
        }
    }

    func testEveryAlankarFillsWholeCyclesWithTheAvrohOnSamOrKhali() {
        for alankar in Alankar.all {
            XCTAssertTrue(alankar.aaroh.count.isMultiple(of: 8), alankar.name)
            XCTAssertTrue((alankar.aaroh + alankar.avroh).count.isMultiple(of: 16), alankar.name)
        }
    }

    func testTheNotationHoldsOneNotePerMatraAndNamesTheRests() {
        for alankar in Alankar.all {
            let composition = alankar.composition()
            let lines = composition.sections[0].lines
            XCTAssertEqual(composition.taal, .teentaal)
            XCTAssertEqual(lines.filter { $0.type == .notation }.flatMap(\.cellTexts), alankar.aaroh + alankar.avroh)
            let words = lines.filter { $0.type == .lyric }.flatMap(\.cellTexts)
            XCTAssertEqual(words.indices.filter { words[$0] == "rest" },
                           (alankar.aaroh + alankar.avroh).indices.filter { (alankar.aaroh + alankar.avroh)[$0].isEmpty })
            XCTAssertEqual(words.firstIndex(of: "avroh"), alankar.aaroh.count)
        }
    }
}
