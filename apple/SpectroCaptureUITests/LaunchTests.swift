import XCTest

final class LaunchTests: XCTestCase {
    @MainActor
    func testLaunchShowsWindowAndLinkedCoreVersion() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.windows["SpectroCapture"].waitForExistence(timeout: 10))
        let version = app.staticTexts["core-version"]
        XCTAssertTrue(version.waitForExistence(timeout: 10))
        // AppKit exposes static text through the value; its label is empty.
        XCTAssertEqual(version.value as? String, "Core 0.1.0")
        app.terminate()
    }
}
