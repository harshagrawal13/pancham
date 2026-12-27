import XCTest

/// Typing on the page: which keys write, and where the caret goes.
@MainActor
final class WriterTests: XCTestCase {
    private let writer = Writer()
    private let song = Composition(taal: .kaharwa)

    override func setUp() async throws { writer.begin(song) }

    private func type(_ text: String) {
        for letter in text { writer.press(letter == " " ? .space : .letter(letter)) }
    }

    private func swaras(_ line: Int, _ count: Int) -> [String] {
        Array(song.sections[0].lines[line].cellTexts.prefix(count))
    }

    func testLettersFillAMatraAndSpaceMovesOn() {
        type("S RG .n^sM' - pm")
        XCTAssertEqual(swaras(0, 5), ["S", "R G", ".n ^S M'", "-", "P M"])
        XCTAssertEqual(writer.cell, 4)
    }

    func testAMatraTakesFourSwarasAndTypingOverItStartsAgain() {
        type("SRGMP")
        XCTAssertEqual(swaras(0, 1), ["S R G M"])
        writer.press(.right)
        writer.press(.left)
        type("N")
        XCTAssertEqual(swaras(0, 1), ["N"])
    }

    func testThePhonesKeysGiveWholeSwaras() {
        writer.press(.swara(".n"))
        writer.press(.swara("^M'"))
        writer.press(.space)
        writer.press(.swara("-"))
        XCTAssertEqual(swaras(0, 2), [".n ^M'", "-"])
        XCTAssertEqual(writer.box?.text, "-")
    }

    func testDeleteTakesOneSwaraThenGoesBack() {
        type("S RG")
        writer.press(.delete)
        XCTAssertEqual(swaras(0, 2), ["S", "R"])
        writer.press(.delete)
        writer.press(.delete)
        XCTAssertEqual(writer.cell, 0)
        writer.press(.delete)                       // on a matra it has just come to, the whole of it
        XCTAssertEqual(swaras(0, 2), ["", ""])
    }

    func testReturnAndSpaceAtTheEndMakeANewLine() {
        writer.press(.enter)
        XCTAssertEqual(writer.row, Composition.Row(section: 0, line: 1))
        type(String(repeating: "S ", count: 8))
        XCTAssertEqual(song.sections[0].lines.count, 3)
        XCTAssertEqual(writer.row, Composition.Row(section: 0, line: 2))
        XCTAssertEqual(writer.cell, 0)
    }

    func testTabGoesToTheWordsAndBackWithoutLosingThePlayingOrder() {
        writer.press(.enter)
        song.performance = [PerformanceStep(section: 0, line: 1), PerformanceStep(section: 0, line: 0)]
        writer.begin(song, at: Composition.Row(section: 0, line: 0), cell: 3)
        writer.press(.tab)
        XCTAssertEqual(song.sections[0].lines.map(\.type), [.notation, .lyric, .notation])
        XCTAssertEqual(song.performance.map(\.line), [2, 0])
        XCTAssertTrue(writer.isInWords)
        type("S")                                   // the text field has the letters here
        XCTAssertEqual(song.sections[0].lines[1].cellTexts, Array(repeating: "", count: 8))
        writer.press(.tab)
        XCTAssertEqual(writer.row, Composition.Row(section: 0, line: 0))
        XCTAssertEqual(writer.cell, 3)
        writer.press(.tab)
        XCTAssertEqual(song.sections[0].lines.count, 3)
    }

    func testEachSwaraIsHeardAndAHoldIsNot() {
        var heard: [String] = []
        writer.onSwara = { heard.append($0) }
        type("SR - M'x")
        XCTAssertEqual(heard, ["S", "R", "M", "M'"])
    }

    func testTheCaretRecoversWhenItsLineIsRemoved() {
        writer.press(.enter)
        song.removeLine(id: song.sections[0].lines[1].id, fromSection: song.sections[0].id)
        type("SR")
        XCTAssertEqual(writer.row, Composition.Row(section: 0, line: 0))
        XCTAssertEqual(swaras(0, 1), ["R"])
    }
}
