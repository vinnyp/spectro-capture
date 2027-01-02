import AppKit
import Foundation
import SpectroCore
import SystemSeamsTesting
import Testing
@testable import SpectroUI

@MainActor private final class QuitEngine: CaptureEngineCalling {
    var prepares = 0
    func createFile(path: String, lock: String) throws {}
    func openFile(path: String, lock: String) throws {}
    func connect(device: String, initiator: Initiator) throws {}
    func disconnect() throws {}
    func startCapture(collection: Int64, facts: ShellFacts) throws {}
    func saveRow(row: Int64) throws {}
    func retakeSample(row: Int64, index: UInt8) throws {}
    func trigger(row: Int64) throws {}
    func loadCollection(id: Int64) throws {}
    func createCollection(name: String, rows: [NewItem]) throws {}
    func systemWillSleep() throws {}
    func prepareToQuit() throws { prepares += 1 }
}

@MainActor private func quitModel(_ engine: QuitEngine) -> CaptureModel {
    CaptureModel(engine: engine, facts: FixedMachineFacts(freeBytes: 2_000_000_000, outputMuted: false),
        cues: RecordingCuePlayer(), announcements: RecordingAnnouncer(), home: URL(fileURLWithPath: "/tmp"),
        support: URL(fileURLWithPath: "/tmp"), defaults: UserDefaults(suiteName: "quit-tests-\(UUID())")!)
}

@MainActor @Test func appQuitWaitsForCoreAndCoalescesRepeatedRequests() async {
    let engine = QuitEngine()
    let model = quitModel(engine)
    var replies: [Bool] = []
    let delegate = CaptureAppDelegate { replies.append($0) }
    delegate.model = model
    #expect(delegate.applicationShouldTerminate(.shared) == .terminateLater)
    #expect(engine.prepares == 1)
    #expect(replies.isEmpty)
    #expect(delegate.applicationShouldTerminate(.shared) == .terminateLater)
    #expect(engine.prepares == 1)
    model.consume(.readyToQuit)
    for _ in 0..<100 where replies.isEmpty { await Task.yield() }
    #expect(replies == [true])
}

@MainActor @Test func cancelledQuitRepliesFalseAndCanBeRetried() async {
    let engine = QuitEngine()
    let model = quitModel(engine)
    var replies: [Bool] = []
    let delegate = CaptureAppDelegate { replies.append($0) }
    delegate.model = model
    #expect(delegate.applicationShouldTerminate(.shared) == .terminateLater)
    model.consume(.saveRefused(row: 1, cause: .noRoom, outcome: .notSaved))
    model.consume(.halted(cause: .save))
    model.consume(.quitCancelled)
    #expect(model.notice?.headline == TemporaryCopy.save(.noRoom, outcome: .notSaved))
    for _ in 0..<100 where replies.isEmpty { await Task.yield() }
    #expect(replies == [false])
    #expect(delegate.applicationShouldTerminate(.shared) == .terminateLater)
    #expect(engine.prepares == 2)
    model.consume(.readyToQuit)
    for _ in 0..<100 where replies.count < 2 { await Task.yield() }
    #expect(replies == [false, true])
}

@MainActor @Test func fatalCoreQuitsImmediatelyAndClosingLastWindowRequestsQuit() {
    let engine = QuitEngine()
    let model = quitModel(engine)
    let delegate = CaptureAppDelegate { _ in Issue.record("Fatal engine must not defer termination") }
    delegate.model = model
    model.consume(.fatal)
    #expect(delegate.applicationShouldTerminate(.shared) == .terminateNow)
    #expect(engine.prepares == 0)
    #expect(delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
}

@MainActor @Test func sampleListCreatesLoadsAndRefusesDuplicateThroughRealEngine() async throws {
    #expect(SampleList.swatches.count == 12)
    #expect(Set(SampleList.swatches.map(\.0)).count == 12)
    #expect(Set(SampleList.swatches.map(\.1)).count == 12)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sample-list-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "sample-list-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let stream = EngineStream { CaptureEngine.demo(listener: $0) }
    defer { try? stream.shutdown() }
    let model = CaptureModel(stream: stream, facts: FixedMachineFacts(freeBytes: 2_000_000_000, outputMuted: false),
        cues: RecordingCuePlayer(), announcements: RecordingAnnouncer(), home: root, support: root, defaults: defaults)
    model.choosePlace()
    try await waitUntil { model.state == .ready }
    SampleList.load(into: model)
    try await waitUntil { model.rows.count == 12 }
    #expect(model.collection?.name == SampleList.name)
    #expect(model.rows.map(\.code) == SampleList.swatches.map(\.0))
    #expect(model.rows.allSatisfy { $0.color == nil && $0.state == .pending })
    SampleList.load(into: model)
    try await waitUntil { model.notice != nil }
    #expect(model.notice?.headline == TemporaryCopy.collection(.duplicateName))
    #expect(model.rows.count == 12)
}

@MainActor private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    // A slow machine can hold the main thread for seconds while another test draws a window.
    let deadline = ContinuousClock.now.advanced(by: .seconds(60))
    while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
    try #require(condition(), "Engine event did not arrive")
}

@MainActor private final class OriginalWindowDelegate: NSObject, NSWindowDelegate {
    var resized = 0
    func windowDidResize(_ notification: Notification) { resized += 1 }
    func windowShouldClose(_ sender: NSWindow) -> Bool { Issue.record("The close request must not reach this"); return true }
}

@MainActor @Test func closeButtonAsksToQuitAndOtherWindowEventsStillReachTheirOwner() {
    var quits = 0
    let delegate = CaptureAppDelegate(reply: { _ in }, quit: { quits += 1 })
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let original = OriginalWindowDelegate(); window.delegate = original
    let closing = CloseRequest(owner: delegate)
    closing.install(on: window); closing.install(on: window)
    window.setContentSize(NSSize(width: 400, height: 300))
    #expect(original.resized == 1)
    #expect(window.delegate?.windowShouldClose?(window) == false)
    #expect(quits == 1)
}

@MainActor @Test func aSavedRecordOfNoWindowsIsIgnored() throws {
    let suite = "saved-windows-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    CaptureApplication.ignoreSavedWindows(in: defaults)
    #expect(defaults.bool(forKey: "ApplePersistenceIgnoreState"))
}

@MainActor @Test func hostedCaptureWindowInstallsCloseDelegate() throws {
    var quits = 0
    let delegate = CaptureAppDelegate(reply: { _ in }, quit: { quits += 1 })
    let host = ViewWindow(CaptureWindow(delegate: delegate))
    defer { host.close() }
    let installed = try #require(host.window.delegate)
    #expect(installed.windowShouldClose?(host.window) == false)
    #expect(quits == 1)
}

@MainActor @Test func applicationSleepObserverDropsAnUnfinishedSample() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("app-sleep-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "app-sleep-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let sleep = ManualSleep()
    let application = CaptureApplication(home: root, support: root, defaults: defaults, sleep: sleep)
    let model = application.model
    model.choosePlace(); try await waitUntil { model.state == .ready }
    model.createCollection(name: "Sleep fixture", rows: [NewItem(code: "SLEEP-1", name: nil, alternateCode: nil, alternateName: nil)])
    try await waitUntil { model.rows.count == 1 }
    model.connectDemo(); try await waitUntil { model.device == .connected }
    model.start(); try await waitUntil { model.scanAvailable }
    model.press(); try await waitUntil { model.accepted == 1 }
    sleep.sendWillSleep()
    try await waitUntil { model.accepted == 0 }
    #expect(model.rows[0].color == nil)
    #expect(model.currentRowID == model.rows[0].id)
    var quit: Bool?
    model.requestQuit { quit = $0 }; try await waitUntil { quit != nil }
    #expect(quit == true)
}
