import XCTest

final class LiveSeamTests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    @MainActor private func wait(_ target: XCUIElement, _ predicate: String) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
    }
    @MainActor private func counter(_ app: XCUIApplication, _ label: String) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element(app, "counter"))
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
    }

    @MainActor func testScanBrowsePauseReviewResumeAndEnd() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-live-ui-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { @MainActor in
            self.attachFocusLog(root)
            try? FileManager.default.removeItem(at: root)
        }
        let app = XCUIApplication()
        app.launchEnvironment["SPECTRO_TEST_FOLDER"] = root.path
        app.launchEnvironment["SPECTRO_TEST_VERSION"] = "liveCollection"
        app.launch(); addTeardownBlock { @MainActor in app.terminate() }
        let use = element(app, "place.use")
        XCTAssertTrue(use.waitForExistence(timeout: 20)); use.click()
        let load = element(app, "test.load-list"); wait(load, "enabled == true"); load.click()
        XCTAssertTrue(element(app, "row.SC-001").waitForExistence(timeout: 20))
        element(app, "device.menu").click(); element(app, "device.demo").click()
        let start = element(app, "start"); wait(start, "enabled == true"); start.click()
        for id in ["mode.capture", "mode.sidebar", "swatch-table", "collections"] {
            XCTAssertTrue(element(app, id).waitForExistence(timeout: 20))
        }
        for sample in 1...3 {
            counter(app, "sample \(sample) of 3")
            element(app, "scan").click()
        }
        let save = element(app, "save"); wait(save, "enabled == true")
        // The final sample's guard is exercised by the model tests; retry until the row advances.
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            if !self.element(app, "recent.1").exists { self.element(app, "save").click() }
            return self.element(app, "recent.1").exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 20), .completed)
        element(app, "row.SC-001").click()
        // One click both selects the row and takes the focus from scanning.
        wait(app.outlines["swatch-table"].outlineRows.element(boundBy: 0), "selected == true")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element(app, "capture-focus-notice").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(element(app, "counter").label, "sample 1 of 3")
        element(app, "recent.1").click()
        app.typeKey(.return, modifierFlags: [])
        counter(app, "sample 2 of 3")
        element(app, "pause").click()
        XCTAssertTrue(element(app, "paused").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "mode.sidebar").exists)
        element(app, "recent.1").click()
        element(app, "capture.resume").click()
        counter(app, "sample 1 of 3")
        element(app, "scan").click(); counter(app, "sample 2 of 3")
        element(app, "skip").click()
        let aside = element(app, "set-aside.toggle"); XCTAssertTrue(aside.waitForExistence(timeout: 10)); aside.click()
        XCTAssertTrue(element(app, "set-aside-list").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "set-aside.scan.2").exists)
        aside.click()
        element(app, "end-session").click()
        XCTAssertTrue(element(app, "end-offer").waitForExistence(timeout: 10))
        element(app, "confirmation.1").click()
        let retry = element(app, "set-aside.scan.2"); XCTAssertTrue(retry.waitForExistence(timeout: 10)); retry.click()
        wait(element(app, "current-code"), "value == 'SC-002'")
        app.typeKey(.return, modifierFlags: []); counter(app, "sample 2 of 3")
        element(app, "end-session").click(); element(app, "confirmation.0").click()
        XCTAssertTrue(element(app, "finished").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "mode.capture").exists); XCTAssertFalse(element(app, "mode.sidebar").exists)
        element(app, "recent.1").click(); element(app, "done").click()
        XCTAssertFalse(element(app, "recents").exists)
        XCTAssertTrue(element(app, "swatch-table").exists)
    }
}
