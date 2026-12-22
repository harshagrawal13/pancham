import Foundation
import XCTest

@MainActor
final class RewriteRegressionTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pancham-regression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Swara DSL Parser

    func testSwaraParserSustainVsSaAndModifiers() {
        let bareS = SwaraParser.parse(cell: "s")
        XCTAssertEqual(bareS.count, 1)
        XCTAssertTrue(bareS[0].isSustain)
        XCTAssertEqual(bareS[0].glyph, "ऽ")

        let mandraS = SwaraParser.parse(cell: ".s")
        XCTAssertEqual(mandraS.count, 1)
        XCTAssertFalse(mandraS[0].isSustain)
        XCTAssertTrue(mandraS[0].isMandra)
        XCTAssertEqual(mandraS[0].glyph, "सा")

        let saWord = SwaraParser.parse(cell: "sa")
        XCTAssertEqual(saWord.count, 1)
        XCTAssertFalse(saWord[0].isSustain)
        XCTAssertEqual(saWord[0].glyph, "सा")

        let swappedMod = SwaraParser.parse(cell: "M'.")
        XCTAssertEqual(swappedMod.count, 1)
        XCTAssertTrue(swappedMod[0].isTivra)
        XCTAssertTrue(swappedMod[0].isMandra)
        XCTAssertEqual(swappedMod[0].glyph, "म")

        let unknown = SwaraParser.parse(cell: "SR")
        XCTAssertEqual(unknown.count, 1)
        XCTAssertEqual(unknown[0].glyph, "SR")
    }

    // MARK: - Composition Normalization, Undo & Performance Steps

    func testTaalChangeNormalizesAndUndoRestoresTruncatedCells() {
        let um = UndoManager()
        let comp = Composition(title: "Yaman", taal: .teentaal)
        comp.undoManager = um
        comp.sections[0].lines[0].cells[15].text = "N"
        XCTAssertEqual(comp.sections[0].lines[0].cells.count, 16)

        comp.changeTaal(to: .kaharwa)
        XCTAssertEqual(comp.taal, .kaharwa)
        XCTAssertEqual(comp.sections[0].lines[0].cells.count, 8)

        um.undo()
        XCTAssertEqual(comp.taal, .teentaal)
        XCTAssertEqual(comp.sections[0].lines[0].cells.count, 16)
        XCTAssertEqual(comp.sections[0].lines[0].cells[15].text, "N")
    }

    func testRemovingSectionReindexesPerformanceSteps() {
        let comp = Composition(title: "Yaman", taal: .kaharwa, form: .chotaKhayal)
        comp.addSection(name: "Antara")
        comp.addSection(name: "Sanchari")
        comp.performance = [
            PerformanceStep(section: 0, line: 0, repeats: 2),
            PerformanceStep(section: 1, line: 0, repeats: 1),
            PerformanceStep(section: 2, line: 0, repeats: 1),
        ]

        let middleID = comp.sections[1].id
        comp.removeSection(id: middleID)

        XCTAssertEqual(comp.sections.count, 2)
        XCTAssertEqual(comp.performance.count, 2)
        XCTAssertEqual(comp.performance[0].section, 0)
        XCTAssertEqual(comp.performance[1].section, 1)
    }

    func testSingleLineMukhdaDoesNotTripleRepeat() {
        let comp = Composition(title: "Solo", taal: .kaharwa, form: .sargamGeet)
        let steps = comp.defaultPerformanceSteps()
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps[0].repeats, 2)
    }

    // MARK: - Workspace Delete, Rename & Corrupt File Safety

    func testDeleteWithUnsavedEditsDoesNotResurrectFile() async throws {
        let account = Account(id: UUID(), email: "test@example.com", isAdmin: false)
        let session = AuthSession(directory: tempDir)
        let ws = LibraryWorkspace(session: session, account: account, base: tempDir)
        let url = try XCTUnwrap(ws.createNotation(named: "Ephemeral"))
        try await Task.sleep(for: .milliseconds(50))

        // Mutate inside debounce window, then immediately delete.
        ws.composition.title = "Edited right before delete"
        ws.delete(url)

        // Wait past the 350ms autosave debounce to ensure no timer resurrects it.
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        ws.stop()
    }

    func testRenameFlushesUnsavedEditsAndDoesNotResurrectOldPath() async throws {
        let account = Account(id: UUID(), email: "test@example.com", isAdmin: false)
        let session = AuthSession(directory: tempDir)
        let ws = LibraryWorkspace(session: session, account: account, base: tempDir)
        let oldURL = try XCTUnwrap(ws.createNotation(named: "OldName"))
        try await Task.sleep(for: .milliseconds(50))

        ws.composition.raga = "Bhairav"
        ws.rename(oldURL, to: "NewName")
        try await Task.sleep(for: .milliseconds(500))

        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent("NewName.pancham")
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newURL.path))
        let reloaded = try CompositionStore.loadStrict(from: newURL)
        XCTAssertEqual(reloaded.raga, "Bhairav")
        ws.stop()
    }

    func testCorruptFileIsNotOverwrittenWithBlankComposition() async throws {
        let account = Account(id: UUID(), email: "test@example.com", isAdmin: false)
        let session = AuthSession(directory: tempDir)
        let ws = LibraryWorkspace(session: session, account: account, base: tempDir)
        let badURL = ws.storage.libraryRoot.appendingPathComponent("Broken.pancham")
        let garbage = Data("{ not valid json".utf8)
        try garbage.write(to: badURL)
        ws.library.reload()

        ws.selectedURL = badURL
        ws.loadSelected(force: true)
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertNotNil(ws.loadError)
        XCTAssertTrue(ws.isReadOnly)
        ws.flushEdits()
        XCTAssertEqual(try Data(contentsOf: badURL), garbage)
        ws.stop()
    }

    func testCaseOnlyRenameWorksOnAPFS() throws {
        let lib = Library(root: tempDir)
        let original = try XCTUnwrap(lib.createFile(named: "Yaman"))
        let renamed = try XCTUnwrap(lib.rename(original, to: "yaman"))
        XCTAssertEqual(renamed.lastPathComponent, "yaman.pancham")
        XCTAssertFalse(renamed.lastPathComponent.contains("2"))
    }
}
