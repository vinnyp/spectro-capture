import AppKit
import CoreGraphics
import SwiftUI
import Testing
import SpectroCore
import SystemSeamsTesting
@testable import SpectroUI

@MainActor final class ViewEngine: CaptureEngineCalling {
    var presses = 0
    var calls: [String] = []
    var commands: [CaptureCommand] = []
    var commandNumbers: [UInt64] = []
    var record: ((UInt64, [Interaction]) throws -> Void)?
    func createFile(path: String, lock: String) throws { calls.append("create:\(path)") }
    func openFile(path: String, lock: String) throws { calls.append("open:\(path)") }
    func connect(device: String, initiator: Initiator) throws { calls.append("connect:\(device)") }
    func recordInteractions(number: UInt64, entries: [Interaction]) throws {
        guard let record else { throw EngineError.Fatal }
        try record(number, entries)
    }
    func disconnect() throws {}
    func startCapture(collection: Int64, facts: ShellFacts) throws { calls.append("start:\(collection)") }
    func command(number: UInt64, command: CaptureCommand) throws {
        commands.append(command); commandNumbers.append(number)
        switch command {
        case let .save(row): calls.append("save:\(row)")
        case let .retake(row, index): calls.append("retake:\(row):\(index)")
        case .trigger: presses += 1
        default: break
        }
    }
    func loadCollection(id: Int64) throws { calls.append("load:\(id)") }
    func createCollection(name: String, rows: [NewItem]) throws {}
    func systemWillSleep() throws {}
    func prepareToQuit() throws {}
}

@MainActor final class ViewTime { var now = ContinuousClock.now }

@MainActor final class ViewFixture {
    let time = ViewTime()
    let engine = ViewEngine()
    let cues = RecordingCuePlayer()
    let announcements = RecordingAnnouncer()
    let model: CaptureModel
    let suite = "CaptureViewTests.\(UUID())"
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-view-\(UUID())")
    init() {
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        model = CaptureModel(engine: engine,
            facts: FixedMachineFacts(freeBytes: 2_000_000_000, outputMuted: false),
            cues: cues, announcements: announcements,
            home: root, support: root, defaults: UserDefaults(suiteName: suite)!, now: { [time] in time.now })
    }
    func ready(count: Int = 12, resume: Bool = false) {
        model.consume(.fileReady(path: "/tmp/synthetic.sqlite", collections: [
            CollectionSummary(id: 1, name: "Studio samples", total: Int64(count), captured: 1, resumeAvailable: resume)
        ]))
        model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 1, name: "Studio samples",
            samplesPerRow: 3, scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: 2),
            rows: (1...count).map { index in LoadedRow(id: Int64(index), position: Int64(index),
                code: "B-\(String(format: "%03d", index))", name: "Synthetic swatch \(index)",
                state: index == 1 ? .captured : .pending, settled: false, color: index == 1 ? Self.color : nil) }, resumeAvailable: resume))
    }
    static let color = RowColor(l: 55, a: 84, b: 66, c: 106.8, h: 38.2, xyz: [60, 30, 5], outsideSrgb: true)
    func capturing() {
        model.connectDemo()
        model.consume(.connected(connection: 1, state: DeviceState(identity: DeviceIdentity(kind: .simulated,
            model: "Demo Device", serial: "DEMO-0001", firmware: nil), batteryPercent: 100, calibration: .notDue, modes: [.m0])))
        model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 2, samplesNeeded: 3))
    }
    func cleanup() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor final class ViewWindow {
    let window: NSWindow
    let host: NSHostingView<AnyView>
    private let keyWindow: Bool
    init<V: View>(_ view: V, width: CGFloat = 1100, height: CGFloat = 760, keyWindow: Bool = false) {
        self.keyWindow = keyWindow
        _ = NSApplication.shared
        // SwiftUI builds its in-process AX tree only after an accessibility client opts in.
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: width, height: height),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: AnyView(view))
        window.contentView = host
        if keyWindow { window.makeKeyAndOrderFront(nil) } else { window.orderFront(nil) }
        settle()
    }
    func settle() {
        for _ in 0..<2 {
            host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        }
    }
    func settleAsync() async {
        settle()
        // Give engine events a turn without nesting the main run loop.
        try? await Task.sleep(for: .milliseconds(20))
        settle()
    }
    func close() { window.close() }
    func key(_ characters: String = "\r", code: UInt16 = 36, repeatEvent: Bool = false, modifiers: NSEvent.ModifierFlags = []) async throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: repeatEvent, keyCode: code))
        // Another test may have taken the key window since; nothing suspends between these two lines.
        if keyWindow { window.makeKeyAndOrderFront(nil) }
        NSApplication.shared.sendEvent(event); await settleAsync()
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
    func descendants(_ object: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 25 else { return [] }
        let selector = NSSelectorFromString("accessibilityChildren")
        guard object.responds(to: selector), let values = object.perform(selector)?.takeUnretainedValue() as? [NSObject] else { return [] }
        return values.flatMap { [$0] + descendants($0, depth: depth + 1) }
    }
    var elements: [NSObject] { views(NSView.self).flatMap { [$0] + descendants($0) } }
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

@MainActor struct CaptureViewTests {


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
            try expectNotice(fixture.model, in: host)
            #expect(host.find("scan") == nil)
            #expect(host.find("swatch-table") == nil)
            #expect(host.find("collections") == nil)
        }
        for reason in reasons {
            fixture.model.consume(.createRefused(reason: reason)); await host.settleAsync()
            try expectNotice(fixture.model, in: host); #expect(host.find("scan") == nil)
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

@MainActor struct CaptureTableRenderingTests {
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

@MainActor struct CaptureFollowingViewTests {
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

@MainActor struct CaptureFilePickerViewTests {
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

@MainActor struct CaptureOfferViewTests {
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
        try host.press("done"); await host.settleAsync()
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

@MainActor private func expectNotice(_ model: CaptureModel, in host: ViewWindow) throws {
    let message = try #require(model.notice)
    let parts = message.body.isEmpty ? message.headline.components(separatedBy: ". ") : [message.headline, message.body]
    let headline = try #require(parts.first)
    let notice = try #require(host.find("notice"))
    #expect(host.text(notice, "accessibilityValue") == headline)
    let body = parts.dropFirst().joined(separator: ". ")
    if !body.isEmpty {
        #expect(host.elements.contains { host.text($0, "accessibilityValue") == body || host.text($0, "accessibilityLabel") == body })
    }
}

@MainActor struct CaptureNoticeRenderingTests {
    @Test func capturedAndPendingCellsExposeTheirOwnContent() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(CaptureRootView(model: fixture.model, displayGamut: { nil })); defer { host.close() }
        await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        func cell(_ row: Int, _ column: Int) throws -> [String] {
            let view = try #require(table.view(atColumn: column, row: row, makeIfNecessary: true))
            return ([view] + host.descendants(view)).flatMap { object in
                [host.text(object, "accessibilityLabel"), host.text(object, "accessibilityValue")].compactMap { $0 }
            }
        }
        #expect(try cell(0, 0).contains("Measured colour"))
        #expect(try cell(0, 0).contains("outside sRGB"))
        #expect(try cell(0, 0).contains("can't show on this screen"))
        #expect(try cell(0, 0).contains("simulated reading"))
        #expect(try cell(0, 3).contains("captured"))
        for (column, expected) in [(4, "55.0"), (5, "106.8"), (6, "38.2")] {
            #expect(try cell(0, column).contains(expected))
            #expect(try cell(1, column).allSatisfy { $0.isEmpty })
        }
        #expect(try cell(1, 0).contains("no current value"))
        #expect(try !cell(1, 0).contains("Measured colour"))
        #expect(try cell(1, 3).contains("pending"))
    }

    @Test func rootUsesInjectedDisplayGamut() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        // D50 XYZ for linear P3 RGB (0.8, 0.01, 0.1).
        let xyz = [42.572, 20.554, 7.799]
        fixture.model.consume(.rowSaved(row: 1, color: RowColor(l: 52.4579, a: 85.6575, b: 26.9188, c: 89.7877, h: 17.4459,
            xyz: xyz, outsideSrgb: true), spread: nil, nextRow: 2))
        let p3 = try #require(DisplayGamut(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)))
        #expect(!fixture.model.rows[0].marks(display: p3).contains(.cannot_show), "P3: \(p3)")
        // An sRGB display has no gamut of its own: the core falls back to sRGB.
        let srgb = DisplayGamut(colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        for (display, marked) in [(srgb, true), (Optional(p3), false)] {
            let host = ViewWindow(CaptureRootView(model: fixture.model, displayGamut: { display }))
            defer { host.close() }
            await host.settleAsync()
            let row = try #require(host.find("row.B-001"))
            #expect(host.text(row, "accessibilityLabel")?.contains("can't show") == marked)
        }
    }



    @Test func haltAndFatalNoticesKeepTheirTextAndRemoveScan() async throws {
        let causes: [HaltCause] = [.disconnected, .save, .fileMoved, .fileChanged, .invalidMeasurement,
            .deviceNotResponding, .device(error: .UnrecognizedDeviceError)]
        let saves: [[EngineEvent]] = [SaveCause.locked, .noRoom, .noPermission, .io, .fileMoved, .other].flatMap { cause in
            [SaveOutcome.notSaved, .unknown, .inTheMovedFile].map { outcome in
                [.saveRefused(row: 2, cause: cause, outcome: outcome), .halted(cause: .save)]
            }
        }
        let sequences: [[EngineEvent]] = causes.map { [.halted(cause: $0)] } + saves + [[.fatal]]
        let host = ViewWindow(EmptyView()); defer { host.close() }
        for events in sequences {
            let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(); fixture.capturing()
            for event in events { fixture.model.consume(event) }
            host.host.rootView = AnyView(CaptureRootView(model: fixture.model).id(UUID()))
            await host.settleAsync()
            try expectNotice(fixture.model, in: host)
            #expect(host.find("scan") == nil)
        }
    }

    @Test func demoSignRemainsInReadyBlockedAndTerminalStates() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        fixture.model.connectDemo()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync(); #expect(host.find("simulated") != nil)
        fixture.model.consume(.preflightReport(report: PreflightReport(battery: .block, calibration: .pass,
            authorization: .notApplicableSimulated, storage: .pass, mutedAudio: false)))
        await host.settleAsync(); #expect(host.find("simulated") != nil)
        fixture.capturing(); await host.settleAsync(); #expect(host.find("simulated") != nil)
        fixture.model.requestQuit { _ in }; await host.settleAsync(); #expect(host.find("simulated") != nil)
        fixture.model.consume(.fatal); await host.settleAsync(); #expect(host.find("simulated") != nil)
    }

    @Test func advisoriesAreRenderedAndSavingKeepsTheCurrentRow() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(); fixture.capturing()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        fixture.model.consume(.preflightReport(report: PreflightReport(battery: .warn, calibration: .pass,
            authorization: .notApplicableSimulated, storage: .warn, mutedAudio: true)))
        await host.settleAsync()
        for message in fixture.model.readinessNotices {
            #expect(host.elements.contains { host.text($0, "accessibilityValue") == message.headline || host.text($0, "accessibilityLabel") == message.headline })
        }
        #expect(fixture.model.readinessNotices.count == 3)
        fixture.model.consume(.savingRow(row: 2)); await host.settleAsync()
        #expect(host.text(try #require(host.find("current-code")), "accessibilityValue") == "B-002")
        let counter = try #require(host.find("counter"))
        #expect(host.text(counter, "accessibilityValue") == "0 accepted; Saving")
        fixture.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3)); await host.settleAsync()
        #expect(host.text(try #require(host.find("current-code")), "accessibilityValue") == "B-003")
    }
}

@MainActor struct CaptureActionViewTests {
    @Test func startResumeAndCheckAgainButtonsCallTheEngine() async throws {
        for resume in [false, true] {
            let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(resume: resume)
            fixture.model.connectDemo()
            fixture.model.consume(.connected(connection: 1, state: DeviceState(identity: DeviceIdentity(kind: .simulated,
                model: "Demo Device", serial: "DEMO-0001", firmware: nil), batteryPercent: 100, calibration: .notDue, modes: [.m0])))
            let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
            await host.settleAsync()
            try host.press(resume ? "resume" : "start"); await host.settleAsync()
            #expect(fixture.engine.calls.filter { $0 == "start:1" }.count == 1)
            fixture.model.consume(.preflightReport(report: PreflightReport(battery: .block, calibration: .pass,
                authorization: .notApplicableSimulated, storage: .pass, mutedAudio: false)))
            fixture.model.consume(.captureRefused(reason: .preflightBlocked)); await host.settleAsync()
            try host.press("check-again"); await host.settleAsync()
            #expect(fixture.engine.calls.filter { $0 == "start:1" }.count == 2)
        }
    }

    @Test func fileButtonsAndPickerCallTheEngine() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }
        let host = ViewWindow(CaptureRootView(model: fixture.model, chooseURL: { _, folder, completion in
            #expect(folder); completion(fixture.root)
        })); defer { host.close() }
        await host.settleAsync()
        try host.press("place.use"); await host.settleAsync()
        #expect(fixture.engine.calls.last == "create:\(fixture.model.suggestedPath.path)")
        fixture.model.consume(.createRefused(reason: .nameTaken)); await host.settleAsync()
        try host.press("file.openThat"); await host.settleAsync()
        #expect(fixture.engine.calls.last == "open:\(fixture.model.suggestedPath.path)")
        let missing = fixture.root.appendingPathComponent("missing.sqlite").path
        fixture.model.consume(.fileRefused(path: missing, reason: .missing)); await host.settleAsync()
        let before = fixture.engine.calls.count
        try host.press("file.retry"); await host.settleAsync()
        #expect(fixture.engine.calls.count == before + 1)
        #expect(fixture.engine.calls.last == "open:\(missing)")
        fixture.model.consume(.fileRefused(path: missing, reason: .missing)); await host.settleAsync()
        try host.press("place.other"); await host.settleAsync()
        #expect(fixture.engine.calls.last == "create:\(fixture.root.appendingPathComponent("SpectroCapture.sqlite").path)")
    }

    @Test func newSidebarCollectionIsSelectableAndOthersWaitForAnAnswer() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        fixture.model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 2, name: "New synthetic collection",
            samplesPerRow: 3, scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: nil),
            rows: [], resumeAvailable: false))
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        await host.settleAsync()
        let created = try #require(host.find("collection.2"))
        #expect(([created] + host.descendants(created)).contains {
            host.text($0, "accessibilityValue") == "New synthetic collection" ||
                host.text($0, "accessibilityLabel")?.contains("New synthetic collection") == true
        })
        let before = fixture.engine.calls.count
        try host.press("collection.1"); await host.settleAsync()
        #expect(fixture.engine.calls.count == before + 1)
        #expect(fixture.engine.calls.last == "load:1")
        #expect(try #require(host.find("collection.1")).value(forKey: "accessibilityEnabled") as? Bool == false)
    }
}

#if DEBUG
@MainActor struct CaptureMinimumWindowTests {
    @Test func fiveSamplesFitMinimumWindowInBothThemes() async throws {
        for (name, theme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let model = CapturePreviewScenario.reviewFive.model()
            let host = ViewWindow(CaptureRootView(model: model).environment(\.colorScheme, theme), width: 1000, height: 680)
            defer { host.close() }
            await host.settleAsync()
            #expect(host.host.bounds.width == 1000 && host.host.bounds.height == 680)
            for n in 1...5 {
                for id in ["sample.\(n)", "retake.\(n)", "save"] {
                    let element = try #require(host.find(id))
                    let frame = try #require(element.value(forKey: "accessibilityFrame") as? NSValue).rectValue
                    #expect(frame.width > 0 && frame.height > 0)
                    #expect(host.window.frame.insetBy(dx: -1, dy: -1).contains(frame), "\(id): \(frame)")
                }
            }
            func frame(_ id: String) throws -> NSRect {
                let element = try #require(host.find(id))
                return try #require(element.value(forKey: "accessibilityFrame") as? NSValue).rectValue
            }
            let capture = try frame("capture-area"), code = try frame("current-code"), sample = try frame("sample.1")
            let indicator = try frame("simulated")
            #expect(capture.contains(code))
            #expect(sample.maxY <= code.minY)
            #expect(indicator.maxY <= sample.minY)
            #expect(indicator.height >= 32)
            let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
            #expect(table.visibleRect.height >= 28)
            let tableFrame = host.window.convertToScreen(table.convert(table.visibleRect, to: nil))
            #expect(tableFrame.maxY <= indicator.minY)
            if let directory = ProcessInfo.processInfo.environment["CAPTURE_SAMPLE_RENDER_DIR"] {
                try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
                let rep = try #require(host.host.bitmapImageRepForCachingDisplay(in: host.host.bounds))
                host.host.cacheDisplay(in: host.host.bounds, to: rep)
                try #require(rep.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: directory).appendingPathComponent("review-five-\(name).png"))
            }
        }
    }
}
#endif

@MainActor struct CaptureSampleViewTests {
    @Test func emptySamplePlacesHaveNoExtraMarksAndOneSampleLabel() async throws {
        let host = ViewWindow(SampleStrip(samples: [nil, ViewFixture.color, nil], simulated: true,
            display: nil, disabled: false, retake: { _ in }))
        defer { host.close() }
        await host.settleAsync()
        for n in 1...3 {
            let place = try #require(host.find("sample.\(n)"))
            let elements = [place] + host.descendants(place)
            let labels = elements.compactMap { host.text($0, "accessibilityLabel") }
            #expect(elements.filter {
                host.text($0, "accessibilityLabel") == "Sample \(n)" ||
                    host.text($0, "accessibilityValue") == "Sample \(n)"
            }.count == 1)
            #expect(labels.filter { $0 == "no current value" }.count == (n == 2 ? 0 : 1))
            #expect(labels.contains("simulated reading") == (n == 2))
            #expect(labels.contains("outside sRGB") == (n == 2))
        }
    }

    @Test func savingKeepsSaveButtonAndForwardsItsPress() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(); fixture.capturing()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        fixture.model.consume(.savingRow(row: 2)); await host.settleAsync()
        #expect(host.text(try #require(host.find("save")), "accessibilityLabel") == Copy.saveAndContinue)
        #expect(host.find("scan") == nil)
        try host.press("save")
        #expect(fixture.engine.presses == 1)
        #expect(fixture.engine.calls.allSatisfy { !$0.hasPrefix("save:") })
    }
}

@Suite(.serialized) @MainActor struct CaptureKeyboardViewTests {
    @Test func returnIsScopedAndNeverRepeats() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(CaptureRootView(model: fixture.model), keyWindow: true); defer { host.close() }
        await host.settleAsync()
        fixture.capturing(); await host.settleAsync()
        #expect(fixture.model.shortcuts == ["Return", "Command-Right Arrow", "Command-Delete", "Command-Period", "Shift-Command-E"].map { CaptureShortcut(key: $0, requiresCaptureFocus: true) })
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
    @Test func bareSpaceAndLettersNeverScanInAnyFocusArea() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(CaptureRootView(model: fixture.model), keyWindow: true); defer { host.close() }
        fixture.capturing(); await host.settleAsync()
        let tables = host.views(NSTableView.self)
        #expect(tables.count == 2, "The swatch table and collection sidebar must both receive keys")
        for focus in [nil] + tables.map(Optional.some) {
            if let focus { host.window.makeFirstResponder(focus); await host.settleAsync() }
            for (text, code): (String, UInt16) in [(" ", 49), ("s", 1), ("a", 0)] {
                try await host.key(text, code: code)
                #expect(fixture.engine.presses == 0)
            }
        }
    }
    @Test func sampleStripRetakeAndReturnSaveInBothThemes() async throws {
        for theme in [ColorScheme.light, .dark] {
            let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
            let host = ViewWindow(CaptureRootView(model: fixture.model).environment(\.colorScheme, theme), keyWindow: true)
            defer { host.close() }
            await host.settleAsync(); fixture.capturing(); await host.settleAsync()
            for n in 1...3 {
                #expect(host.find("sample.\(n)") != nil)
                #expect(host.find("retake.\(n)") == nil)
            }
            for n: UInt8 in 1...3 {
                fixture.model.consume(.sampleAccepted(row: 2, index: n, color: ViewFixture.color, accepted: n, needed: 3))
            }
            await host.settleAsync()
            let save = try #require(host.find("save"))
            #expect(host.text(save, "accessibilityLabel") == "Save and continue")
            #expect(host.find("scan") == nil)
            for n in 1...3 { #expect(host.find("retake.\(n)") != nil) }
            try host.press("retake.2"); await host.settleAsync()
            #expect(fixture.engine.calls.last == "retake:2:2")
            fixture.model.consume(.sampleRetaken(row: 2, index: 2, accepted: 2, needed: 3))
            await host.settleAsync()
            #expect(host.find("retake.2") == nil)
            #expect(host.find("retake.1") != nil && host.find("retake.3") != nil)
            #expect(host.text(try #require(host.find("counter")), "accessibilityLabel") == "sample 2 of 3")
            try await host.key(); #expect(fixture.engine.presses == 1)
            fixture.model.consume(.triggerAccepted(connection: 1, operation: 1)); await host.settleAsync()
            #expect(try #require(host.find("retake.1")).value(forKey: "accessibilityEnabled") as? Bool == false)
            fixture.model.consume(.sampleAccepted(row: 2, index: 2, color: ViewFixture.color, accepted: 3, needed: 3))
            await host.settleAsync()
            #expect(host.text(try #require(host.find("counter")), "accessibilityValue") == "All samples taken")
            fixture.time.now += .milliseconds(500)
            try await host.key(); #expect(fixture.engine.calls.last == "save:2")
            try host.press("save"); #expect(fixture.engine.calls.filter { $0 == "save:2" }.count == 2)
            fixture.model.consume(.savingRow(row: 2)); await host.settleAsync()
            #expect(try #require(host.find("retake.2")).value(forKey: "accessibilityEnabled") as? Bool == false)
        }
    }
}
