import XCTest

/// Goes through every mode of the iPhone app against Pancham Dev's own server, and keeps a picture of each screen.
/// `scripts/phone_tests` prepares the account, the songs and the past sessions that it expects.
final class PhoneTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(signedIn: Bool = true) throws {
        let environment = ProcessInfo.processInfo.environment
        let data = try XCTUnwrap(environment["PANCHAM_DATA_DIR"], "run scripts/phone_tests")
        app = XCUIApplication()
        app.launchEnvironment = ["PANCHAM_DATA_DIR": signedIn ? data : data + "/nobody", "PANCHAM_TEST_SINGER": "1"]
        app.launch()
    }

    @MainActor
    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor
    private func tab(_ name: String) {
        let button = app.tabBars.buttons[name]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no \(name) tab")
        button.tap()
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) isn't there", file: file, line: line)
        element.tap()
    }

    /// The question about the microphone, if it comes.
    @MainActor
    private func allowMicrophone() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
    }

    @MainActor
    func testSignIn() throws {
        try launch(signedIn: false)
        XCTAssertTrue(app.buttons["Send me a code"].waitForExistence(timeout: 20))
        let email = app.textFields.firstMatch
        email.tap()
        email.typeText("me@pancham.test")
        picture("sign-in")
        app.buttons["Send me a code"].tap()
        let code = app.textFields["123456"]
        tap(code)
        code.typeText("123456")
        tap(app.buttons["Sign in"])
        XCTAssertTrue(app.tabBars.buttons["Songs"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testTanpura() throws {
        try launch()
        tab("Tanpura")
        tap(app.buttons["Alone"])
        tap(app.buttons["Play"])
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        sleep(2)
        picture("tanpura")
        tap(app.buttons["With teentaal"])
        sleep(4)
        picture("teentaal")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tempo'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Faster"].waitForExistence(timeout: 5))
        sleep(1)
        picture("sound")
        app.buttons["Faster"].tap()
        XCTAssertTrue(app.staticTexts["85 BPM"].waitForExistence(timeout: 5))
        app.swipeDown(velocity: .fast)
        tap(app.buttons["With my voice"])
        allowMicrophone()
        sleep(2)
        picture("voice")
    }

    @MainActor
    func testRiyaz() throws {
        try launch()
        tab("Riyaz")
        XCTAssertTrue(app.staticTexts["Riyaz"].waitForExistence(timeout: 10))
        picture("riyaz")
        app.buttons["Your practice"].tap()
        XCTAssertTrue(app.staticTexts["Over time"].waitForExistence(timeout: 10))
        picture("practice")
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.buttons["Play"])
        allowMicrophone()
        XCTAssertTrue(app.staticTexts["Alankar 1 of 12"].waitForExistence(timeout: 10))
        sleep(24)
        picture("singing")
        sleep(14)
        picture("singing-later")
        tap(app.buttons["Finish"])
        XCTAssertTrue(app.navigationBars["How it went"].waitForExistence(timeout: 60))
        sleep(1)
        picture("breakdown")
        app.swipeUp()
        picture("breakdown-below")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testLongPhrasesAndAakar() throws {
        try launch()
        tab("Riyaz")
        let seventh = app.buttons.matching(NSPredicate(format: "label CONTAINS 'three times'")).firstMatch
        tap(seventh)
        tap(app.buttons["Play"])
        allowMicrophone()
        sleep(18)
        picture("long-phrase")
        XCTAssertTrue(app.staticTexts["Alankar 7 of 12"].exists)
    }

    @MainActor
    func testSongs() throws {
        try launch()
        tab("Songs")
        let song = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sakhi' OR label CONTAINS 'सखी'")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 30), "the sample songs never came")
        picture("songs")
        song.tap()
        tap(app.buttons["Play"])
        sleep(6)
        picture("song-playing")
        tap(app.buttons["Pause"])
        app.navigationBars.buttons.firstMatch.tap()

        // A new song, written from the keys
        tap(app.buttons["Add"])
        tap(app.buttons["New song"])
        let name = app.alerts.textFields.firstMatch
        tap(name)
        name.typeText("Phone song")
        app.alerts.buttons["Save"].tap()
        for swara in ["S", "R", "g", "M'"] {
            tap(app.buttons[swara])
            app.buttons["Next matra"].tap()
        }
        app.buttons["Taar"].tap()
        tap(app.buttons["^S"])
        picture("writing")
        app.buttons["Words"].tap()
        let words = app.textFields.firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.typeText("sa khi ri")
        sleep(1)
        picture("words")
        XCTAssertEqual(words.value as? String, "ri")
        words.typeText("ya")
        app.buttons["Undo"].tap()
        XCTAssertNotEqual(words.value as? String, "riya", "Undo left what was just typed")
        words.typeText("ri")
        app.buttons["Matra before"].tap()
        XCTAssertEqual(words.value as? String, "khi")
        app.buttons["Matra before"].tap()
        XCTAssertEqual(words.value as? String, "sa")
        tap(app.buttons["Song details"])
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 5))
        sleep(1)
        picture("details")
        app.navigationBars["Details"].buttons["Done"].tap()
        tap(app.navigationBars.buttons["Done"])
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))
        picture("written")
    }

    /// Runs apart from the others, once the script has turned the simulator dark.
    @MainActor
    func testNight() throws {
        try launch()
        tab("Riyaz")
        XCTAssertTrue(app.staticTexts["Riyaz"].waitForExistence(timeout: 10))
        picture("riyaz-night")
        tab("Songs")
        let song = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sakhi' OR label CONTAINS 'सखी'")).firstMatch
        tap(song)
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
        picture("song-night")
    }
}
