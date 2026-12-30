import Foundation
import XCTest

final class LaunchTests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor private func fixture() throws -> (XCUIApplication, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("spectro-ui-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: "org.spectrocapture.testhost." + folder.lastPathComponent)
            try? FileManager.default.removeItem(at: folder)
        }
        let app = XCUIApplication()
        app.launchEnvironment["SPECTRO_TEST_FOLDER"] = folder.path
        app.launch()
        return (app, folder)
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func audit(_ app: XCUIApplication) throws {
        var findings: [String] = []
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            // SwiftUI and AppKit wrap content in unnamed containers (the hosting view, toolbar groups, empty
            // table cells, scroll areas). VoiceOver passes through them, and the app can't name them. Anything
            // with an identifier, and every control, is still reported.
            let containers: [XCUIElement.ElementType] = [.group, .other, .toolbar, .scrollView, .cell, .tableColumn, .outline]
            if issue.auditType == .sufficientElementDescription, let element,
               element.identifier.isEmpty, containers.contains(element.elementType) { return true }
            findings.append("\(issue.compactDescription) | \(issue.detailedDescription) | " +
                (element.map { "type \($0.elementType.rawValue) id '\($0.identifier)' label '\($0.label)' frame \($0.frame)" } ?? "no element"))
            return true
        }
        XCTAssertTrue(findings.isEmpty, "Accessibility findings:\n" + findings.joined(separator: "\n"))
    }

    @MainActor private func openAndLoad(_ app: XCUIApplication) throws {
        let use = element(app, "place.use")
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        try audit(app)
        use.click()
        let load = element(app, "test.load-list")
        waitEnabled(load)
        try audit(app)
        load.click()
        XCTAssertTrue(element(app, "row.SC-001").waitForExistence(timeout: 5))
        try audit(app)
    }

    @MainActor private func waitEnabled(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
    }

    @MainActor private func expectValue(_ target: XCUIElement, _ expected: String) {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 5), .completed)
    }

    @MainActor private func expectCounter(_ app: XCUIApplication, _ expected: String) {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: element(app, "counter"))
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 5), .completed)
    }

    @MainActor private func connect(_ app: XCUIApplication) {
        element(app, "device.menu").click()
        element(app, "device.demo").click()
        XCTAssertTrue(element(app, "simulated").waitForExistence(timeout: 5))
    }

    @MainActor private func scanRow(_ app: XCUIApplication, code: String, next: String?, keyboard: Bool) {
        expectValue(element(app, "current-code"), code)
        for sample in 1...3 {
            expectCounter(app, "sample \(sample) of 3")
            // Starting a session puts the keyboard on the capture area.
            if keyboard { app.typeKey(.return, modifierFlags: []) } else { element(app, "scan").click() }
        }
        if let next { expectValue(element(app, "current-code"), next) }
        else { XCTAssertTrue(element(app, "finished").waitForExistence(timeout: 5)) }
    }

    @MainActor func testQuitReopenResumeAndFinish() throws {
        let (app, _) = try fixture()
        defer { if app.state != .notRunning { app.terminate() } }
        try openAndLoad(app)
        let version = element(app, "core-version")
        XCTAssertEqual(version.value as? String, "Core 0.1.0")
        connect(app)
        waitEnabled(element(app, "start"))
        element(app, "start").click()
        XCTAssertTrue(element(app, "current-code").waitForExistence(timeout: 5))
        try audit(app)
        scanRow(app, code: "SC-001", next: "SC-002", keyboard: true)
        scanRow(app, code: "SC-002", next: "SC-003", keyboard: false)
        element(app, "scan").click()
        expectCounter(app, "sample 2 of 3")
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        app.launch()
        XCTAssertTrue(element(app, "resume").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "place.use").exists)
        for code in ["SC-001", "SC-002"] {
            let matches = app.descendants(matching: .any).matching(identifier: "row.\(code)")
            XCTAssertEqual(matches.count, 1)
            XCTAssertTrue((matches.firstMatch.value as? String)?.lowercased().contains("captured") == true)
        }
        try audit(app)
        connect(app)
        waitEnabled(element(app, "resume"))
        element(app, "resume").click()
        expectCounter(app, "sample 1 of 3")
        scanRow(app, code: "SC-003", next: nil, keyboard: false)
        try audit(app)
    }

    @MainActor func testLoadingSampleListTwiceIsRefused() throws {
        let (app, _) = try fixture()
        defer { app.terminate() }
        try openAndLoad(app)
        element(app, "test.load-list").click()
        let notice = element(app, "notice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertEqual(notice.value as? String, "You already have a collection called that")
        try audit(app)
    }
}
