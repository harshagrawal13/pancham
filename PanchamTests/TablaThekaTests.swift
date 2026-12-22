import XCTest

final class TablaThekaTests: XCTestCase {
    private func drums(_ taal: TaalID) throws -> [Bool] {
        try zip(XCTUnwrap(taal.theka), taal.markers).map { bol, marker in
            bol.strokes(marker: marker, beat: 0).contains { $0.drum == .bayan }
        }
    }

    func testTeentaalFillsTheCycleAndDropsTheBassFromMatra10To13() throws {
        let bass = try drums(.teentaal)
        XCTAssertEqual(bass.count, TaalID.teentaal.matras)
        XCTAssertEqual(bass.indices.filter { !bass[$0] }.map { $0 + 1 }, [10, 11, 12, 13])
    }

    /// The same cycle, entered at khali: each bol must stay with its own tali or khali.
    func testStartingFromKhaliKeepsEveryBolOnItsMatra() throws {
        let fromSam = Array(zip(try XCTUnwrap(TaalID.teentaal.theka), TaalID.teentaal.markers))
        let fromKhali = Array(zip(try XCTUnwrap(TaalID.teentaal_khali.theka), TaalID.teentaal_khali.markers))
        for i in 0..<16 {
            XCTAssertEqual(fromKhali[i].0, fromSam[(i + 8) % 16].0, "column \(i + 1)")
        }
        XCTAssertEqual(fromKhali.first { $0.1 == "X" }?.0, .dha)
    }

    func testSamIsTheLoudestStrokeInEveryCycle() throws {
        let theka = try XCTUnwrap(TaalID.teentaal.theka), markers = TaalID.teentaal.markers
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
}
