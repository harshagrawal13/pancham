import XCTest

final class AlankarTests: XCTestCase {
    private let passes = AlankarSession.passes

    /// The phrases of one half, as "S R, R G".
    private func written(_ number: Int, _ direction: AlankarPass.Direction, pass: Int = 0) -> String {
        passes.filter { $0.alankar == number - 1 && $0.voice == .swar && $0.direction == direction }[pass]
            .phrases.map { $0.joined(separator: " ") }.joined(separator: ", ")
    }

    func testTheFirstAlankarGrowsItsPhrase() {
        XCTAssertEqual(written(1, .aaroh), "S R, R G, G M, M P, P D, D N, N ^S")
        XCTAssertEqual(written(1, .aaroh, pass: 1), "S R G, R G M, G M P, M P D, P D N, D N ^S")
        XCTAssertEqual(written(1, .aaroh, pass: 6), "S R G M P D N ^S")
        XCTAssertEqual(written(1, .avroh, pass: 1), "^S N D, N D P, D P M, P M G, M G R, G R S")
    }

    func testTheOtherAlankars() {
        XCTAssertEqual(written(2, .aaroh), "S G, R M, G P, M D, P N, D ^S")
        XCTAssertEqual(written(2, .avroh), "^S D, N P, D M, P G, M R, G S")
        XCTAssertEqual(written(3, .aaroh), "S R, S G, S M, S P, S D, S N, S ^S")
        XCTAssertEqual(written(3, .avroh), "^S N, ^S D, ^S P, ^S M, ^S G, ^S R, ^S S")
        XCTAssertTrue(written(4, .aaroh).hasPrefix("S R S, S R G R S, S R G M G R S, "))
        XCTAssertTrue(written(4, .aaroh).hasSuffix(", S R G M P D N ^S N D P M G R S"))
        XCTAssertTrue(written(4, .avroh).hasPrefix("^S N ^S, ^S N D N ^S, "))
        XCTAssertEqual(written(5, .aaroh), "G R S, M G R, P M G, D P M, N D P, ^S N D")
        XCTAssertEqual(written(5, .avroh), "D N ^S, P D N, M P D, G M P, R G M, S R G")
        XCTAssertEqual(written(6, .aaroh), "S .N R S, R S G R, G R M G, M G P M, P M D P, D P N D, N D ^S N, ^S N ^R ^S")
        XCTAssertTrue(written(6, .avroh).hasPrefix("^S ^R N ^S, N ^S D N, "))
        XCTAssertTrue(written(7, .aaroh).hasPrefix("S .N S R S .N S R S .N S R S - - -, R S R G R S R G R S R G R - - -, "))
        XCTAssertTrue(written(7, .avroh).hasSuffix(", S R S .N S R S .N S R S .N S - - -"))
        XCTAssertEqual(written(8, .aaroh), "S R G M, R G M S, G M S R, M S R G, P D N ^S, D N ^S P, N ^S P D, ^S P D N")
        XCTAssertTrue(written(8, .avroh).hasPrefix("^S N D P, N D P ^S, "))
        XCTAssertTrue(written(9, .aaroh).hasPrefix("S R G S R G M, R G M R G M P, "))
        XCTAssertEqual(written(10, .aaroh), "S S, R R, G G, M M, P P, D D, N N, ^S ^S")
        XCTAssertEqual(written(11, .aaroh), "S M, R P, G D, M N, P ^S")
        XCTAssertTrue(written(12, .aaroh).hasPrefix("S G R S, R M G R, "))
        XCTAssertEqual(Alankar.all.count, 12)
    }

    func testEachAlankarIsSungInSwarAndThenTheSameInAakar() {
        for alankar in Alankar.all.indices {
            let own = passes.filter { $0.alankar == alankar }
            let swar = own.prefix(own.count / 2), aakar = own.suffix(own.count / 2)
            XCTAssertTrue(swar.allSatisfy { $0.voice == .swar } && aakar.allSatisfy { $0.voice == .aakar })
            XCTAssertEqual(swar.map(\.phrases), aakar.map(\.phrases))
            for (number, pass) in swar.enumerated() {
                XCTAssertEqual(pass.direction, number.isMultiple(of: 2) ? .aaroh : .avroh, "every aaroh is followed by its avroh")
            }
        }
        XCTAssertEqual(passes.map(\.alankar), passes.map(\.alankar).sorted())
    }

    func testEachLengthOfTheFirstAlankarGoesUpAndComesDownBeforeTheNext() {
        let swar = passes.prefix { $0.alankar == 0 && $0.voice == .swar }
        XCTAssertEqual(swar.map { $0.phrases[0].joined(separator: " ") }.prefix(6),
                       ["S R", "^S N", "S R G", "^S N D", "S R G M", "^S N D P"])
        XCTAssertEqual(swar.map { $0.phrases[0].count }, [2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8])
    }

    func testEveryPassOpensAGroupOfFourAndWaitsFourBeatsExceptBeforeALongerPhrase() {
        for (pass, next) in zip(passes, passes.dropFirst()) {
            XCTAssertEqual(next.start, pass.start + pass.beats)
            XCTAssertTrue(next.start.isMultiple(of: 4))
            let growsOn = pass.direction == .avroh && (pass.alankar, pass.voice) == (next.alankar, next.voice)
            XCTAssertTrue(growsOn ? (0..<4).contains(pass.rests) : (4..<8).contains(pass.rests))
        }
    }

    func testTheNotationPlaysThePassesInWholeCycles() {
        let composition = AlankarSession.composition()
        let cells = composition.sections.flatMap(\.lines).flatMap(\.cellTexts)
        XCTAssertEqual(composition.taal, .teentaal)
        XCTAssertTrue(cells.count.isMultiple(of: 16))
        for pass in passes {
            XCTAssertEqual(Array(cells[pass.start..<(pass.start + pass.sung)]), pass.phrases.flatMap { $0 })
            XCTAssertTrue(cells[(pass.start + pass.sung)..<(pass.start + pass.beats)].allSatisfy(\.isEmpty))
        }
        XCTAssertTrue(cells[(passes.last!.start + passes.last!.sung)...].allSatisfy(\.isEmpty))
    }

    func testAMatraBelongsToThePassThatCoversIt() {
        for (index, pass) in passes.enumerated() {
            XCTAssertEqual(AlankarSession.index(atMatra: pass.start), index)
            XCTAssertEqual(AlankarSession.index(atMatra: pass.start + pass.beats - 1), index)
        }
        XCTAssertEqual(passes[AlankarSession.firstPass(of: 0, .aakar, .avroh)].start, 272 + 20)
    }
}
