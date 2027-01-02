import XCTest

final class TakeoverSeamTests: XCTestCase {
    @MainActor func testScanPauseVisitResumeAndEnd() throws {
        continueAfterFailure = false
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-ui-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { @MainActor in
            self.attachFocusLog(root)
            try? FileManager.default.removeItem(at: root)
        }
        let app = XCUIApplication()
        app.launchEnvironment["SPECTRO_TEST_FOLDER"] = root.path
        app.launchEnvironment["SPECTRO_TEST_VERSION"] = "takeover"
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
        func wait(_ id: String) { XCTAssertTrue(element(id).waitForExistence(timeout: 20)) }
        func value(_ id: String, _ value: String) {
            XCTAssertTrue(NSPredicate(format: "value == %@", value).evaluate(with: element(id)) ||
                XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element(id))], timeout: 20) == .completed)
        }
        wait("place.use"); element("place.use").click()
        wait("test.load-list"); element("test.load-list").click(); wait("row.SC-001")
        wait("device.menu"); element("device.menu").click(); element("device.demo").click()
        wait("simulated"); element("start").click(); wait("current-code")
        XCTAssertFalse(element("swatch-table").exists)
        XCTAssertFalse(element("collections").exists)
        XCTAssertFalse(element("device.menu").exists)
        for n in 1...3 {
            app.typeKey(.return, modifierFlags: [])
            value("counter", n == 3 ? "All samples taken" : "\(n) accepted; Waiting for the next scan")
        }
        // The save lockout is part of the interaction being tested; retry until the row advances.
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            if element("current-code").value as? String == "SC-002" { return true }
            app.typeKey(.return, modifierFlags: []); return false
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 20), .completed)
        element("pause").click(); wait("paused")
        element("takeover.show-collection").click(); wait("swatch-table")
        XCTAssertFalse(element("start").exists)
        element("takeover.back").click(); wait("paused")
        element("recent.1").click(); wait("swatch-table")
        element("takeover.back").click(); element("capture.resume").click(); wait("scan")
        XCTAssertFalse(element("swatch-table").exists)
        element("end-session").click(); wait("end-offer")
        element("confirmation.0").click(); wait("finished")
        XCTAssertTrue(element("swatch-table").exists)
        XCTAssertFalse(element("takeover").exists)
        element("recent.1").click(); element("done").click()
        XCTAssertFalse(element("recents").exists)
    }
}
