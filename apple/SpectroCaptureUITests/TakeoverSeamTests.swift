import XCTest

final class TakeoverSeamTests: XCTestCase {
    @MainActor func testVersionOpensFileChoice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-ui-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = XCUIApplication()
        app.launchEnvironment["SPECTRO_TEST_FOLDER"] = root.path
        app.launchEnvironment["SPECTRO_TEST_VERSION"] = "takeover"
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["place.use"].waitForExistence(timeout: 10))
    }
}
