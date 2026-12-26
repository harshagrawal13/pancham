import XCTest

final class TablaThekaTests: XCTestCase {
    private func drums(_ taal: TaalID) -> [Bool] {
        zip(taal.theka, taal.markers).map { bol, marker in
            bol.strokes(marker: marker, beat: 0).contains { $0.drum == .bayan }
        }
    }

    func testTeentaalFillsTheCycleAndDropsTheBassFromMatra10To13() throws {
        let bass = drums(.teentaal)
        XCTAssertEqual(bass.count, TaalID.teentaal.matras)
        XCTAssertEqual(bass.indices.filter { !bass[$0] }.map { $0 + 1 }, [10, 11, 12, 13])
    }

    func testEveryTaalHasOneBolPerMatraWithDhaOnSamAndNoBassOnKhali() {
        for taal in TaalID.allCases {
            XCTAssertEqual(taal.theka.count, taal.matras, taal.name)
            for (bol, marker) in zip(taal.theka, taal.markers) {
                if marker == "X" { XCTAssertEqual(bol, .dha, taal.name) }
            }
        }
        for taal in [TaalID.deepchandi, .kaharwa] {
            let khali = taal.markers.firstIndex(of: "0")!
            XCTAssertEqual(taal.theka[khali], .na, taal.name)
        }
    }

    func testKeSoundsAClosedBassAndARestSoundsNothing() {
        for beat in 0..<3 {
            XCTAssertEqual(TablaBol.ke.strokes(marker: "", beat: beat).map(\.key), [27 + UInt8(beat)])
        }
        XCTAssertTrue(TablaBol.rest.strokes(marker: "", beat: 0).isEmpty)
    }

    /// The same cycle, entered at khali: each bol must stay with its own tali or khali.
    func testStartingFromKhaliKeepsEveryBolOnItsMatra() throws {
        let fromSam = Array(zip(TaalID.teentaal.theka, TaalID.teentaal.markers))
        let fromKhali = Array(zip(TaalID.teentaal_khali.theka, TaalID.teentaal_khali.markers))
        for i in 0..<16 {
            XCTAssertEqual(fromKhali[i].0, fromSam[(i + 8) % 16].0, "column \(i + 1)")
        }
        XCTAssertEqual(fromKhali.first { $0.1 == "X" }?.0, .dha)
    }

    func testSamIsTheLoudestStrokeInEveryCycle() throws {
        let theka = TaalID.teentaal.theka, markers = TaalID.teentaal.markers
        for cycle in 0..<15 {
            let loudness = (0..<16).map { i in
                theka[i].strokes(marker: markers[i], beat: cycle * 16 + i).map(\.velocity).max() ?? 0
            }
            XCTAssertEqual(loudness.indices.filter { loudness[$0] == loudness.max() }, [0], "cycle \(cycle + 1)")
        }
    }

    func testRepeatedBolsUseDifferentTakes() {
        XCTAssertNotEqual(TablaBol.dhin.strokes(marker: "", beat: 1).map(\.key),
                          TablaBol.dhin.strokes(marker: "", beat: 2).map(\.key))
    }

    func testTeentaalReadsAsItIsSaid() {
        XCTAssertEqual(TaalID.teentaal.theka.map(\.name).joined(separator: " "),
                       "Dha Dhin Dhin Dha Dha Dhin Dhin Dha Dha Tin Tin Na Na Dhin Dhin Dha")
    }

    func testTheThekaAloneFillsEveryCycleWithoutANote() {
        let alone = TaalID.teentaal.thekaAlone(cycles: 3, bpm: 80)
        XCTAssertEqual(alone.performanceUnits().map(\.stepIndex), [0, 1, 2])
        for line in alone.sections.flatMap(\.lines) {
            XCTAssertEqual(line.cells.map(\.text), Array(repeating: "", count: 16))
        }
    }
}
