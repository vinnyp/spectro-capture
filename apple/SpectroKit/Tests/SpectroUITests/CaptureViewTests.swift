import AppKit
import SwiftUI
import Testing
import SpectroCore
import SystemSeamsTesting
@testable import SpectroUI

@MainActor final class ViewEngine: CaptureEngineCalling {
    var presses = 0
    func createFile(path: String, lock: String) throws {}
    func openFile(path: String, lock: String) throws {}
    func connect(device: String, initiator: Initiator) throws {}
    func disconnect() throws {}
    func startCapture(collection: Int64, facts: ShellFacts) throws {}
    func trigger() throws { presses += 1 }
    func loadCollection(id: Int64) throws {}
    func createCollection(name: String, rows: [NewItem]) throws {}
    func systemWillSleep() throws {}
    func prepareToQuit() throws {}
}

@MainActor final class ViewFixture {
    let engine = ViewEngine()
    let model: CaptureModel
    let suite = "CaptureViewTests.\(UUID())"
    init() {
        model = CaptureModel(engine: engine,
            facts: FixedMachineFacts(freeBytes: 2_000_000_000, outputMuted: false),
            cues: RecordingCuePlayer(), announcements: RecordingAnnouncer(),
            home: URL(fileURLWithPath: "/tmp/synthetic-home"),
            support: URL(fileURLWithPath: "/tmp/synthetic-support"), defaults: UserDefaults(suiteName: suite)!)
    }
    func ready(count: Int = 12, resume: Bool = false) {
        model.consume(.fileReady(path: "/tmp/synthetic.sqlite", collections: [
            CollectionSummary(id: 1, name: "Studio samples", total: Int64(count), captured: 1, resumeAvailable: resume)
        ]))
        model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 1, name: "Studio samples",
            samplesPerRow: 3, scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: 2),
            rows: (1...count).map { index in LoadedRow(id: Int64(index), position: Int64(index),
                code: "B-\(String(format: "%03d", index))", name: "Synthetic swatch \(index)",
                state: index == 1 ? .captured : .pending, color: index == 1 ? Self.color : nil) }, resumeAvailable: resume))
    }
    static let color = RowColor(l: 55, a: 84, b: 66, c: 106.8, h: 38.2, xyz: [60, 30, 5], outsideSrgb: true)
    func capturing() {
        model.connectDemo()
        model.consume(.connected(connection: 1, state: DeviceState(identity: DeviceIdentity(kind: .simulated,
            model: "Demo Device", serial: "DEMO-0001", firmware: nil), batteryPercent: 100, calibration: .notDue, modes: [.m0])))
        model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 2, samplesNeeded: 3))
    }
    func cleanup() { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
}

@MainActor final class ViewWindow {
    let window: NSWindow
    let host: NSHostingView<AnyView>
    init<V: View>(_ view: V) {
        _ = NSApplication.shared
        // SwiftUI builds its in-process AX tree only after an accessibility client opts in.
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 1100, height: 760),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: AnyView(view))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle()
    }
    func settle() {
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
    func settleAsync() async {
        settle()
        try? await Task.sleep(for: .milliseconds(20))
        settle()
    }
    func close() { window.close() }
    func key(repeatEvent: Bool = false) async throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: repeatEvent, keyCode: 36))
        window.sendEvent(event); await settleAsync()
    }
    func press(_ id: String) throws {
        let control = try #require(find(id))
        let action = NSSelectorFromString("accessibilityPerformPress")
        try #require(control.responds(to: action))
        // SwiftUI AX nodes implement the action without declaring NSAccessibilityProtocol.
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        let performPress = unsafeBitCast(control.method(for: action), to: Press.self)
        #expect(performPress(control, action))
    }
    var elements: [NSObject] {
        func children(_ object: NSObject, depth: Int) -> [NSObject] {
            guard depth < 25 else { return [] }
            let selector = NSSelectorFromString("accessibilityChildren")
            guard object.responds(to: selector), let values = object.perform(selector)?.takeUnretainedValue() as? [NSObject] else { return [] }
            return values.flatMap { [$0] + children($0, depth: depth + 1) }
        }
        return views(NSView.self).flatMap { [$0] + children($0, depth: 0) }
    }
    func text(_ object: NSObject, _ attribute: String) -> String? {
        let selector = NSSelectorFromString(attribute)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue() as? String
    }
    func find(_ id: String) -> NSObject? { elements.first { text($0, "accessibilityIdentifier") == id } }
    var labels: [String] { elements.compactMap { text($0, "accessibilityLabel") } }
    func views<T: NSView>(_ type: T.Type) -> [T] {
        @MainActor func all(_ view: NSView) -> [T] { ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(host)
    }
}

@Suite(.serialized) @MainActor struct CaptureViewTests {
    @Test func returnIsScopedAndNeverRepeats() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync()
        fixture.capturing(); await host.settleAsync()
        #expect(fixture.model.shortcuts == [CaptureShortcut(key: "Return", requiresCaptureFocus: true)])
        try await host.key(); #expect(fixture.engine.presses == 1)
        try await host.key(repeatEvent: true); #expect(fixture.engine.presses == 1)
        try await host.key(); #expect(fixture.engine.presses == 2)
        let table = try #require(host.views(NSTableView.self).first)
        host.window.makeFirstResponder(table); await host.settleAsync()
        try await host.key(); #expect(fixture.engine.presses == 2)
        // A native list's outline/table responder owns sidebar keyboard events.
        let tables = host.views(NSTableView.self)
        let sidebar = try #require(tables.first { $0 !== table } ?? host.views(NSOutlineView.self).first)
        host.window.makeFirstResponder(sidebar); await host.settleAsync()
        try await host.key(); #expect(fixture.engine.presses == 2)
        try host.press("scan"); await host.settleAsync()
        #expect(fixture.engine.presses == 3)
        try await host.key(); #expect(fixture.engine.presses == 4)
    }

    @Test func chipsAndMarksAreHonest() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync()
        #expect(host.labels.contains("outside sRGB"))
        #expect(host.labels.contains("no current value"))
        #expect(host.find("row.B-001") != nil)
        #expect(host.find("row.B-002") != nil)
    }

    @Test func simulatedSurvivesEverySessionState() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync()
        fixture.capturing(); await host.settleAsync()
        for event: EngineEvent in [.triggerAccepted(connection: 1, operation: 1), .savingRow(row: 2),
            .halted(cause: .disconnected), .captureComplete(collection: 1, captured: 12, elapsedMs: 4000, chainCaptured: 11)] {
            fixture.model.consume(event); await host.settleAsync()
            #expect(host.find("simulated") != nil)
        }
    }

    @Test func refusalsReplaceTheWholeSurface() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync()
        let reasons: [FileReason] = [.missing, .notOurs, .newerFormat, .damaged, .noPermission, .noRoom,
            .secondCopyRunning, .lockUnavailable, .logFromAnotherFile, .nameTaken, .placeGone, .busy, .other]
        for reason in reasons {
            fixture.model.consume(.fileRefused(path: "/tmp/synthetic.sqlite", reason: reason)); await host.settleAsync()
            #expect(host.find("notice") != nil)
            #expect(host.find("scan") == nil)
            #expect(host.find("swatch-table") == nil)
            #expect(host.find("collections") == nil)
        }
        for reason in reasons {
            fixture.model.consume(.createRefused(reason: reason)); await host.settleAsync()
            #expect(host.find("notice") != nil); #expect(host.find("scan") == nil)
        }
    }

    @Test func noDeviceDisablesStartAndResume() async throws {
        for resume in [false, true] {
            let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(resume: resume)
            let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
            await host.settleAsync()
            let button = try #require(host.find(resume ? "resume" : "start"))
            #expect(button.value(forKey: "accessibilityEnabled") as? Bool == false)
            #expect(host.elements.contains { host.text($0, "accessibilityValue") == Copy.deviceE35.headline })
        }
    }
}

#if DEBUG
@MainActor @Test func renderCaptureGalleryWhenRequested() async throws {
    guard let directory = ProcessInfo.processInfo.environment["CAPTURE_GALLERY_DIR"] else { return }
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    for scenario in CapturePreviewScenario.allCases {
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let host = ViewWindow(CapturePreviewGallery(scenario).environment(\.colorScheme, scheme))
            defer { host.close() }
            await host.settleAsync()
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2200, pixelsHigh: 1520,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = NSSize(width: 1100, height: 760)
            host.host.cacheDisplay(in: host.host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(scenario.rawValue)-\(name).png"))
        }
    }
}
#endif

extension CaptureViewTests {
    @Test func tableBuildsOnlyVisibleRowsAndKeepsSavedRowIdentity() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(count: 5000)
        var built = Set<Int64>()
        let host = ViewWindow(CaptureSwatchTable(rows: fixture.model.rows, currentRowID: 2,
            display: nil, rowBuilt: { built.insert($0) }))
        defer { host.close() }
        await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first)
        #expect(table.numberOfRows == 5000)
        #expect(table.rect(ofRow: 0).height == 28)
        #expect(!built.isEmpty)
        #expect(built.count < 100, "Built \(built.count) rows before scrolling")
        let first = fixture.model.rows[1], distant = fixture.model.rows[4999]
        fixture.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: 0.2, nextRow: 3))
        await host.settleAsync()
        #expect(fixture.model.rows[1] === first)
        #expect(fixture.model.rows[4999] === distant)
        #expect(built.count < 100)
    }
}

extension CaptureViewTests {
    @Test func advancingKeepsCurrentRowVisible() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(count: 5000)
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync()
        fixture.capturing(); await host.settleAsync()
        fixture.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 4500))
        await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        let visible = table.rows(in: table.visibleRect)
        #expect(visible.location <= 4499 && visible.location + visible.length > 4499)
    }
}

extension CaptureViewTests {
    @Test func folderAndFileChoicesUseTheOwningWindow() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }
        var requests: [(NSWindow, Bool)] = []
        let host = ViewWindow(CaptureRootView(model: fixture.model, chooseURL: { window, folder, completion in
            requests.append((window, folder)); completion(nil)
        }))
        defer { host.close() }
        await host.settleAsync()
        try host.press("place.other"); await host.settleAsync()
        #expect(requests.count == 1)
        #expect(requests.first?.0 === host.window)
        #expect(requests.first?.1 == true)
        fixture.model.consume(.fileRefused(path: "/tmp/synthetic.sqlite", reason: .newerFormat)); await host.settleAsync()
        try host.press("file.other"); await host.settleAsync()
        #expect(requests.count == 2)
        #expect(requests.last?.0 === host.window)
        #expect(requests.last?.1 == false)
    }
}

extension CaptureViewTests {
    @Test func aRefusalWhileReadyStillLeavesAWayToStart() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        fixture.model.consume(.collectionRefused(reason: .duplicateName)); await host.settleAsync()
        #expect(host.find("notice") != nil)
        #expect(host.find("start") != nil)
    }

    @Test func aFinishedCollectionIsNotOfferedForScanningAgain() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(count: 2)
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync()
        fixture.capturing()
        fixture.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: nil))
        fixture.model.consume(.captureComplete(collection: 1, captured: 2, elapsedMs: 4000, chainCaptured: 1))
        await host.settleAsync()
        #expect(host.find("finished") != nil)
        fixture.model.closeFinished(); await host.settleAsync()
        #expect(fixture.model.state == .ready)
        #expect(host.find("finished") == nil)
        #expect(host.find("start") == nil)
        #expect(fixture.model.nothingToScan == Copy.finishedHeadline("Studio samples"))
    }

    @Test func aLowBatteryIsNotCalledTooLowToStart() {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        fixture.model.consume(.preflightReport(report: PreflightReport(battery: .warn, calibration: .pass,
            authorization: .notApplicableSimulated, storage: .warn, mutedAudio: false)))
        #expect(fixture.model.readinessNotices.map(\.headline) == [TemporaryCopy.batteryLow, TemporaryCopy.storageLow])
        #expect(fixture.model.state == .ready)
    }

    @Test func choosingAnotherPlaceForgetsOnlyTheRememberedPath() throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let defaults = try #require(UserDefaults(suiteName: fixture.suite))
        #expect(defaults.string(forKey: CaptureModel.rememberedPathKey) != nil)
        fixture.model.chooseAnotherPlace()
        #expect(fixture.model.state == .choosingPlace)
        #expect(defaults.string(forKey: CaptureModel.rememberedPathKey) == nil)
        fixture.model.choosePlace(URL(fileURLWithPath: "/tmp"))
        #expect(fixture.model.state == .opening)
    }
}
