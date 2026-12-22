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

    // MARK: - Autosave and undo

    private func workspace() -> LibraryWorkspace {
        let nowhere = URL(string: "http://127.0.0.1:9")!
        return LibraryWorkspace(
            session: AuthSession(config: ServerConfig(authURL: nowhere, restURL: nowhere), directory: tempDir),
            account: Account(id: UUID(), email: "test@example.com", isAdmin: false),
            base: tempDir
        )
    }

    private func open(_ name: String, in ws: LibraryWorkspace) async throws -> URL {
        let url = try XCTUnwrap(ws.createNotation(named: name))
        for _ in 0..<100 where ws.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(ws.isLoading)
        return url
    }

    func testCellsAddedByALongerTaalReportEdits() {
        let comp = Composition(title: "Grows", taal: .kaharwa)
        comp.changeTaal(to: .teentaal)
        var mutations = 0
        comp.onMutation = { mutations += 1 }
        comp.sections[0].lines[0].cells[15].text = "N"
        XCTAssertEqual(mutations, 1)
    }

    func testUndoingACellEditStillWorksAfterUndoingAStructuralEdit() {
        let um = UndoManager()
        um.groupsByEvent = false
        let comp = Composition(title: "Undo", taal: .teentaal)
        comp.undoManager = um
        let focus = EditorFocusStub(comp)
        um.beginUndoGrouping(); focus.type("S", cell: 0); um.endUndoGrouping()
        um.beginUndoGrouping(); comp.changeTaal(to: .kaharwa); um.endUndoGrouping()

        um.undo()                                       // the taal: replaces every cell object
        XCTAssertEqual(comp.sections[0].lines[0].cells[0].text, "S")
        um.undo()                                       // the typing
        XCTAssertEqual(comp.sections[0].lines[0].cells[0].text, "")
        um.redo()
        XCTAssertEqual(comp.sections[0].lines[0].cells[0].text, "S")
    }

    func testAnAutosaveNeverLandsAfterANewerSave() async throws {
        let ws = workspace()
        let url = try await open("Race", in: ws)
        // Step across the moment the 350 ms autosave fires, saving newer text right behind it.
        for i in 0..<12 {
            ws.composition.raga = "old \(i)"
            try await Task.sleep(for: .milliseconds(345 + i))
            ws.composition.raga = "new \(i)"
            ws.flushEdits()
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(try CompositionStore.loadStrict(from: url).raga, "new \(i)")
        }
        ws.stop()
    }

    func testAPulledFileIsNotOverwrittenByTheEditorsOldText() async throws {
        let ws = workspace()
        let url = try await open("Pulled", in: ws)
        ws.composition.raga = "stale"
        ws.flushEdits()
        try CompositionStore.save(Composition(title: "Pulled", raga: "from the server"), to: url)
        ws.engine.notifyFileChanges([url])
        ws.composition.raga = "typed into the old copy"   // before the reload has finished
        ws.flushEdits()
        XCTAssertEqual(try CompositionStore.loadStrict(from: url).raga, "from the server")
        ws.stop()
    }

    func testAnOlderBackgroundScanNeverReplacesANewerListing() async throws {
        let lib = Library(root: tempDir)
        for i in 0..<40 {
            lib.reloadAsync()
            for _ in 0..<(i % 4) { await Task.yield() }
            let url = try XCTUnwrap(lib.createFile(named: "Song \(i)"))
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertTrue(lib.contains(url), "Song \(i) vanished from the sidebar")
        }
    }

    func testMovingAFileToADifferentlyCasedNameChangesTheName() throws {
        let storage = AccountStorage(account: Account(id: UUID(), email: "x@test.dev", isAdmin: false), base: tempDir)
        let from = storage.libraryRoot.appendingPathComponent("Yaman.pancham")
        try storage.write(Data("{}".utf8), to: from)
        try storage.moveItem(from: from, to: storage.libraryRoot.appendingPathComponent("yaman.pancham"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: storage.libraryRoot.path), ["yaman.pancham"])
    }
}

/// What `EditorFocus` does when a cell edit is committed (the view layer isn't in the test target).
@MainActor
private struct EditorFocusStub {
    let comp: Composition
    init(_ comp: Composition) { self.comp = comp }
    func type(_ text: String, cell: Int) {
        let box = comp.sections[0].lines[0].cells[cell]
        let before = box.text
        box.text = text
        comp.registerCellUndo(section: 0, line: 0, cell: cell, restoring: before)
    }
}
