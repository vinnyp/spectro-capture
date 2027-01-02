import Testing
import Foundation
import CoreGraphics
import Observation
import Synchronization
import SpectroCore
import SystemSeams
@testable import SpectroUI

@MainActor private final class RecordingEngine: CaptureEngineCalling {
    var calls: [String] = []
    var starts: [ShellFacts] = []
    var fail = false
    private func call(_ name: String) throws {
        calls.append(name)
        if fail { throw EngineError.Fatal }
    }
    func createFile(path: String, lock: String) throws { try call("create:\(path):\(lock)") }
    func openFile(path: String, lock: String) throws { try call("open:\(path):\(lock)") }
    func connect(device: String, initiator: Initiator) throws { try call("connect:\(device)") }
    func disconnect() throws { try call("disconnect") }
    func startCapture(collection: Int64, facts: ShellFacts) throws {
        starts.append(facts); try call("start:\(collection)")
    }
    func command(number: UInt64, command: CaptureCommand) throws {
        switch command {
        case let .save(row): try call("save:\(row)")
        case let .retake(row, index): try call("retake:\(row):\(index)")
        case .trigger: try call("press")
        default: try call("command:\(number):\(command)")
        }
    }
    func loadCollection(id: Int64) throws { try call("load:\(id)") }
    func createCollection(name: String, rows: [NewItem]) throws { try call("collection:\(name):\(rows.count)") }
    func systemWillSleep() throws { try call("sleep") }
    func prepareToQuit() throws { try call("quit") }
}
private final class Facts: MachineFacts, Sendable {
    struct State { var free: UInt64? = 2_000_000_000; var muted: Bool? = false; var urls: [URL] = [] }
    let state = Mutex(State())
    func freeBytes(at url: URL) -> UInt64? { state.withLock { $0.urls.append(url); return $0.free } }
    func outputMuted() -> Bool? { state.withLock { $0.muted } }
}
@MainActor private final class Feedback: CuePlaying, Announcing {
    struct Announcement { let text: String; let time: ContinuousClock.Instant; let interrupting: Bool }
    var cues: [Cue] = []
    var announcements: [Announcement] = []
    var order: [String] = []
    func play(_ cue: Cue) { cues.append(cue); order.append("cue:\(cue)") }
    func announce(_ text: String, interrupting: Bool) {
        announcements.append(Announcement(text: text, time: .now, interrupting: interrupting))
        order.append("announce:\(text)")
    }
}
@MainActor private final class Sleep: SleepObserving {
    var action: (@MainActor () -> Void)?
    func onWillSleep(_ action: @escaping @MainActor () -> Void) { self.action = action }
}

@MainActor private final class ModelTime {
    var now = ContinuousClock.now
}

@MainActor private final class Harness {
    let root: URL
    let home: URL
    let support: URL
    let defaults: UserDefaults
    let suite: String
    let engine = RecordingEngine()
    let facts = Facts()
    let feedback = Feedback()
    let sleep = Sleep()
    let time = ModelTime()
    let model: CaptureModel
    init(remembered: Bool = false) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-model-\(UUID().uuidString)")
        home = root.appendingPathComponent("home"); support = home.appendingPathComponent("Library/Application Support/SpectroCapture")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        suite = "CaptureModelTests.\(UUID().uuidString)"; defaults = UserDefaults(suiteName: suite)!
        if remembered { defaults.set(home.appendingPathComponent("old.sqlite").path, forKey: CaptureModel.rememberedPathKey) }
        model = CaptureModel(engine: engine, facts: facts, cues: feedback, announcements: feedback,
            home: home, support: support, defaults: defaults, sleep: sleep, now: { [time] in time.now })
    }
    func cleanup() { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    func ready(count: Int = 2, resume: Bool = false) {
        model.consume(.fileReady(path: model.suggestedPath.path, collections: []))
        model.consume(.collectionLoaded(collection: collection(), rows: (1...count).map(row), resumeAvailable: resume))
    }
    func start() {
        ready(); model.connectDemo(); model.consume(.connecting(connection: 1, operation: 1))
        model.consume(.connected(connection: 1, state: deviceState)); model.start()
        model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
    }
}
private func collection() -> SpectroCore.Collection {
    SpectroCore.Collection(id: 1, name: "Synthetic", samplesPerRow: 3, scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: 1)
}
private func row(_ id: Int) -> LoadedRow {
    LoadedRow(id: Int64(id), position: Int64(id), code: "SYN-\(id)", name: "Synthetic \(id)", state: .pending, settled: false, color: nil)
}
private let color = RowColor(l: 50, a: 20, b: 30, c: 36, h: 56, xyz: [60, 30, 5], outsideSrgb: true)
private let deviceState = DeviceState(identity: DeviceIdentity(kind: .simulated, model: "Demo Device", serial: "DEMO-0001", firmware: nil), batteryPercent: 100, calibration: .notDue, modes: [.m0])

@MainActor @Test func locationIsFirstAndOnlyFileReadyRemembersPath() throws {
    let h = try Harness(); defer { h.cleanup() }
    #expect(h.model.state == .choosingPlace)
    #expect(h.model.locationNotice.id == "DF.E13")
    #expect(h.model.locationNotice.body.contains(h.home.appendingPathComponent("SpectroCapture/SpectroCapture.sqlite").path))
    #expect(h.engine.calls.isEmpty)
    h.model.choosePlace()
    #expect(h.model.state == .opening)
    #expect(h.defaults.string(forKey: CaptureModel.rememberedPathKey) == nil)
    #expect(FileManager.default.fileExists(atPath: h.home.appendingPathComponent("SpectroCapture").path))
    #expect(h.engine.calls.first?.contains(h.support.appendingPathComponent("ownership.lock").path) == true)
    h.model.consume(.fileReady(path: h.model.suggestedPath.path, collections: []))
    #expect(h.defaults.string(forKey: CaptureModel.rememberedPathKey) == h.model.suggestedPath.path)
    #expect(h.model.state == .ready)
    let again = CaptureModel(engine: h.engine, facts: h.facts, cues: h.feedback, announcements: h.feedback,
        home: h.home, support: h.support, defaults: h.defaults)
    #expect(again.state == .opening)
    #expect(h.engine.calls.last?.hasPrefix("open:") == true)
}

private let fileReasons: [FileReason] = [.missing, .notOurs, .newerFormat, .damaged, .noPermission, .noRoom,
    .secondCopyRunning, .lockUnavailable, .logFromAnotherFile, .nameTaken, .placeGone, .busy, .other]
@MainActor @Test func everyFileRefusalIsNamedAndHasNoScan() throws {
    let h = try Harness(); defer { h.cleanup() }
    var messages: Set<String> = []
    for reason in fileReasons {
        h.model.consume(.fileRefused(path: h.home.appendingPathComponent("existing.sqlite").path, reason: reason))
        #expect(h.model.state == .refused(reason)); #expect(!h.model.scanAvailable)
        #expect(h.model.shortcuts.isEmpty)
        let notice = try #require(h.model.notice)
        #expect(!notice.headline.isEmpty); #expect(!notice.actions.contains("Check for updates"))
        messages.insert(notice.headline + notice.body)
        if reason == .secondCopyRunning { #expect(notice.id == "DF.E10"); #expect(notice.body == Copy.dfE10.body) }
        if reason == .newerFormat { #expect(notice.id == "DF.E1"); #expect(notice.headline == Copy.dfE1.headline) }
        h.model.tryAgain(); #expect(h.model.state == .opening)
    }
    #expect(messages.count == fileReasons.count - 1) // Missing and place-gone share the known facts.
}

@MainActor @Test func creationVariantsAndOwnedFolderCleanup() throws {
    let h = try Harness(); defer { h.cleanup() }
    for reason in fileReasons {
        h.model.choosePlace()
        h.model.consume(.createRefused(reason: reason))
        #expect(h.model.state == .creationRefused(reason))
        #expect(h.model.notice?.id == "DF.E37")
        #expect(h.model.notice?.body.hasSuffix("Nothing was created. Choose another place to keep your colours.") == true)
        #expect(h.model.notice?.actions.contains(Copy.openThatFile) == (reason == .nameTaken))
        #expect(h.defaults.string(forKey: CaptureModel.rememberedPathKey) == nil)
        #expect(!FileManager.default.fileExists(atPath: h.home.appendingPathComponent("SpectroCapture").path))
        h.model.tryAgain(); #expect(h.model.state == .opening)
        h.model.consume(.createRefused(reason: .other))
    }
    let folder = h.home.appendingPathComponent("SpectroCapture")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    h.model.choosePlace(); h.model.consume(.createRefused(reason: .other))
    #expect(FileManager.default.fileExists(atPath: folder.path)) // Pre-existing empty folders are foreign.
}

@MainActor @Test func failedCreationKeepsNonemptyOwnedFolderAndChosenFolders() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.model.choosePlace()
    let folder = h.model.suggestedPath.deletingLastPathComponent()
    try Data([1]).write(to: folder.appendingPathComponent("keep"))
    h.model.consume(.createRefused(reason: .other))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("keep").path))
    let chosen = h.root.appendingPathComponent("chosen")
    try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)
    h.model.choosePlace(chosen); h.model.consume(.createRefused(reason: .nameTaken))
    #expect(FileManager.default.fileExists(atPath: chosen.path))
    h.model.openOther(chosen.appendingPathComponent("SpectroCapture.sqlite"))
    #expect(h.engine.calls.last?.hasPrefix("open:") == true)
}

@MainActor @Test func missingHomeReportsRealFilesystemFailure() throws {
    let h = try Harness(); defer { h.cleanup() }
    let model = CaptureModel(engine: h.engine, facts: h.facts, cues: h.feedback, announcements: h.feedback,
        home: h.root.appendingPathComponent("absent/home"), support: h.support, defaults: h.defaults)
    model.choosePlace()
    #expect(model.state == .creationRefused(.placeGone))
    #expect(h.engine.calls.isEmpty)
}

@MainActor @Test func readyDeviceChoiceResumeAndFreshFacts() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.model.consume(.fileReady(path: h.model.suggestedPath.path, collections: []))
    #expect(!h.model.canStart); #expect(h.model.collection == nil)
    h.ready(resume: true)
    #expect(h.model.resumeNotice?.headline == Copy.captureE25.headline)
    #expect(h.model.resumeNotice?.body.contains("You'll start again at SYN-1.") == true)
    #expect(h.model.resumeNotice?.body.contains("0 scanned") == false)
    #expect(!h.model.canStart); #expect(h.model.startDisabledReason == Copy.deviceE35.headline)
    h.model.start(); #expect(h.engine.starts.isEmpty)
    h.model.connectDemo(); #expect(h.engine.calls.last == "connect:demo")
    h.model.consume(.connecting(connection: 1, operation: 1))
    #expect(h.model.device == .connecting); #expect(!h.model.canStart)
    h.model.consume(.connected(connection: 1, state: deviceState))
    #expect(h.model.canStart); #expect(h.model.demoInUse)
    h.model.start(); #expect(h.engine.starts.last?.freeBytes == 2_000_000_000)
    h.facts.state.withLock { $0.free = nil; $0.muted = true }
    h.model.consume(.captureRefused(reason: .locked))
    h.model.start(); #expect(h.engine.starts.last?.freeBytes == nil); #expect(h.engine.starts.last?.outputMuted == true)
    #expect(h.facts.state.withLock { $0.urls } == [h.model.suggestedPath, h.model.suggestedPath])
    h.model.disconnect(); #expect(h.engine.calls.last == "disconnect")
    h.model.consume(.disconnected); #expect(!h.model.demoInUse); #expect(h.model.device == .none)
}

@MainActor @Test func blockingChecksRecheckAndPreserveReport() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    for check in 0..<4 {
        let report = PreflightReport(battery: check == 0 ? .block : .pass, calibration: check == 1 ? .block : .unknown,
            authorization: check == 2 ? .block : .notApplicableSimulated, storage: check == 3 ? .block : .warn, mutedAudio: true)
        h.model.consume(.preflightReport(report: report)); #expect(h.model.state == .blocked)
        #expect(h.model.preflight == report); #expect(!h.model.scanAvailable)
        let before = h.engine.starts.count; h.model.checkAgain(); #expect(h.engine.starts.count == before + 1)
        h.model.consume(.captureRefused(reason: .preflightBlocked)); #expect(h.model.state == .blocked)
    }
    h.model.consume(.preflightReport(report: PreflightReport(battery: .warn, calibration: .unknown,
        authorization: .notApplicableSimulated, storage: .pass, mutedAudio: false)))
    #expect(h.model.state == .ready)
}

@MainActor @Test func fullRowFeedbackAndColorOnlyAfterSave() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    #expect(h.model.shortcuts == ["Return", "Command-Right Arrow", "Command-Delete", "Command-Period", "Shift-Command-E"].map { CaptureShortcut(key: $0, requiresCaptureFocus: true) })
    #expect(h.model.rows[0].color == nil)
    for count: UInt8 in 1...3 {
        h.model.press(); h.model.consume(.triggerAccepted(connection: 1, operation: UInt64(count)))
        #expect(h.model.state == .capturing(.scanning))
        h.model.consume(.sampleAccepted(row: 1, index: count, color: color, accepted: count, needed: 3))
        #expect(h.model.rows[0].color == nil); #expect(h.model.rows[0].state == .pending)
        #expect(h.model.accepted == count)
    }
    h.model.consume(.savingRow(row: 1)); #expect(h.model.state == .capturing(.saving))
    #expect(h.feedback.cues == [.sampleAccepted, .sampleAccepted, .sampleAccepted])
    let original = h.model.rows[0]
    h.model.consume(.rowSaved(row: 1, color: color, spread: 0.2, nextRow: 2))
    #expect(h.model.rows[0] === original); #expect(original.color == color)
    #expect(original.state == .captured); #expect(original.spread == 0.2)
    #expect(h.model.rows[1].color == nil); #expect(h.model.currentRowID == 2)
    #expect(h.model.samples.map { $0 != nil } == [false, false, false]); #expect(h.model.accepted == 0)
    #expect(h.model.state == .capturing(.waiting))
    #expect(h.feedback.cues == [.sampleAccepted, .sampleAccepted, .sampleAccepted, .rowSaved])
    #expect(h.feedback.order == ["cue:sampleAccepted", "announce:Sample 1 of 3.", "cue:sampleAccepted",
        "announce:Sample 2 of 3.", "cue:sampleAccepted",
        "announce:Sample 3 of 3. Check the samples, then save and continue.", "cue:rowSaved", "announce:SYN-1 saved. Next, SYN-2."])
    #expect(h.feedback.announcements.allSatisfy { !$0.interrupting })
    #expect(h.feedback.announcements.filter { $0.text != TemporaryCopy.samplesReady(3, 3) }.allSatisfy { $0.text.count < 50 })
}

@MainActor @Test func pressesDuringScanAndSaveAreForwardedForEveryRejection() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    for activity in [EngineEvent.triggerAccepted(connection: 1, operation: 1), .savingRow(row: 1)] {
        h.model.consume(activity)
        let before = h.engine.calls.filter { $0 == "press" }.count
        for _ in 0..<5 {
            h.model.press(); h.model.consume(.triggerRejected(reason: activity == .savingRow(row: 1) ? .saving : .scanInFlight))
        }
        #expect(h.engine.calls.filter { $0 == "press" }.count == before + 5)
    }
    #expect(h.feedback.cues == Array(repeating: .pressRejected, count: 10))
    #expect(h.feedback.announcements.suffix(10).map(\.text) ==
        Array(repeating: "Wait for this scan to finish.", count: 5) + Array(repeating: "Wait for this swatch to save.", count: 5))
    h.model.consume(.halted(cause: .disconnected))
    let before = h.engine.calls.count; h.model.press(); #expect(h.engine.calls.count == before)
    #expect(h.model.shortcuts.isEmpty)
}

@MainActor @Test func lateSaveUpdatesOnlyItsRowAndNeverResumesHaltedCapture() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    h.model.consume(.halted(cause: .disconnected))
    let notice = h.model.notice
    h.model.consume(.rowSaved(row: 1, color: color, spread: nil, nextRow: 2))
    #expect(h.model.rows[0].state == .captured); #expect(h.model.rows[0].color == color)
    #expect(h.model.rows[1].color == nil); #expect(h.model.state == .halted)
    #expect(h.model.currentRowID == 1); #expect(h.model.notice == notice)
    #expect(h.feedback.cues == [.stopped])
    #expect(h.feedback.announcements.last?.text == TemporaryCopy.saved("SYN-1", next: nil))
    h.model.consume(.captureComplete(collection: 1, captured: 1, elapsedMs: 3000, chainCaptured: 1))
    #expect(h.model.state == .finished)
}

@MainActor @Test func allSaveCausesAndOutcomesRemainVisibleAfterHalt() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    let causes: [SaveCause] = [.locked, .noRoom, .noPermission, .io, .fileMoved, .other]
    let outcomes: [SaveOutcome] = [.notSaved, .unknown, .inTheMovedFile]
    let sentences = [TemporaryCopy.notSaved, TemporaryCopy.unknown, TemporaryCopy.inTheMovedFile]
    #expect(Set(sentences).count == 3)
    for cause in causes {
        for (index, outcome) in outcomes.enumerated() {
            h.model.consume(.halted(cause: .disconnected))
            h.model.consume(.saveRefused(row: 1, cause: cause, outcome: outcome))
            let text = try #require(h.model.notice?.headline)
            #expect(text.contains(sentences[index]))
            for other in sentences where other != sentences[index] { #expect(!text.contains(other)) }
            #expect(!text.contains("kept safe")); #expect(h.model.state == .halted)
            #expect(h.model.rows[0].color == nil); #expect(h.model.currentRowID == 1)
            #expect(h.feedback.cues.last == .stopped)
            #expect(h.feedback.announcements.last?.interrupting == true)
        }
    }
}

@MainActor @Test func completionUsesCollectionCountAndChainRate() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    h.model.consume(.captureComplete(collection: 1, captured: 10, elapsedMs: 3_600_000, chainCaptured: 2))
    #expect(h.model.state == .finished); #expect(!h.model.scanAvailable)
    #expect(h.model.captured == 10); #expect(h.model.chainCaptured == 2)
    #expect(h.model.finishedNotice?.headline.contains("10 swatches") == true)
    #expect(h.model.finishedNotice?.body == "That's 2 an hour.")
    #expect(Copy.completionBody(chainCaptured: 2, elapsedMs: 3_600_000, setAside: 3) == "That's 2 an hour. 3 swatches are set aside for good — still there, still marked, and you can scan any of them again whenever you like. Everything else is in your collection.")
    #expect(Copy.completionBody(chainCaptured: 0, elapsedMs: 0, setAside: 0) == "")
    #expect(Copy.completionBody(chainCaptured: 2, elapsedMs: 3_600_000, setAside: 1).contains("1 swatch is set aside for good"))
    let before = h.engine.calls.count; h.model.press(); #expect(h.engine.calls.count == before)
}

@MainActor @Test func quitWaitsInEveryStateAndCancellationNeverQuits() throws {
    let states: [CaptureState] = [.choosingPlace, .opening, .refused(.missing), .creationRefused(.noRoom),
        .ready, .blocked, .capturing(.waiting), .capturing(.scanning), .capturing(.saving), .halted, .finished]
    for state in states {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        switch state {
        case .choosingPlace: break // A separate clean harness exercises this below.
        case .opening: h.model.consume(.fileRefused(path: h.model.suggestedPath.path, reason: .missing)); h.model.tryAgain()
        case .refused: h.model.consume(.fileRefused(path: h.model.suggestedPath.path, reason: .missing))
        case .creationRefused: h.model.consume(.createRefused(reason: .noRoom))
        case .ready: h.ready()
        case .blocked: h.model.consume(.preflightReport(report: PreflightReport(battery: .block, calibration: .pass, authorization: .notApplicableSimulated, storage: .pass, mutedAudio: false)))
        case .capturing(.scanning): h.model.consume(.triggerAccepted(connection: 1, operation: 1))
        case .capturing(.saving): h.model.consume(.savingRow(row: 1))
        case .halted: h.model.consume(.halted(cause: .save))
        case .finished: h.model.consume(.captureComplete(collection: 1, captured: 2, elapsedMs: 3000, chainCaptured: 2))
        default: break
        }
        var results: [Bool] = []
        h.model.requestQuit { results.append($0) }
        #expect(h.model.state == .quitting); #expect(results.isEmpty); #expect(h.engine.calls.last == "quit")
        h.model.consume(.readyToQuit); #expect(results == [true])
    }
    let h = try Harness(); defer { h.cleanup() }
    var results: [Bool] = []; h.model.requestQuit { results.append($0) }
    #expect(results.isEmpty); h.model.consume(.readyToQuit); #expect(results == [true])
    let cancelled = try Harness(); defer { cancelled.cleanup() }; cancelled.start()
    var cancelledResults: [Bool] = []
    cancelled.model.requestQuit { cancelledResults.append($0) }
    cancelled.model.consume(.saveRefused(row: 1, cause: .noRoom, outcome: .notSaved))
    #expect(cancelled.model.state == .quitting)
    cancelled.model.consume(.halted(cause: .save))
    cancelled.model.consume(.quitCancelled)
    #expect(cancelled.model.state == .halted); #expect(cancelledResults == [false])
    #expect(cancelled.model.notice?.headline.contains(TemporaryCopy.notSaved) == true)
    cancelled.model.consume(.readyToQuit); #expect(cancelledResults == [false])
}

@MainActor @Test func fatalOffersOnlyReopenAndNoEngineCalls() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    h.model.consume(.fatal)
    #expect(h.model.state == .fatal); #expect(h.model.notice?.headline == TemporaryCopy.fatal)
    #expect(h.model.notice?.actions.isEmpty == true); #expect(h.model.shortcuts.isEmpty)
    let before = h.engine.calls.count
    h.model.press(); h.model.start(); h.model.connectDemo(); h.model.disconnect(); h.model.willSleep()
    h.model.choosePlace(); h.model.openOther(h.model.suggestedPath); h.model.tryAgain(); h.model.checkAgain()
    h.model.loadCollection(1); h.model.createCollection(name: "Ignored", rows: [])
    h.model.consume(.rowSaved(row: 1, color: color, spread: nil, nextRow: 2))
    #expect(h.engine.calls.count == before); #expect(h.model.rows[0].color == nil)
    var quit: Bool?; h.model.requestQuit { quit = $0 }; #expect(quit == true)
}

@MainActor @Test func sleepAndCommandFailuresReachModel() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    h.sleep.action?(); #expect(h.engine.calls.last == "sleep")
    h.model.consume(.samplesDiscarded(row: 1, count: 3, reason: .sleep)); #expect(h.model.accepted == 0)
    h.engine.fail = true; h.model.press(); #expect(h.model.state == .fatal)
}

@MainActor @Test func rowMarksFollowDisplayAndLoadedValuesAreVisible() throws {
    let h = try Harness(); defer { h.cleanup() }; h.ready()
    #expect(h.model.rows[0].marks(display: nil) == [.no_value])
    h.model.consume(.collectionLoaded(collection: collection(), rows: [LoadedRow(id: 1, position: 1, code: "SYN", name: nil, state: .captured, settled: false, color: color)], resumeAvailable: false))
    let row = h.model.rows[0]
    #expect(row.lab == LabD50(l: 50, a: 20, b: 30))
    #expect(row.marks(display: nil) == [.simulated, .outside_srgb, .cannot_show])
    let display = DisplayGamut(colorSpace: CGColorSpace(name: CGColorSpace.rommrgb))
    #expect(display != nil)
    #expect(row.marks(display: display) == [.simulated, .outside_srgb])
}

@MainActor @Test func saveInFiveThousandRowsDoesNotInvalidateOtherRows() throws {
    let h = try Harness(); defer { h.cleanup() }; h.ready(count: 5000)
    let untouched = h.model.rows[1], saved = h.model.rows[4999]
    let otherChanges = Mutex(0), savedChanges = Mutex(0)
    withObservationTracking { _ = untouched.color; _ = untouched.state } onChange: { otherChanges.withLock { $0 += 1 } }
    withObservationTracking { _ = saved.color; _ = saved.state } onChange: { savedChanges.withLock { $0 += 1 } }
    h.model.consume(.rowSaved(row: 5000, color: color, spread: nil, nextRow: nil))
    #expect(h.model.rows.count == 5000); #expect(h.model.rows[4999] === saved)
    #expect(otherChanges.withLock { $0 } == 0); #expect(savedChanges.withLock { $0 } == 1)
    #expect(saved.color == color); #expect(untouched.color == nil)
}

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
private func copyTable(_ domain: String) throws -> [String: [String]] {
    let text = try String(contentsOf: repository.appendingPathComponent("docs/product/\(domain)/prd-\(domain)-copy.md"), encoding: .utf8)
    return Dictionary(uniqueKeysWithValues: text.split(separator: "\n").compactMap { line in
        let fields = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count >= 7, fields[1].hasPrefix("E"), Int(fields[1].dropFirst()) != nil else { return nil }
        return (fields[1], Array(fields[3...5]))
    })
}

@Test func approvedCaptureStringsEqualMarkdownTables() throws {
    let groups: [(String, [(String, Copy.Entry)])] = [
        ("data-foundation", [("E13", Copy.dfE13), ("E37", Copy.dfE37), ("E1", Copy.dfE1), ("E10", Copy.dfE10)]),
        ("capture-mode", [("E1", Copy.captureE1), ("E2", Copy.captureE2), ("E15", Copy.captureE15),
            ("E16", Copy.captureE16), ("E24", Copy.captureE24), ("E25", Copy.captureE25),
            ("E35", Copy.captureE35), ("E45", Copy.captureE45)]),
        ("device-management", [("E19", Copy.deviceE19), ("E20", Copy.deviceE20), ("E21", Copy.deviceE21), ("E35", Copy.deviceE35)])]
    for (domain, entries) in groups {
        let table = try copyTable(domain)
        for (id, entry) in entries { #expect([entry.headline, entry.body, entry.actions] == table[id]) }
    }
    let device = try String(contentsOf: repository.appendingPathComponent("docs/product/device-management/prd-device-management.md"), encoding: .utf8)
    #expect(device.contains("\"\(Copy.demoName)\"")); #expect(device.contains("\"\(Copy.demoHelper)\""))
    let capture = try String(contentsOf: repository.appendingPathComponent("docs/product/capture-mode/prd-capture-mode.md"), encoding: .utf8)
    #expect(capture.contains("\"\(Copy.start)\"")); #expect(capture.contains("\"\(Copy.scan)\""))
}

@Test func creationVariantsAreExactApprovedSentences() throws {
    let body = try #require(copyTable("data-foundation")["E37"]?[1])
    let variants: [(FileReason, String, String)] = [(.noRoom, "No room: ", " Permission:"),
        (.noPermission, "Permission: ", " Gone:"), (.placeGone, "Gone: ", " Name taken:"),
        (.nameTaken, "Name taken: ", " Other:"), (.other, "Other: ", " All variants append:")]
    let suffix = try #require(body.components(separatedBy: "All variants append: ").last)
    for (reason, prefix, ending) in variants {
        let tail = try #require(body.components(separatedBy: prefix).dropFirst().first)
        let sentence = try #require(tail.components(separatedBy: ending).first)
        #expect(Copy.creation(reason, path: "/synthetic") == Copy.fill(sentence + " " + suffix, ["path": "/synthetic"]))
    }
}

@MainActor @Test func collectionCommandsRefusalsAndCaptureRefusalsAreNamed() throws {
    let h = try Harness(); defer { h.cleanup() }; h.ready()
    h.model.createCollection(name: "Synthetic", rows: [NewItem(code: "A", name: nil, alternateCode: nil, alternateName: nil)])
    #expect(h.engine.calls.last == "collection:Synthetic:1")
    h.model.consume(.collectionCreated(id: 22)); #expect(h.engine.calls.last == "load:22")
    h.model.consume(.collectionLoaded(collection: collection(), rows: [row(1)], resumeAvailable: false))
    h.model.loadCollection(1); #expect(h.engine.calls.last == "load:1")
    let reasons: [CollectionReason] = [.noFile, .duplicateName, .duplicateCode, .invalid, .notFound, .busy, .fileMoved, .other]
    for reason in reasons {
        h.model.consume(.collectionRefused(reason: reason))
        #expect(h.model.notice?.id == "collection.\(reason)"); #expect(h.model.notice?.headline.isEmpty == false)
    }
    let captureReasons: [CaptureReason] = [.noFile, .notConnected, .serialUnknown, .alreadyStarted, .nothingToCapture,
        .sessionDeviceDiffers, .activeSessionElsewhere, .quitting, .fileMoved, .locked, .noRoom, .noPermission,
        .store, .nonSpectralUnsupported, .rawPayloadUnsupported, .invalidMeasurement]
    for reason in captureReasons {
        h.model.consume(.captureRefused(reason: reason))
        #expect(h.model.notice?.id == "capture.\(reason)"); #expect(h.model.notice?.headline.isEmpty == false)
    }
    h.model.consume(.collectionRefused(reason: .needsReopen)); #expect(h.model.state == .fatal)
    let second = try Harness(); defer { second.cleanup() }
    second.model.consume(.captureRefused(reason: .needsReopen)); #expect(second.model.state == .fatal)
}

@MainActor @Test func everyHaltAndDemoIndicatorState() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    let causes: [HaltCause] = [.disconnected, .save, .fileMoved, .fileChanged, .invalidMeasurement,
        .deviceNotResponding, .device(error: .UnrecognizedDeviceError)]
    for cause in causes {
        h.model.consume(.halted(cause: cause))
        #expect(h.model.state == .halted); #expect(h.model.notice?.headline.isEmpty == false)
        #expect(h.model.demoInUse); #expect(h.feedback.cues.last == .stopped)
    }
    h.model.consume(.captureStarted(session: 2, collection: 1, resumed: true, currentRow: 1, samplesNeeded: 3))
    #expect(h.model.demoInUse)
    h.model.consume(.triggerAccepted(connection: 1, operation: 2)); #expect(h.model.demoInUse)
    h.model.consume(.savingRow(row: 1)); #expect(h.model.demoInUse)
    h.model.consume(.captureComplete(collection: 1, captured: 2, elapsedMs: 3000, chainCaptured: 2)); #expect(h.model.demoInUse)
    h.model.requestQuit { _ in }; #expect(h.model.demoInUse)
    h.model.consume(.fatal); #expect(h.model.demoInUse)
}

private enum ModelTestFailure: Error { case deadline(Int) }
@MainActor private func eventually(line: Int = #line, _ condition: @MainActor () -> Bool) async throws {
    // Only a guard against hanging: GitHub's Macs under the thread sanitizer hold the main
    // thread for over a minute while other tests draw windows.
    let deadline = ContinuousClock.now + .seconds(300)
    while !condition() {
        if ContinuousClock.now >= deadline { throw ModelTestFailure.deadline(line) }
        try await Task.sleep(for: .milliseconds(1))
    }
}

@MainActor @Test func realEngineStreamFromEmptyFolderToSavedRow() async throws {
    let h = try Harness(); defer { h.cleanup() }
    let clock = TestClock()
    let stream = EngineStream { CaptureEngine.demoWithTestClock(listener: $0, clock: clock) }
    defer { try? stream.shutdown() }
    let time = ModelTime()
    let model = CaptureModel(stream: stream, facts: h.facts, cues: h.feedback, announcements: h.feedback,
        home: h.home, support: h.support, defaults: h.defaults, now: { time.now })
    #expect(model.state == .choosingPlace)
    model.choosePlace(); try await eventually { model.state == .ready }
    model.createCollection(name: "Synthetic stream", rows: [NewItem(code: "SYN-STREAM", name: nil, alternateCode: nil, alternateName: nil)])
    try await eventually { model.rows.count == 1 }
    model.connectDemo(); try await eventually { clock.advance(nanoseconds: 0); return model.device == .connected }
    model.start(); try await eventually { model.state == .capturing(.waiting) }
    for accepted: UInt8 in 1...3 {
        let scheduled = clock.scheduledTasks()
        model.press(); try await eventually { model.state == .capturing(.scanning) }
        try await eventually { clock.scheduledTasks() >= scheduled + 2 }
        clock.advance(nanoseconds: 1_500_000_000)
        if accepted < 3 { try await eventually { model.accepted == accepted && model.state == .capturing(.waiting) } }
    }
    try await eventually { model.state == .capturing(.review) }
    #expect(model.rows[0].state == .pending)
    time.now += .milliseconds(500)
    model.primaryAction()
    try await eventually { model.state == .finished }
    #expect(model.rows[0].state == .captured); #expect(model.rows[0].color != nil)
    #expect(h.feedback.cues == [.sampleAccepted, .sampleAccepted, .sampleAccepted, .rowSaved])
    var quit: Bool?; model.requestQuit { quit = $0 }; try await eventually { quit != nil }; #expect(quit == true)
    try stream.shutdown()
    // Reopening through a fresh engine proves that the confirmed color came from a saved row.
    let reopenedStream = EngineStream { CaptureEngine.demoWithTestClock(listener: $0, clock: TestClock()) }
    defer { try? reopenedStream.shutdown() }
    let reopened = CaptureModel(stream: reopenedStream, facts: h.facts, cues: h.feedback, announcements: h.feedback,
        home: h.home, support: h.support, defaults: h.defaults)
    try await eventually { reopened.state == .ready }
    reopened.loadCollection(try #require(reopened.collections.first?.id))
    try await eventually { reopened.rows.count == 1 }
    #expect(reopened.rows[0].color == model.rows[0].color)
    #expect(reopened.rows[0].state == .captured)
}

@MainActor @Test func switchingFilesClearsThePreviousCollection() throws {
    let h = try Harness(); defer { h.cleanup() }; h.ready()
    h.model.openOther(h.home.appendingPathComponent("other.sqlite"))
    h.model.consume(.fileReady(path: h.home.appendingPathComponent("other.sqlite").path, collections: []))
    #expect(h.model.collection == nil); #expect(h.model.rows.isEmpty)
    #expect(!h.model.resumeAvailable); #expect(h.model.currentRow == nil); #expect(!h.model.canStart)
}

@MainActor @Test func lateSuccessfulCommandsDoNotLeaveQuitting() throws {
    let h = try Harness(); defer { h.cleanup() }; h.ready()
    var results: [Bool] = []
    h.model.requestQuit { results.append($0) }
    h.model.consume(.fileReady(path: h.model.suggestedPath.path, collections: []))
    #expect(h.model.state == .quitting)
    h.model.consume(.collectionLoaded(collection: collection(), rows: [row(1)], resumeAvailable: false))
    #expect(h.model.state == .quitting)
    h.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
    #expect(h.model.state == .quitting)
    var duplicate: Bool?; h.model.requestQuit { duplicate = $0 }; #expect(duplicate == false)
    h.model.consume(.rowSaved(row: 1, color: color, spread: nil, nextRow: nil))
    #expect(h.model.rows[0].color == color); #expect(h.model.state == .quitting)
    h.model.consume(.captureComplete(collection: 1, captured: 1, elapsedMs: 3000, chainCaptured: 1))
    #expect(h.model.state == .quitting); #expect(results.isEmpty)
    h.model.consume(.readyToQuit); #expect(results == [true])
}

@Test func calibrationVariantsAndResumeSentencesMatchApprovedCopy() throws {
    let device = try copyTable("device-management")
    let e21 = try #require(device["E21"])
    for entry in [Copy.calibrationDue, Copy.calibrationUnknown] {
        #expect(e21[0].contains("\"\(entry.headline)\"")); #expect(e21[1].contains("\"\(entry.body)\""))
    }
    let capture = try copyTable("capture-mode")
    let e25 = try #require(capture["E25"]?[1])
    #expect(e25.contains("Everything the app confirmed is safe."))
    #expect(Copy.resumeBody(captured: 1, setAside: 1, pending: 1, code: "A") ==
        "1 scanned, 1 set aside, 1 to go. Everything the app confirmed is safe. You'll start again at A.")
    #expect(e25.contains("You'll start again at ⟨code⟩."))
    #expect(try #require(capture["E2"]?[0]).contains(Copy.emptyHeadline))
}

@MainActor @Test func aFailedSaveSoundsAndSpeaksOnce() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.start()
    h.model.consume(.saveRefused(row: 1, cause: .noRoom, outcome: .notSaved))
    h.model.consume(.halted(cause: .save))
    #expect(h.feedback.cues == [.stopped])
    #expect(h.feedback.announcements.count == 1)
    #expect(h.model.notice?.headline == TemporaryCopy.save(.noRoom, outcome: .notSaved))
}

@MainActor @Test func theSimulatedSignOutlastsTheDeviceInASession() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.start()
    h.model.consume(.halted(cause: .disconnected)); h.model.consume(.disconnected)
    #expect(h.model.device == .none)
    #expect(h.model.demoInUse)
    let idle = try Harness(); defer { idle.cleanup() }
    idle.ready(); idle.model.connectDemo(); idle.model.consume(.disconnected)
    #expect(!idle.model.demoInUse)
}

@MainActor @Test func aStoppedEngineNeverHoldsAQuitOpen() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.start()
    var answers: [Bool] = []
    h.model.requestQuit { answers.append($0) }
    h.model.consume(.fatal)
    #expect(answers == [true])
}

@MainActor @Test func openingAFileShowsTheUnfinishedCollectionFirst() throws {
    let h = try Harness(); defer { h.cleanup() }
    let done = CollectionSummary(id: 1, name: "Done", total: 2, captured: 2, resumeAvailable: false)
    let unfinished = CollectionSummary(id: 2, name: "Unfinished", total: 2, captured: 1, resumeAvailable: true)
    h.model.consume(.fileReady(path: h.model.suggestedPath.path, collections: [done, unfinished]))
    #expect(h.engine.calls == ["load:2"])
    h.model.consume(.fileReady(path: h.model.suggestedPath.path, collections: [done]))
    #expect(h.engine.calls.last == "load:1")
}

@MainActor @Test func aNewCollectionJoinsTheSidebarOnce() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.ready(count: 2)
    #expect(h.model.collections.map(\.name) == ["Synthetic"])
    #expect(h.model.collections.map(\.total) == [2])
    h.model.consume(.collectionLoaded(collection: collection(), rows: [row(1), row(2)], resumeAvailable: false))
    #expect(h.model.collections.count == 1)
}

@MainActor @Test func sleepingMidScanGoesBackToWaiting() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.start(); h.model.consume(.triggerAccepted(connection: 1, operation: 2))
    #expect(h.model.state == .capturing(.scanning))
    h.model.consume(.samplesDiscarded(row: 1, count: 3, reason: .sleep))
    #expect(h.model.state == .capturing(.waiting))
}

@MainActor @Test func nothingCrossesAStartOrALoadUnderWay() throws {
    let h = try Harness(); defer { h.cleanup() }
    h.ready(); h.model.connectDemo(); h.model.consume(.connected(connection: 1, state: deviceState))
    h.model.start(); h.model.start(); h.model.loadCollection(1)
    #expect(h.engine.calls.filter { $0 == "start:1" }.count == 1)
    #expect(!h.engine.calls.contains("load:1"))
    #expect(!h.model.canStart && !h.model.canChooseCollection)
    h.model.consume(.captureRefused(reason: .locked))
    #expect(h.model.canStart && h.model.canChooseCollection)
    h.model.loadCollection(1); h.model.start()
    #expect(h.engine.calls.last == "load:1")
    h.model.consume(.collectionRefused(reason: .notFound))
    #expect(h.model.canStart)
}

@MainActor @Test func aMissingFileLeavesAWayToChooseANewPlace() throws {
    let h = try Harness(remembered: true); defer { h.cleanup() }
    h.model.consume(.fileRefused(path: "/tmp/gone.sqlite", reason: .missing))
    #expect(h.model.notice?.actions.contains(Copy.chooseFolder) == true)
    #expect(!h.engine.calls.contains { $0.hasPrefix("create:") })
    h.model.choosePlace(h.root)
    #expect(h.engine.calls.last?.hasPrefix("create:") == true)
}

@MainActor @Test func aLateAnswerNeverUndoesAQuit() throws {
    for event: EngineEvent in [.fileRefused(path: "/tmp/a.sqlite", reason: .missing), .createRefused(reason: .noRoom),
        .preflightReport(report: PreflightReport(battery: .block, calibration: .pass, authorization: .notApplicableSimulated,
            storage: .pass, mutedAudio: false))] {
        let h = try Harness(); defer { h.cleanup() }
        h.ready(); h.model.requestQuit { _ in }
        h.model.consume(event)
        #expect(h.model.state == .quitting)
    }
}

@MainActor @Test func haltClearsPendingAnswerAndFileReadyClearsPreflight() throws {
    let h = try Harness(); defer { h.cleanup() }; h.ready()
    h.model.loadCollection(1)
    #expect(h.model.waitingForAnswer)
    h.model.consume(.halted(cause: .disconnected))
    #expect(!h.model.waitingForAnswer)
    h.model.consume(.preflightReport(report: PreflightReport(battery: .warn, calibration: .pass,
        authorization: .notApplicableSimulated, storage: .warn, mutedAudio: true)))
    #expect(h.model.preflight != nil)
    h.model.consume(.fileReady(path: h.model.suggestedPath.path, collections: []))
    #expect(h.model.preflight == nil)
    #expect(h.model.readinessNotices.isEmpty)
}

@MainActor @Test func realEngineRefusedSaveKeepsThePendingRowAndFailureNotice() async throws {
    let h = try Harness(); defer { h.cleanup() }
    let clock = TestClock()
    let stream = EngineStream { CaptureEngine.demoWithTestClock(listener: $0, clock: clock) }
    defer { try? stream.shutdown() }
    let time = ModelTime()
    let model = CaptureModel(stream: stream, facts: h.facts, cues: h.feedback, announcements: h.feedback,
        home: h.home, support: h.support, defaults: h.defaults, now: { time.now })
    model.choosePlace(); try await eventually { model.state == .ready }
    model.createCollection(name: "Refused fixture", rows: [
        NewItem(code: "SYN-1", name: nil, alternateCode: nil, alternateName: nil)
    ])
    try await eventually { model.rows.count == 1 }
    model.connectDemo(); try await eventually { clock.advance(nanoseconds: 0); return model.device == .connected }
    model.start(); try await eventually { model.scanAvailable }
    let locker = Process(), input = Pipe(), output = Pipe()
    locker.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    locker.arguments = ["-u", "-c", "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute('BEGIN IMMEDIATE'); print('locked', flush=True); sys.stdin.read(); c.rollback()", model.suggestedPath.path]
    locker.standardInput = input; locker.standardOutput = output
    defer {
        try? input.fileHandleForWriting.close()
        if locker.isRunning { locker.waitUntilExit() }
    }
    for accepted: UInt8 in 1...3 {
        let scheduled = clock.scheduledTasks()
        model.press(); try await eventually { model.state == .capturing(.scanning) }
        try await eventually { clock.scheduledTasks() >= scheduled + 2 }
        if accepted == 3 {
            try locker.run()
            #expect(String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).contains("locked"))
        }
        clock.advance(nanoseconds: 1_500_000_000)
        if accepted < 3 { try await eventually { model.accepted == accepted } }
    }
    try await eventually { model.state == .capturing(.review) }
    time.now += .milliseconds(500)
    model.saveAndContinue()
    try await eventually { model.state == .halted }
    #expect(model.notice?.id.hasPrefix("save.locked.") == true)
    #expect(model.notice?.headline.contains(TemporaryCopy.notSaved) == true)
    #expect(model.currentRowID == model.rows[0].id)
    #expect(model.rows[0].state == .pending)
    #expect(model.rows[0].color == nil)
    #expect(!h.feedback.cues.contains(.rowSaved))
}

@MainActor @Test func saveHaltAlsoClearsAnAwaitedAnswer() throws {
    let h = try Harness(); defer { h.cleanup() }; h.ready()
    h.model.loadCollection(1)
    #expect(h.model.waitingForAnswer)
    h.model.consume(.saveRefused(row: 1, cause: .noRoom, outcome: .notSaved))
    h.model.consume(.halted(cause: .save))
    #expect(!h.model.waitingForAnswer)
}

@MainActor @Test func reviewRetakeAndPrimaryActionKeepSamplePlaces() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    #expect(h.model.samples.count == 3)
    for n: UInt8 in 1...3 {
        h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3))
    }
    #expect(h.model.state == .capturing(.review))
    #expect(h.model.scanAvailable)
    #expect(h.model.samples.allSatisfy { $0 != nil })
    #expect(h.feedback.cues == [.sampleAccepted, .sampleAccepted, .sampleAccepted])
    #expect(h.feedback.announcements.last?.text == "Sample 3 of 3. Check the samples, then save and continue.")
    h.time.now += .milliseconds(500)
    h.model.press(); #expect(h.engine.calls.last == "press")
    h.model.primaryAction(); #expect(h.engine.calls.last == "save:1")
    h.model.retake(2); #expect(h.engine.calls.last == "retake:1:2")
    h.model.consume(.sampleRetaken(row: 1, index: 2, accepted: 2, needed: 3))
    #expect(h.model.samples.map { $0 != nil } == [true, false, true])
    #expect(h.model.state == .capturing(.waiting)); #expect(h.model.accepted == 2)
    #expect(h.feedback.announcements.last?.text == "Sample 2 removed. Scan it again.")
    h.model.primaryAction(); #expect(h.engine.calls.last == "press")
    h.model.consume(.sampleAccepted(row: 1, index: 2, color: color, accepted: 3, needed: 3))
    h.model.consume(.samplesDiscarded(row: 1, count: 3, reason: .sleep))
    #expect(h.model.samples.map { $0 != nil } == [false, false, false])
    #expect(h.model.accepted == 0)
}

@MainActor @Test func oneSampleReviewAndHaltsResetAllPlaces() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    for count: UInt8 in [1, 3] {
        h.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: count))
        #expect(h.model.samples.count == Int(count)); #expect(h.model.accepted == 0)
        for index in 1...count { h.model.consume(.sampleAccepted(row: 1, index: index, color: color, accepted: index, needed: count)) }
        #expect(h.model.state == .capturing(.review))
        h.time.now += .milliseconds(500)
        h.model.primaryAction(); #expect(h.engine.calls.last == "save:1")
        h.model.consume(.halted(cause: .disconnected))
        #expect(h.model.accepted == 0 && h.model.samples.allSatisfy { $0 == nil })
        #expect(!h.model.scanAvailable)
    }
}

@MainActor @Test func sampleColorsStayInTheirOwnPlacesAfterRetake() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    let colors: [RowColor] = (1...4).map { index in
        let n = Double(index)
        return RowColor(l: n * 20, a: n * 5, b: n * 10, c: n * 12,
                        h: n * 30, xyz: [n * 10, n * 5, n], outsideSrgb: false)
    }
    for n: UInt8 in 1...3 {
        h.model.consume(.sampleAccepted(row: 1, index: n, color: colors[Int(n) - 1], accepted: n, needed: 3))
    }
    #expect(h.model.samples == colors.prefix(3).map(Optional.some))
    h.model.retake(2)
    #expect(h.engine.calls.last == "retake:1:2")
    h.model.consume(.sampleRetaken(row: 1, index: 2, accepted: 2, needed: 3))
    #expect(h.model.samples == [colors[0], nil, colors[2]])
    h.model.consume(.sampleAccepted(row: 1, index: 2, color: colors[3], accepted: 3, needed: 3))
    #expect(h.model.samples == [colors[0], colors[3], colors[2]])
}

@MainActor @Test func saveRefusalAndHaltEmptyEverySamplePlace() throws {
    for event: EngineEvent in [.saveRefused(row: 1, cause: .noRoom, outcome: .notSaved), .halted(cause: .disconnected)] {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        for n: UInt8 in 1...3 {
            h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3))
        }
        h.model.consume(event)
        #expect(h.model.accepted == 0)
        #expect(h.model.samples == [nil, nil, nil])
    }
}

@MainActor @Test func everyDiscardAnnouncesTheSamplesItLetsGo() throws {
    for reason: DiscardReason in [.sleep, .halted, .ended] {
        for count: UInt8 in 0...3 {
            let h = try Harness(); defer { h.cleanup() }; h.start()
            if count > 0 {
                for n in 1...count {
                    h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3))
                }
            }
            let before = h.feedback.announcements.count
            h.model.consume(.samplesDiscarded(row: 1, count: count, reason: reason))
            #expect(h.model.accepted == 0)
            #expect(h.model.samples == [nil, nil, nil])
            if count > 0 {
                #expect(h.feedback.announcements.count == before + 1)
                #expect(h.feedback.announcements.last?.text == "\(count) \(count == 1 ? "sample" : "samples") on SYN-1 let go")
            } else { #expect(h.feedback.announcements.count == before) }
        }
    }
}

@MainActor @Test func saveLockoutRejectsDoublePressUntilHalfASecond() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    for n: UInt8 in 1...3 {
        h.model.primaryAction()
        #expect(h.engine.calls.last == "press")
        h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3))
    }
    h.time.now += .milliseconds(500)
    h.model.primaryAction()
    #expect(h.engine.calls.last == "save:1")
    h.model.consume(.savingRow(row: 1))
    h.model.primaryAction()
    #expect(h.engine.calls.last == "press")
    h.model.consume(.rowSaved(row: 1, color: color, spread: nil, nextRow: 2))
    let before = h.engine.calls.count
    h.model.primaryAction()
    #expect(h.engine.calls.count == before)
    #expect(h.feedback.cues.last == .pressRejected)
    h.time.now += .milliseconds(499)
    h.model.press()
    #expect(h.engine.calls.count == before)
    #expect(h.feedback.cues.suffix(2) == [.pressRejected, .pressRejected])
    h.time.now += .milliseconds(1)
    h.model.press()
    #expect(h.engine.calls.count == before + 1)
    #expect(h.engine.calls.last == "press")
    h.model.consume(.sampleAccepted(row: 2, index: 1, color: color, accepted: 1, needed: 3))
    h.model.press()
    #expect(h.engine.calls.count == before + 2)
}

@Suite @MainActor struct CaptureActionsTests {
    @Test func lastSampleLocksSaveForHalfASecond() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        for n: UInt8 in 1...3 { h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3)) }
        let before = h.engine.calls.count
        h.time.now += .milliseconds(490)
        h.model.saveAndContinue()
        #expect(h.engine.calls.count == before)
        #expect(h.feedback.cues.last == .pressRejected)
        #expect(h.feedback.announcements.last?.text == TemporaryCopy.lockout)
        h.time.now += .milliseconds(10)
        h.model.primaryAction()
        #expect(h.engine.calls.last == "save:1")
    }
    @Test func cancellingEndKeepsTwoSamples() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        for n: UInt8 in 1...2 { h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3)) }
        let before = h.engine.calls.count
        h.model.offerEnd()
        #expect(h.model.confirmation?.id == "Capture.E23")
        h.model.cancelConfirmation()
        #expect(h.model.accepted == 2)
        #expect(h.model.samples == [color, color, nil])
        #expect(h.engine.calls.count == before)
    }
    @Test func sleepDiscardPersistsUntilAcceptedTrigger() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.samplesDiscarded(row: 1, count: 2, reason: .sleep))
        #expect(h.model.discardNotice?.headline == "2 samples on SYN-1 let go")
        #expect(h.feedback.cues == [.samplesDiscarded])
        #expect(h.feedback.announcements.last?.text == "2 samples on SYN-1 let go")
        h.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: true))
        h.model.consume(.triggerRejected(reason: .paused))
        #expect(h.model.discardNotice != nil)
        h.model.consume(.triggerAccepted(connection: 1, operation: 2))
        #expect(h.model.discardNotice == nil)
    }
    @Test func zeroDiscardIsSilent() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.samplesDiscarded(row: 1, count: 0, reason: .ended))
        #expect(h.model.discardNotice == nil)
        #expect(h.feedback.cues.isEmpty && h.feedback.announcements.isEmpty)
    }
    @Test func recentsComeOnlyFromSavesAndFlagRemovesThem() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start(); h.ready(count: 6)
        for id: Int64 in 1...6 { h.model.consume(.rowSaved(row: id, color: color, spread: nil, nextRow: nil)) }
        #expect(h.model.recents.map(\.id) == [6, 5, 4, 3, 2])
        #expect(h.model.selection == nil)
        h.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 6, code: "SYN-6", name: nil, settled: false, latestCause: .flaggedAfterCapture, attempts: 1, samplesKept: 0)]))
        #expect(h.model.recents.map(\.id) == [5, 4, 3, 2])
        #expect(h.model.rows.last?.state == .setAside)
        h.model.consume(.sessionSummary(collection: 1, captured: 5, elapsedMs: 5000, chainCaptured: 5))
        #expect(h.model.recents.count == 4)
        h.model.showInCollection(5)
        #expect(h.model.selection == 5)
        h.model.closeFinished()
        #expect(h.model.recents.isEmpty)
    }
    @Test func reviewStateAndSettledMarksFollowEvents() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        let aside = SetAsideRow(itemId: 1, code: "SYN-1", name: "Synthetic 1", settled: true, latestCause: .skippedMidSet, attempts: 2, samplesKept: 1)
        h.model.consume(.reviewListChanged(rows: [aside]))
        h.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        #expect(h.model.place == .review && h.model.currentRow == nil)
        #expect(h.model.reviewRows == [aside])
        #expect(h.model.rows[0].settled)
        #expect(h.feedback.announcements.last?.text == TemporaryCopy.review)
    }
    @Test func numberedAnswersMatchOnlyTheirOwnAction() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        var entries: [CaptureActionResult] = []
        h.model.onAction = { entries.append($0) }
        h.model.pause(); h.model.resume()
        h.model.consume(.commandAnswered(number: 2, rejection: .notPaused))
        h.model.consume(.commandAnswered(number: 1, rejection: nil))
        h.model.consume(.commandAnswered(number: 1, rejection: nil))
        #expect(entries.count == 2)
        #expect(entries[0].action == .resume && entries[0].rejection == .notPaused)
        #expect(entries[1].action == .pause && !entries[1].ignored)
    }
    @Test func shortcutsNeedCaptureFocusAndHaveNoBareLettersOrSpace() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        #expect(Set(h.model.shortcuts.map(\.key)).isSuperset(of: ["Return", "Command-Right Arrow", "Command-Delete", "Command-Period", "Shift-Command-E"]))
        for shortcut in h.model.shortcuts {
            #expect(shortcut.requiresCaptureFocus)
            #expect(shortcut.key != "Space" && shortcut.key != " ")
            #expect(shortcut.key == "Return" || shortcut.key.contains("Command-"))
        }
        let before = h.engine.calls.count
        h.model.performShortcut("Return", captureFocused: false)
        #expect(h.engine.calls.count == before)
    }
    @Test func earlySummaryStaysUntilDoneAndSingularFinishIsCorrect() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.sessionSummary(collection: 1, captured: 1, elapsedMs: 4500, chainCaptured: 1))
        #expect(h.model.state == .finished)
        #expect(h.model.finishedNotice?.headline == TemporaryCopy.ended)
        h.model.closeFinished(); h.start()
        h.model.consume(.captureComplete(collection: 1, captured: 1, elapsedMs: 4500, chainCaptured: 1))
        #expect(h.model.finishedNotice?.headline.contains("1 swatch in") == true)
        #expect(h.model.finishedNotice?.headline.contains("1 swatches") == false)
    }
}


@Suite @MainActor struct CaptureEventTests {
    @Test func queueWriteMovesToAFreshSampleSet() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.sampleAccepted(row: 1, index: 1, color: color, accepted: 1, needed: 3))
        h.model.consume(.savingRow(row: 1))
        h.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: false))
        #expect(h.model.state == .capturing(.waiting))
        #expect(h.model.samples == [nil, nil, nil] && h.model.accepted == 0)
    }
    @Test func pauseNoticeDoesNotRepeatAnOldDiscard() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.samplesDiscarded(row: 1, count: 1, reason: .paused))
        h.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: true))
        #expect(h.model.pausedNotice?.body.contains("1 sample") == true)
        h.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: false))
        h.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: true))
        #expect(h.model.pausedNotice?.body.contains("1 sample") == false)
    }
    @Test func flagUnchangedUsesBothApprovedVariants() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.flagUnchanged(row: 1, reason: .stillWaiting))
        #expect(h.model.notice?.headline == "SYN-1 is still waiting in the queue")
        #expect(h.model.notice?.body == "You'll come back to it when the queue comes round. There's nothing here to flag.")
        #expect(h.feedback.announcements.last?.text == h.model.notice?.headline)
        h.model.consume(.flagUnchanged(row: 1, reason: .alreadySetAside))
        #expect(h.model.notice?.headline == "SYN-1 is already set aside")
        #expect(h.model.notice?.body == "The swatch you just left is waiting for you at the end. There's nothing here to flag.")
        #expect(h.feedback.cues.isEmpty)
    }
    @Test func globalSaveRefusalDoesNotNameRowZero() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.saveRefused(row: 0, cause: .noRoom, outcome: .notSaved))
        #expect(h.model.state == .halted)
        #expect(h.model.notice?.headline == TemporaryCopy.save(.noRoom, outcome: .notSaved))
        #expect(h.feedback.cues == [.stopped])
    }
    @Test func retakeRemainsAvailableInTheLastSampleLockout() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        for n: UInt8 in 1...3 { h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3)) }
        h.model.retake(2)
        #expect(h.engine.calls.last == "retake:1:2")
        h.model.primaryAction()
        #expect(h.feedback.cues.last == .pressRejected)
        #expect(h.feedback.announcements.last?.text == TemporaryCopy.lockout)
    }
    @Test func leaveOffersSendOnlyWhenConfirmed() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 1, code: "SYN-1", name: nil, settled: false, latestCause: .skippedMidSet, attempts: 1, samplesKept: 1)]))
        h.model.consume(.captureStateChanged(place: .review, currentRow: 1, paused: false))
        let before = h.engine.calls.count
        h.model.offerLeaveSetAside(1)
        #expect(h.model.confirmation?.id == "Capture.E27")
        #expect(h.model.confirmation?.body.contains("note") == false)
        h.model.cancelConfirmation()
        h.model.offerLeaveAllSetAside()
        #expect(h.model.confirmation?.id == "Capture.E39")
        #expect(h.engine.calls.count == before)
        h.model.confirm()
        #expect(h.engine.calls.count == before + 1)
        #expect(h.model.confirmation == nil)
    }
}

@Suite @MainActor struct CaptureLeftoverTests {
    @Test func aRefusedSkipSoundsAndSpeaks() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.commandRejected(reason: .scanInFlight))
        #expect(h.feedback.cues == [.pressRejected])
        #expect(h.feedback.announcements.last?.text == TemporaryCopy.rejected(.scanInFlight))
    }
    @Test func anotherFileClearsWhatTheLastOneShowed() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.rowSaved(row: 1, color: color, spread: nil, nextRow: 2))
        h.model.consume(.samplesDiscarded(row: 2, count: 1, reason: .paused))
        h.model.showInCollection(1); h.model.offerEnd()
        #expect(h.model.confirmation != nil && !h.model.recents.isEmpty)
        h.model.consume(.fileReady(path: "/synthetic/other.sqlite", collections: []))
        #expect(h.model.recents.isEmpty && h.model.selection == nil)
        #expect(h.model.discardNotice == nil && h.model.confirmation == nil)
    }
    @Test func aStopWithdrawsTheEndOffer() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.offerEnd()
        h.model.consume(.halted(cause: .disconnected))
        #expect(h.model.confirmation == nil)
    }
}
@Suite @MainActor struct CaptureQuestionTests {
    @Test(arguments: ["Return", "Command-Right Arrow", "Command-Delete", "Command-Period"])
    func nothingHappensBehindAQuestion(_ key: String) throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.offerEnd()
        let calls = h.engine.calls.count
        h.model.performShortcut(key, captureFocused: true)
        #expect(h.engine.calls.count == calls)
        #expect(h.feedback.cues == [.pressRejected])
        #expect(h.feedback.announcements.last?.text == TemporaryCopy.answerFirst)
        #expect(h.model.confirmation != nil)
    }
    @Test func returnOutsideASessionIsAnOrdinaryKey() throws {
        let h = try Harness(); defer { h.cleanup() }; h.ready(count: 2)
        var reported = 0; h.model.onAction = { _ in reported += 1 }
        h.model.performShortcut("Return", captureFocused: false)
        #expect(h.model.shortcutNotice == nil && reported == 0)
    }
    @Test func tryAgainGoesBackToThatSwatch() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 2, code: "SYN-2", name: nil, settled: false, latestCause: .flaggedDamaged, attempts: 1, samplesKept: 1)]))
        h.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        h.model.offerLeaveSetAside(2)
        #expect(h.model.confirmation != nil)
        let calls = h.engine.calls.count
        h.model.tryLeftSwatchAgain()
        #expect(h.model.confirmation == nil && h.engine.calls.count == calls + 1)
    }
    @Test func doneReadsTheCollectionAgainAndKeepsTheSelection() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.sessionSummary(collection: 1, captured: 1, elapsedMs: 1000, chainCaptured: 1))
        h.model.showInCollection(1)
        let calls = h.engine.calls.count
        h.model.closeFinished()
        #expect(h.engine.calls.count == calls + 1 && h.model.state == .ready)
        #expect(h.model.selection == 1)
    }
}
@Suite @MainActor struct CaptureCopyTests {
    @Test func reviewEndOfferNamesTheNextPendingSwatch() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        h.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 1, code: "SYN-1", name: nil, settled: false, latestCause: .skippedMidSet, attempts: 1, samplesKept: 1)]))
        h.model.consume(.captureStateChanged(place: .review, currentRow: 1, paused: false))
        h.model.offerEnd()
        #expect(h.model.confirmation?.body.hasSuffix("Your next session picks up at SYN-2.") == true)
        #expect(h.model.confirmation?.actions == ["End session", "Review the set-aside swatches", "Keep scanning"])
    }
    @Test func noteFreeLeaveVariantsMatchTheCopyFile() throws {
        let table = try copyTable("capture-mode")
        let one = try #require(table["E27"])
        #expect(TemporaryCopy.leaveOne("SYN").headline == one[0].replacingOccurrences(of: "⟨code⟩", with: "SYN"))
        #expect(TemporaryCopy.leaveOne("SYN").body == one[1].replacingOccurrences(of: "Add a note if you like — missing, or damaged. ", with: ""))
        let all = try #require(table["E39"])
        #expect(TemporaryCopy.leaveAll(2, dropped: 2, code: "SYN").body == all[1]
            .replacingOccurrences(of: "Add one note for all of them if you like. ", with: "")
            .replacingOccurrences(of: "⟨dropped⟩", with: "2").replacingOccurrences(of: "⟨code⟩", with: "SYN"))
    }
    @Test func zeroOrMissingBlanksDoNotLeaveSentencesBehind() {
        let body = Copy.endBody(dropped: 0, code: nil, deferred: 0, next: "SYN")
        #expect(!body.contains("samples") && !body.contains("0 swatches"))
        #expect(body.hasSuffix("Your next session picks up at SYN."))
        #expect(!TemporaryCopy.leaveAll(2, dropped: 0, code: nil).body.contains("samples"))
        #expect(Copy.pausedBody(captured: 0, deferred: 0, pending: 0, code: nil, dropped: 0) == "The trigger is off while you're paused.")
    }
    @Test func causeLabelsMatchTheRequiredLabels() {
        #expect(TemporaryCopy.cause(.skippedMidSet) == "Skipped mid-set")
        #expect(TemporaryCopy.cause(.flaggedDamaged) == "Flagged as missing or damaged")
        #expect(TemporaryCopy.cause(.flaggedAfterCapture) == "Flagged after capture")
    }
}

@Suite @MainActor struct CaptureSavingTests {
    @Test func anUnchangedSnapshotDoesNotFinishASave() throws {
        let h = try Harness(); defer { h.cleanup() }; h.start()
        for n: UInt8 in 1...3 { h.model.consume(.sampleAccepted(row: 1, index: n, color: color, accepted: n, needed: 3)) }
        h.model.consume(.savingRow(row: 1))
        h.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: false))
        #expect(h.model.state == .capturing(.saving))
        #expect(!h.model.canMove && !h.model.canPause && !h.model.canEnd)
        h.model.consume(.rowSaved(row: 1, color: color, spread: nil, nextRow: 2))
        #expect(h.model.state == .capturing(.waiting))
    }
}

@MainActor @Test func savingIsNotWaitingForScriptInput() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    #expect(h.model.scriptWaiting)
    h.model.consume(.savingRow(row: 1))
    #expect(!h.model.scriptWaiting)
}

@MainActor @Test func scanInFlightRefusalWasNotWaitingForScriptInput() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    var results: [CaptureActionResult] = []
    h.model.onAction = { results.append($0) }
    h.model.press()
    h.model.consume(.commandAnswered(number: 1, rejection: .scanInFlight))
    #expect(results.count == 1)
    #expect(results.first?.waiting == false)
    #expect(results.first?.rejection == .scanInFlight)
}

@MainActor @Test func interactionRecordingWaitsForPause() throws {
    let h = try Harness(); defer { h.cleanup() }; h.start()
    #expect(!h.model.canRecordInteractions)
    h.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: true))
    #expect(h.model.canRecordInteractions)
    h.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: false))
    #expect(!h.model.canRecordInteractions)
}
