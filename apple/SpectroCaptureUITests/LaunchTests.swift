import AppKit
import Foundation
import XCTest

final class LaunchTests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor private func fixture() throws -> (XCUIApplication, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("spectro-ui-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { @MainActor in
            self.attachFocusLog(folder)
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

    /// Every finding from the whole journey, so one run shows them all.
    @MainActor private var findings: [String] = []

    @MainActor private func audit(_ app: XCUIApplication, _ screen: String) throws {
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            // SwiftUI and AppKit wrap content in unnamed containers (the hosting view, toolbar groups, empty
            // table cells, scroll areas), and macOS adds an empty Touch Bar. VoiceOver passes through
            // them, and the app can't name them. Anything with an identifier, and every control, is reported.
            let containers: [XCUIElement.ElementType] = [.group, .other, .toolbar, .scrollView, .cell, .tableColumn,
                .outline, .touchBar]
            if issue.auditType == .sufficientElementDescription, let element,
               element.identifier.isEmpty, containers.contains(element.elementType) { return true }
            // On macOS 15 the audit also reports the group macOS puts inside the window's zoom button.
            if issue.auditType == .parentChild, let element,
               element.identifier.isEmpty, element.elementType == .group { return true }
            // SwiftUI's Menu offers the standard Press action, which opens it, but the audit doesn't see it.
            // It is a menu button on current macOS and a pop-up button on macOS 15.
            if issue.auditType == .action, let element, [.menuButton, .popUpButton].contains(element.elementType),
               element.identifier == "device.menu" { return true }
            // On macOS 15 the audit says the same menu has no description even when it has a label to read.
            if issue.auditType == .sufficientElementDescription, let element, element.elementType == .popUpButton,
               element.identifier == "device.menu", !element.label.isEmpty { return true }
            var measured = ""
            if issue.auditType == .contrast, let element {
                // Contrast rules leave out controls that are switched off.
                if !element.isEnabled { return true }
                // The audit misjudges some long text. Trust the pixels: text that truly lacks contrast
                // can't contain two shades 4.5:1 apart.
                let ratio = Self.contrast(in: element.screenshot())
                if ratio >= 4.5 { return true }
                // Text under the Dock or past the window's edge can't be measured, only text in full view.
                let window = app.windows.firstMatch.frame, view = Self.unobstructed()
                measured = " measured \(ratio) window \(window) view \(view)"
                if !window.intersection(view).contains(element.frame) {
                    print("Contrast not measurable: '\(element.label)\(element.value ?? "")' \(element.frame)\(measured)")
                    return true
                }
            }
            self.findings.append("[\(screen)] \(issue.compactDescription)\(measured) | \(issue.detailedDescription.prefix(160)) | " +
                (element.map { "type \($0.elementType.rawValue) id '\($0.identifier)' label '\($0.label.prefix(60))' frame \($0.frame)" } ?? "no element"))
            return true
        }
    }

    @MainActor private func assertNoFindings() {
        XCTAssertTrue(findings.isEmpty, "Accessibility findings:\n" + findings.joined(separator: "\n"))
    }

    /// The main screen without its menu bar and Dock, measured from the top left as elements are.
    @MainActor private static func unobstructed() -> CGRect {
        guard let screen = NSScreen.screens.first else { return .infinite }
        let visible = screen.visibleFrame
        return CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
    }

    /// The WCAG contrast ratio between the lightest and darkest pixels.
    @MainActor private static func contrast(in screenshot: XCUIScreenshot) -> Double {
        guard let source = NSBitmapImageRep(data: screenshot.pngRepresentation)?.cgImage,
              let context = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8,
                  bytesPerRow: source.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard let data = context.data else { return 0 }
        let bytes = UnsafeRawBufferPointer(start: data, count: source.width * source.height * 4)
        func linear(_ byte: UInt8) -> Double {
            let value = Double(byte) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        var low = 1.0, high = 0.0
        for pixel in stride(from: 0, to: bytes.count, by: 4) {
            let light = 0.2126 * linear(bytes[pixel]) + 0.7152 * linear(bytes[pixel + 1]) + 0.0722 * linear(bytes[pixel + 2])
            low = min(low, light); high = max(high, light)
        }
        return high < low ? 0 : (high + 0.05) / (low + 0.05)
    }

    @MainActor private func openAndLoad(_ app: XCUIApplication) throws {
        let use = element(app, "place.use")
        XCTAssertTrue(use.waitForExistence(timeout: 20))
        try audit(app, "place")
        use.click()
        let load = element(app, "test.load-list")
        waitEnabled(load)
        try audit(app, "empty file")
        load.click()
        XCTAssertTrue(element(app, "row.SC-001").waitForExistence(timeout: 20))
        try audit(app, "list loaded")
    }

    @MainActor private func waitEnabled(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 20))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
    }

    @MainActor private func expectValue(_ target: XCUIElement, _ expected: String) {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 20), .completed)
    }

    @MainActor private func counterReads(_ app: XCUIApplication, _ expected: String) -> Bool {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: element(app, "counter"))
        return XCTWaiter.wait(for: [matches], timeout: 20) == .completed
    }

    @MainActor private func expectCounter(_ app: XCUIApplication, _ expected: String) {
        XCTAssertTrue(counterReads(app, expected), "The counter never read \(expected)")
    }

    @MainActor private func connect(_ app: XCUIApplication) {
        element(app, "device.menu").click()
        element(app, "device.demo").click()
        XCTAssertTrue(element(app, "simulated").waitForExistence(timeout: 20))
    }

    @MainActor private func scanRow(_ app: XCUIApplication, code: String, next: String?, keyboard: Bool, retake: Bool = false) {
        expectValue(element(app, "current-code"), code)
        for sample in 1...3 {
            expectCounter(app, "sample \(sample) of 3")
            // Starting a session puts the keyboard on the capture area.
            if keyboard {
                app.typeKey(.return, modifierFlags: [])
                if sample == 1, !counterReads(app, "sample 2 of 3") {
                    element(app, "current-code").click()
                    app.typeKey(.return, modifierFlags: [])
                    XCTFail("Return did not scan. After a click in the capture area it " +
                        (counterReads(app, "sample 2 of 3") ? "did, so the area had no focus" : "still did not"))
                    return
                }
            } else { element(app, "scan").click() }
        }
        waitEnabled(element(app, "save"))
        expectValue(element(app, "current-code"), code)
        if retake {
            element(app, "retake.2").click()
            expectCounter(app, "sample 2 of 3")
            app.typeKey(.return, modifierFlags: [])
            waitEnabled(element(app, "save"))
        }
        if keyboard { app.typeKey(.return, modifierFlags: []) }
        else { element(app, "save").click() }
        if let next {
            expectValue(element(app, "current-code"), next)
            Thread.sleep(forTimeInterval: 0.5) // Capture R4.3: the next row rejects presses during lockout.
        }
        else { XCTAssertTrue(element(app, "finished").waitForExistence(timeout: 20)) }
    }

    @MainActor func testQuitReopenResumeAndFinish() throws {
        let (app, folder) = try fixture()
        defer { if app.state != .notRunning { app.terminate() } }
        try openAndLoad(app)
        let version = element(app, "core-version")
        XCTAssertEqual(version.value as? String, "Core 0.1.0")
        connect(app)
        waitEnabled(element(app, "start"))
        element(app, "start").click()
        XCTAssertTrue(element(app, "current-code").waitForExistence(timeout: 20))
        try audit(app, "capturing")
        scanRow(app, code: "SC-001", next: "SC-002", keyboard: true, retake: true)
        scanRow(app, code: "SC-002", next: "SC-003", keyboard: false)
        element(app, "scan").click()
        expectCounter(app, "sample 2 of 3")
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20))
        try assertCleanQuit(in: folder)
        app.launch()
        XCTAssertTrue(element(app, "resume").waitForExistence(timeout: 20))
        XCTAssertFalse(element(app, "place.use").exists)
        for code in ["SC-001", "SC-002"] {
            let matches = app.descendants(matching: .any).matching(identifier: "row.\(code)")
            XCTAssertEqual(matches.count, 1)
            XCTAssertTrue((matches.firstMatch.value as? String)?.lowercased().contains("captured") == true)
        }
        try audit(app, "resume")
        connect(app)
        waitEnabled(element(app, "resume"))
        element(app, "resume").click()
        expectCounter(app, "sample 1 of 3")
        scanRow(app, code: "SC-003", next: nil, keyboard: false)
        try audit(app, "finished")
        assertNoFindings()
    }

    private func assertCleanQuit(in folder: URL) throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".sqlite") }
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [folder.appendingPathComponent(file).path, "SELECT status FROM session ORDER BY id DESC LIMIT 1;"]
        let output = Pipe(); process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "interrupted")
    }

    @MainActor func testLoadingSampleListTwiceIsRefused() throws {
        let (app, _) = try fixture()
        defer { app.terminate() }
        try openAndLoad(app)
        element(app, "test.load-list").click()
        let notice = element(app, "notice")
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        XCTAssertEqual(notice.value as? String, "You already have a collection called that")
        try audit(app, "duplicate refused")
        assertNoFindings()
    }
}
