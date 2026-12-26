import XCTest

/// The tests are a debug build, so they see what Pancham Dev sees.
final class EditionTests: XCTestCase {
    func testPanchamDevKeepsToItsOwnServerAndFolder() {
        let config = ServerConfig.load(environment: [:], bundle: Bundle(for: Self.self))
        XCTAssertEqual(config.authURL.host, "127.0.0.1")
        XCTAssertEqual(config.restURL.host, "127.0.0.1")
        XCTAssertNil(config.accessClientID)
        XCTAssertNil(config.accessClientSecret)
        XCTAssertEqual(AuthSession.defaultDirectory(environment: [:]).lastPathComponent, "Pancham Dev")
    }
}
