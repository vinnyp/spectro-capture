#if DEBUG
import Foundation
import Testing
import SpectroCore
@testable import SpectroUI

@MainActor struct GuidedPressTests {
    @Test func acknowledgementKeepsPressContext() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        let pressed = f.time.now
        f.model.performShortcut("Return", captureFocused: true)
        f.time.now += .seconds(2)
        f.model.consume(.triggerAccepted(connection: 1, operation: 1))
        f.model.consume(.commandAnswered(number: 1, rejection: nil))
        #expect(results.count == 1)
        #expect(results.first?.input == "key")
        #expect(results.first?.pressedAt == pressed)
        #expect(results.first?.waiting == true)
        f.model.skip()
        f.model.consume(.commandAnswered(number: 2, rejection: .scanInFlight))
        #expect(results.last?.input == "pointer")
        #expect(results.last?.waiting == false)
    }

    @Test func pointerAndKeyNameTheSameAction() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        f.model.press(); f.model.consume(.commandAnswered(number: 1, rejection: nil))
        f.model.performShortcut("Return", captureFocused: true)
        f.model.consume(.commandAnswered(number: 2, rejection: nil))
        #expect(results.map(\.action) == [.trigger(row: 2), .trigger(row: 2)])
        #expect(results.map(\.input) == ["pointer", "key"])
    }

    @Test func guardsAndLockoutsReportOnce() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        f.model.skip(); f.model.retake(1)
        #expect(results.count == 2)
        #expect(results.allSatisfy { $0.ignored })
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: false))
        f.model.consume(.sampleAccepted(row: 2, index: 3, color: ViewFixture.color, accepted: 3, needed: 3))
        f.model.performShortcut("Return", captureFocused: true)
        #expect(results.count == 3)
        #expect(results.last?.waiting == false)
        f.time.now += .milliseconds(500)
        f.model.performShortcut("Return", captureFocused: false)
        #expect(results.last?.waiting == true)
        #expect(results.last?.surface == "collection")
    }

    @Test func guardedOffersReportEveryPress() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        f.model.offerLeaveSetAside(2); f.model.offerLeaveAllSetAside()
        #expect(results.count == 2)
        #expect(results.allSatisfy { $0.ignored })
    }

    @Test func movesDeduplicateSelection() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        var moves: [CaptureMove] = []
        f.model.onMove = { moves.append($0) }
        f.model.showInCollection(2)
        f.model.selectRow(2)
        f.model.selectRow(3)
        f.model.selectRow(3)
        f.model.scrolled()
        #expect(moves.map(\.action) == ["recents", "selection", "scroll"])
    }
}
#endif

#if DEBUG
@MainActor struct InteractionRecorderTests {
    @Test func refusalKeepsBatchAndAcknowledgementKeepsNewEntries() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        var writes: [(UInt64, [Interaction])] = []
        let recorder = InteractionRecorder(model: f.model, version: .takeover, now: { f.time.now }, wait: neverGuideDeadline, write: {
            writes.append(($0, $1))
        })
        recorder.append(kind: "run_started")
        recorder.flush()
        #expect(writes.count == 1)
        // The file keeps one time format, with milliseconds.
        #expect(writes[0].1[0].recordedAt.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z/) != nil)
        recorder.append(kind: "move", action: "selection")
        recorder.answered(number: writes[0].0, refusal: .store)
        #expect(recorder.entries.count == 2)
        recorder.flush()
        #expect(writes[1].1.count == 2)
        recorder.append(kind: "move", action: "scroll")
        recorder.answered(number: writes[1].0, refusal: nil)
        #expect(recorder.entries.count == 1)
        #expect(recorder.entries.first?.action == "scroll")
    }

    @Test func writesWaitForPauseAndOutstandingCommands() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var writes = 0
        let recorder = InteractionRecorder(model: f.model, version: .liveCollection, now: { f.time.now }, wait: neverGuideDeadline, write: { _, _ in writes += 1 })
        recorder.append(kind: "run_started")
        f.model.press()
        recorder.flush()
        #expect(writes == 0)
        f.model.consume(.triggerAccepted(connection: 1, operation: 1))
        f.model.consume(.commandAnswered(number: 1, rejection: nil))
        recorder.flush()
        #expect(writes == 0)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        recorder.flush()
        #expect(writes == 1)
    }
}
#endif

#if DEBUG
@MainActor struct GuidedScriptTests {
    @Test func scriptUsesExactWordsAndPausedResume() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let guide = GuidedRun(model: f.model, home: f.root, defaults: UserDefaults(suiteName: f.suite)!, now: { f.time.now },
            wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        #expect(GuidedRun.instructions.count == 18)
        #expect(GuidedRun.instructions[6] == "Scan SC-005, re-take sample 2, then save it")
        #expect(guide.needed(for: 8, version: .takeover) == ["pause"])
        #expect(guide.needed(for: 8, version: .liveCollection).isEmpty)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        #expect(guide.needed(for: 9, version: .takeover) == ["scan", "save", "resume"])
        #expect(!guide.canStart)
    }
}
#endif

#if DEBUG
extension InteractionRecorderTests {
    @Test func drainWaitsForAcknowledgementAndRefusalDoesNotSpin() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        var writes: [UInt64] = [], done = false
        let recorder = InteractionRecorder(model: f.model, version: .takeover, wait: neverGuideDeadline, write: { number, _ in writes.append(number) })
        recorder.append(kind: "run_started")
        recorder.drain { _ in done = true }
        #expect(!done && writes.count == 1)
        recorder.consumed(.interactionsAnswered(number: writes[0], refusal: .store))
        #expect(!done && writes.count == 1 && recorder.entries.count == 1)
        recorder.flush()
        #expect(writes.count == 2)
        recorder.consumed(.interactionsAnswered(number: writes[1], refusal: nil))
        #expect(done && recorder.entries.isEmpty)
    }

    @Test func completeSetAndSaveBlockWrites() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var writes = 0
        let recorder = InteractionRecorder(model: f.model, version: .takeover, wait: neverGuideDeadline, write: { _, _ in writes += 1 })
        recorder.append(kind: "run_started")
        f.model.consume(.sampleAccepted(row: 2, index: 3, color: ViewFixture.color, accepted: 3, needed: 3))
        recorder.flush(); #expect(writes == 0)
        f.model.consume(.savingRow(row: 2))
        recorder.flush(); #expect(writes == 0)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        recorder.flush(); #expect(writes == 1)
    }
}

extension GuidedPressTests {
    @Test func uiOnlyControlsHaveTheirOwnNames() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        f.model.start()
        #expect(results.count == 1)
        #expect(results.first?.control == "start")
        #expect(results.first?.ignored == true)
        f.capturing(); f.model.offerEnd()
        let count = results.count
        f.model.keepScanning()
        #expect(results.count == count + 1)
        #expect(results.last?.control == "keep_scanning")
        #expect(f.model.confirmation == nil)
    }
}
#endif

#if DEBUG
extension InteractionRecorderTests {
    @Test func drainDeadlineKeepsUnacknowledgedEntries() async {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let wake = AsyncStream<Void>.makeStream()
        var done = false
        var saved: Bool?
        let recorder = InteractionRecorder(model: f.model, version: .takeover,
            wait: { for await _ in wake.stream { break }; try Task.checkCancellation() }, write: { _, _ in })
        recorder.append(kind: "run_started")
        recorder.drain { saved = $0; done = true }
        #expect(!done)
        wake.continuation.yield(())
        let limit = ContinuousClock.now + .seconds(300)
        while !done, ContinuousClock.now < limit { await Task.yield() }
        #expect(done && saved == false && recorder.entries.count == 1)
        wake.continuation.finish()
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test func lookupCountsOnlyAChoiceMadeAfterTheInstruction() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = GuidedRun(model: f.model, home: f.root, defaults: UserDefaults(suiteName: f.suite)!, now: { f.time.now },
            wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        guide.start(1)
        f.model.consume(.fileReady(path: f.model.path!.path, collections: []))
        f.model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 1, name: "Synthetic", samplesPerRow: 3,
            scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: nil), rows: (1...12).map {
                LoadedRow(id: Int64($0), position: Int64($0), code: String(format: "SC-%03d", $0),
                    name: nil, state: .pending, settled: false, color: nil)
            }, resumeAvailable: false))
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.model.consume(.rowSaved(row: 1, color: ViewFixture.color, spread: nil, nextRow: 2))
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3))
        func aside(_ id: Int64) -> SetAsideRow {
            SetAsideRow(itemId: id, code: String(format: "SC-%03d", id), name: nil,
                settled: false, latestCause: .flaggedDamaged, attempts: 1, samplesKept: 1)
        }
        f.model.consume(.reviewListChanged(rows: [aside(2)]))
        f.model.consume(.reviewListChanged(rows: [aside(2), aside(3)]))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 5, paused: false))
        f.model.retake(2); f.model.consume(.commandAnswered(number: 1, rejection: nil))
        f.model.selectRow(1)
        f.model.consume(.rowSaved(row: 5, color: ViewFixture.color, spread: nil, nextRow: 6))
        #expect(guide.step == 8)
        #expect(f.model.selection == nil)
        f.model.selectRow(1)
        #expect(guide.step == 9)
    }
}
#endif

#if DEBUG
extension GuidedPressTests {
    @Test func pointerSurfaceIsCapturedBeforeAcknowledgement() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        f.model.onSurface("collection") { f.model.chooseReview(2) }
        f.model.consume(.commandAnswered(number: 1, rejection: .notInReview))
        #expect(results.count == 1)
        #expect(results.first?.surface == "collection")
        #expect(results.first?.input == "pointer")
    }
}
#endif

#if DEBUG
extension InteractionRecorderTests {
    @Test(arguments: [false, true]) func lateAnswerStaysBeforeTheStepItEnded(_ advanceTime: Bool) {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        var written: [Interaction] = []
        let recorder = InteractionRecorder(model: f.model, version: .takeover, now: { f.time.now }, wait: neverGuideDeadline,
            write: { _, entries in written = entries })
        recorder.step = 11
        recorder.append(kind: "step_started")
        let press = CaptureActionResult(action: .pause, ignored: false, reason: nil, currentRow: 2, rejection: nil,
            input: "key", pressedAt: f.time.now, step: 11)
        if advanceTime { f.time.now += .milliseconds(1) }
        recorder.append(kind: "step_ended")
        recorder.step = 12; recorder.append(kind: "step_started")
        recorder.append(kind: "press", action: "pause", press: press)
        recorder.flush()
        #expect(written.map(\.kind) == ["step_started", "press", "step_ended", "step_started"])
        #expect(written.map(\.elapsedMs) == written.map(\.elapsedMs).sorted())
    }
}
#endif

#if DEBUG
extension GuidedPressTests {
    @Test func doneAndAnUnavailableConfirmationStillReport() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        f.model.consume(.captureComplete(collection: 1, captured: 2, elapsedMs: 1000, chainCaptured: 0))
        f.model.closeFinished()
        #expect(results.last?.control == "done")
        #expect(results.last?.ignored == false)
        f.model.confirm()
        #expect(results.count == 2)
        #expect(results.last?.control == "confirm")
        #expect(results.last?.ignored == true)
    }
}
#endif

#if DEBUG
extension GuidedPressTests {
    @Test func aPressRefusedDuringSavingWasNotWaiting() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        f.model.consume(.savingRow(row: 2))
        f.time.now += .milliseconds(500)
        f.model.performShortcut("Return", captureFocused: true)
        f.model.consume(.commandAnswered(number: 1, rejection: .saving))
        #expect(results.count == 1 && results[0].waiting == false)
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3))
        f.time.now += .milliseconds(500)
        f.model.skip()
        f.model.consume(.commandAnswered(number: 2, rejection: .saving))
        #expect(results.count == 2 && results[1].waiting == false)
    }
}

extension GuidedScriptTests {
    @Test func everyStepsNeededActionsMatchTheScript() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let guide = GuidedRun(model: f.model, home: f.root, defaults: UserDefaults(suiteName: f.suite)!,
            wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        let expected = [[], ["scan", "save"], ["scan", "save"], ["flag"], ["scan", "skip"], ["skip"],
                        ["scan", "retake", "save"], [], ["scan", "save"], ["scan", "flag"], ["scan", "pause"],
                        [], ["scan", "save"], ["end_session"], ["scan", "save"], [], [], []]
        for paused in [false, true] {
            f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: paused))
            for version in [SeamVersion.takeover, .liveCollection] {
                for step in 1...18 {
                    let actions = step == 8 && version == .takeover ? ["pause"] : expected[step - 1]
                    #expect(guide.needed(for: step, version: version) == actions + (paused ? ["resume"] : []))
                }
            }
        }
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test func abandoningAStartEndsTheSessionWhenItArrives() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = GuidedRun(model: f.model, home: f.root, defaults: UserDefaults(suiteName: f.suite)!,
            wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        guide.start(1)
        #expect(guide.instruction == "Preparing the run…")
        guide.abandon()
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        #expect(!guide.returning)
        #expect(f.engine.commands.last == .end)
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    private func prepared(_ f: ViewFixture,
                          wait: @escaping @Sendable () async throws -> Void = neverGuideDeadline,
                          recorderWait: @escaping @Sendable () async throws -> Void = neverGuideDeadline) -> GuidedRun {
        let guide = GuidedRun(model: f.model, home: f.root, defaults: UserDefaults(suiteName: f.suite)!,
            wait: wait, recorderWait: recorderWait)
        guide.start(1)
        f.model.consume(.fileReady(path: f.model.path!.path, collections: []))
        f.model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 1, name: "Synthetic", samplesPerRow: 3,
            scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: nil), rows: (1...12).map {
                LoadedRow(id: Int64($0), position: Int64($0), code: String(format: "SC-%03d", $0),
                    name: nil, state: .pending, settled: false, color: nil)
            }, resumeAvailable: false))
        return guide
    }

    @Test(arguments: [false, true]) func unrecoverableScriptMistakesOfferAbandon(_ missedRetake: Bool) {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.model.consume(.rowSaved(row: 1, color: ViewFixture.color, spread: nil, nextRow: 2))
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3))
        func aside(_ id: Int64) -> SetAsideRow {
            SetAsideRow(itemId: id, code: String(format: "SC-%03d", id), name: nil,
                settled: false, latestCause: .skippedMidSet, attempts: 1, samplesKept: 1)
        }
        f.model.consume(.reviewListChanged(rows: [aside(2)]))
        if missedRetake {
            f.model.consume(.reviewListChanged(rows: [aside(2), aside(3)]))
            f.model.consume(.captureStateChanged(place: .queue, currentRow: 5, paused: false))
            #expect(guide.step == 7)
            f.model.consume(.rowSaved(row: 5, color: ViewFixture.color, spread: nil, nextRow: 6))
        } else {
            #expect(guide.step == 5)
            f.model.consume(.captureStateChanged(place: .queue, currentRow: 4, paused: false))
        }
        #expect(guide.instruction == "This run cannot be finished. Abandon it and start it again.")
        if !missedRetake {
            // The swatch's own state can arrive after the next one is current.
            f.model.consume(.reviewListChanged(rows: [aside(2), aside(3)]))
            #expect(guide.step == 6 && guide.instruction != "This run cannot be finished. Abandon it and start it again.")
        }
        guide.abandon()
        #expect(f.engine.commands.last == .end)
    }

    @Test func preparationKeepsAnAlreadyConnectedDevice() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.captureComplete(collection: 1, captured: 1, elapsedMs: 0, chainCaptured: 0))
        let count = f.engine.calls.filter { $0 == "connect:demo" }.count
        let guide = prepared(f)
        #expect(guide.step == 1)
        #expect(f.engine.calls.filter { $0 == "connect:demo" }.count == count)
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test func endingRetriesAfterTheSaveRefusesIt() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.model.consume(.savingRow(row: 1))
        guide.abandon()
        #expect(f.engine.commands == [.end])
        let sounds = f.cues.records.count, announcements = f.announcements.records.count
        f.model.consume(.commandAnswered(number: 1, rejection: .saving))
        f.model.consume(.commandRejected(reason: .saving))
        #expect(f.cues.records.count == sounds && f.announcements.records.count == announcements)
        #expect(f.engine.commands == [.end])
        f.model.consume(.rowSaved(row: 1, color: ViewFixture.color, spread: nil, nextRow: 2))
        #expect(f.engine.commands == [.end, .end])
        #expect(!guide.returning)
    }

    @Test func anEndingDeadlineAlwaysOffersReturn() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let wake = GuideDeadline(), recording = GuideDeadline()
        let guide = prepared(f, wait: { try await wake.wait() }, recorderWait: { try await recording.wait() })
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        guide.abandon()
        wake.release()
        let deadline = ContinuousClock.now + .seconds(300)
        while guide.message != "Saving the run…", ContinuousClock.now < deadline { await Task.yield() }
        recording.release()
        while !guide.returning, ContinuousClock.now < deadline { await Task.yield() }
        #expect(guide.returning && !guide.active)
        #expect(f.engine.commands == [.end])
    }

    @Test func aRunOwnsItsLayoutUntilTheOwnerGoesBack() throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        #expect(guide.layoutVersion(fallback: .liveCollection) == .takeover)
        var write: UInt64?
        f.engine.record = { number, _ in write = number }
        guide.abandon()
        #expect(!guide.returning)
        #expect(guide.layoutVersion(fallback: .liveCollection) == .takeover)
        f.model.consume(.interactionsAnswered(number: try #require(write), refusal: nil))
        #expect(guide.returning)
        #expect(guide.layoutVersion(fallback: .liveCollection) == .takeover)
        guide.goBack()
        #expect(guide.layoutVersion(fallback: .liveCollection) == .liveCollection)
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test(arguments: [false, true]) func aFailedRunSaveCanBeRetriedWithoutFinishingEarly(_ lateAnswer: Bool) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let wake = GuideDeadline()
        let guide = prepared(f, recorderWait: { try await wake.wait() })
        var saved = false, batches: [[Interaction]] = [], pending: UInt64 = 0
        f.engine.record = { number, entries in
            batches.append(entries)
            pending = number
            if !lateAnswer || saved { f.model.consume(.interactionsAnswered(number: number, refusal: saved ? nil : .store)) }
        }
        func aside(_ id: Int64, settled: Bool = false) -> SetAsideRow {
            SetAsideRow(itemId: id, code: String(format: "SC-%03d", id), name: nil,
                settled: settled, latestCause: .flaggedDamaged, attempts: 1, samplesKept: 1)
        }
        func save(_ id: Int64, next: Int64?) {
            f.model.consume(.rowSaved(row: id, color: ViewFixture.color, spread: nil, nextRow: next))
        }
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        save(1, next: 2); save(2, next: 3)
        f.model.consume(.reviewListChanged(rows: [aside(2)]))
        f.model.consume(.reviewListChanged(rows: [aside(2), aside(3)]))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 5, paused: false))
        f.model.retake(2); f.model.consume(.commandAnswered(number: 1, rejection: nil))
        save(5, next: 6); f.model.showInCollection(1); save(6, next: 7)
        f.model.consume(.reviewListChanged(rows: [aside(2), aside(3), aside(7)]))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 8, paused: false))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 8, paused: true))
        f.model.showInCollection(6)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 8, paused: false))
        save(8, next: 9)
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        save(2, next: nil)
        f.model.consume(.reviewListChanged(rows: [aside(3, settled: true), aside(7)]))
        f.model.consume(.captureComplete(collection: 1, captured: 5, elapsedMs: 0, chainCaptured: 0))
        #expect(guide.step == 18)
        f.model.showInCollection(2)
        wake.release()
        let deadline = ContinuousClock.now + .seconds(300)
        while !guide.returning, ContinuousClock.now < deadline { await Task.yield() }
        #expect(guide.returning && guide.saveFailed)
        #expect(guide.finished.isEmpty)
        #expect(guide.message == "Run not saved. Try saving again, or repeat this run.")
        let retained = try #require(batches.last)
        saved = true
        if lateAnswer { f.model.consume(.interactionsAnswered(number: pending, refusal: nil)) }
        else { guide.saveRun() }
        #expect(guide.finished == [1] && !guide.saveFailed)
        if !lateAnswer { #expect(batches.last?.count == retained.count) }
        else { #expect(batches.flatMap { $0 }.filter { $0.kind == "run_finished" }.count == 1) }
        #expect(batches.last?.last?.kind == "run_finished")
    }
}
#endif

#if DEBUG
extension InteractionRecorderTests {
    @Test func everyDrainCompletionIsAnsweredOnce() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        var number: UInt64 = 0, answers: [Int] = []
        let recorder = InteractionRecorder(model: f.model, version: .takeover, wait: neverGuideDeadline, write: { number = $0; _ = $1 })
        recorder.append(kind: "run_started")
        recorder.drain { _ in answers.append(1) }
        recorder.drain { _ in answers.append(2) }
        recorder.consumed(.interactionsAnswered(number: number, refusal: nil))
        recorder.consumed(.interactionsAnswered(number: number, refusal: nil))
        #expect(answers == [1, 2])
    }
}
extension GuidedScriptTests {
    @Test func refusedEndFromAHaltReturnsToTheOwner() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.model.consume(.halted(cause: .fileMoved))
        f.engine.record = { number, _ in f.model.consume(.interactionsAnswered(number: number, refusal: nil)) }
        guide.abandon()
        f.model.consume(.commandAnswered(number: f.engine.commandNumbers.last!, rejection: .needsReopen))
        f.model.consume(.commandRejected(reason: .needsReopen))
        #expect(guide.returning && !guide.active && !guide.saveFailed)
    }

    @Test func quitWhileEndingAnswersBothCompletions() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        var write: UInt64 = 0, quits: [Bool] = []
        f.engine.record = { number, _ in write = number }
        guide.abandon()
        f.model.consume(.commandAnswered(number: 1, rejection: nil))
        f.model.consume(.sessionSummary(collection: 1, captured: 0, elapsedMs: 0, chainCaptured: 0))
        f.model.requestQuit { quits.append($0) }
        f.model.consume(.interactionsAnswered(number: write, refusal: nil))
        f.model.consume(.readyToQuit)
        #expect(guide.returning && quits == [true])
    }

    @Test func quitDuringSaveRetriesPauseAndWritesTheRecord() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.model.consume(.savingRow(row: 1))
        var written: [Interaction] = [], done = false
        f.engine.record = { number, entries in
            written += entries
            f.model.consume(.interactionsAnswered(number: number, refusal: nil))
        }
        f.model.beforeQuit { done = true }
        f.model.consume(.commandAnswered(number: 1, rejection: .saving))
        f.model.consume(.commandRejected(reason: .saving))
        f.model.consume(.rowSaved(row: 1, color: ViewFixture.color, spread: nil, nextRow: 2))
        #expect(f.engine.commands == [.pause, .pause])
        f.model.consume(.commandAnswered(number: 2, rejection: nil))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        #expect(done && !written.isEmpty && guide.active)
    }

    @Test func settingAsideTheWrongFlaggedSwatchStrandsStepFour() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        for id: Int64 in 1...2 { f.model.consume(.rowSaved(row: id, color: ViewFixture.color, spread: nil, nextRow: id + 1)) }
        f.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 3, code: "SC-003", name: nil,
            settled: false, latestCause: .skippedMidSet, attempts: 1, samplesKept: 1)]))
        #expect(guide.step == 4)
        #expect(guide.instruction == "This run cannot be finished. Abandon it and start it again.")
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test func finishingWithoutReviewStrandsStepFourteen() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        func aside(_ id: Int64, settled: Bool = false) -> SetAsideRow {
            SetAsideRow(itemId: id, code: String(format: "SC-%03d", id), name: nil,
                settled: settled, latestCause: .flaggedDamaged, attempts: 1, samplesKept: 1)
        }
        func save(_ id: Int64, next: Int64?) {
            f.model.consume(.rowSaved(row: id, color: ViewFixture.color, spread: nil, nextRow: next))
        }
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        save(1, next: 2); save(2, next: 3)
        f.model.consume(.reviewListChanged(rows: [aside(2)]))
        f.model.consume(.reviewListChanged(rows: [aside(2), aside(3)]))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 5, paused: false))
        f.model.retake(2); f.model.consume(.commandAnswered(number: 1, rejection: nil))
        save(5, next: 6); f.model.showInCollection(1); save(6, next: 7)
        f.model.consume(.reviewListChanged(rows: [aside(2), aside(3), aside(7)]))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 8, paused: false))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 8, paused: true))
        f.model.showInCollection(6)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 8, paused: false))
        save(8, next: 9)
        #expect(guide.step == 14)
        f.model.consume(.captureComplete(collection: 1, captured: 5, elapsedMs: 0, chainCaptured: 0))
        #expect(guide.step == 14)
        #expect(guide.instruction == "This run cannot be finished. Abandon it and start it again.")
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test(arguments: [false, true]) func anUnwritableHaltStillOffersTheWayBack(_ deadline: Bool) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let ending = GuideDeadline(), recording = GuideDeadline()
        let guide = prepared(f, wait: { try await ending.wait() }, recorderWait: { try await recording.wait() })
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.engine.record = { number, _ in f.model.consume(.interactionsAnswered(number: number, refusal: .needsReopen)) }
        f.model.consume(.halted(cause: .fileMoved))
        guide.abandon()
        if deadline { ending.release() }
        else {
            f.model.consume(.commandAnswered(number: f.engine.commandNumbers.last!, rejection: .needsReopen))
            f.model.consume(.commandRejected(reason: .needsReopen))
        }
        let limit = ContinuousClock.now + .seconds(300)
        while guide.message != "Saving the run…", ContinuousClock.now < limit { await Task.yield() }
        try #require(guide.message == "Saving the run…")
        recording.release()
        while !guide.returning, ContinuousClock.now < limit { await Task.yield() }
        #expect(guide.returning && guide.saveFailed && !guide.active)
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test func aHaltAfterTheEndingDeadlineStillAllowsReturn() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let wake = GuideDeadline()
        let guide = prepared(f, wait: { try await wake.wait() })
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.engine.record = { number, _ in f.model.consume(.interactionsAnswered(number: number, refusal: nil)) }
        guide.abandon(); wake.release()
        let limit = ContinuousClock.now + .seconds(300)
        while guide.message != "Saving the run…", ContinuousClock.now < limit { await Task.yield() }
        try #require(guide.message == "Saving the run…")
        f.model.consume(.commandAnswered(number: f.engine.commandNumbers.last!, rejection: .needsReopen))
        f.model.consume(.commandRejected(reason: .needsReopen))
        f.model.consume(.halted(cause: .fileMoved))
        #expect(guide.returning && !guide.saveFailed)
    }
}
#endif

#if DEBUG
extension GuidedScriptTests {
    @Test func acceptedEndSnapshotNeverSendsAnotherEnd() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        guide.abandon()
        f.model.consume(.commandAnswered(number: 1, rejection: nil))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 1, paused: false))
        #expect(f.engine.commands == [.end])
    }

    @Test(arguments: [false, true]) func failedEndWritesWithoutPausing(_ needsReopen: Bool) {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        var written = 0
        f.engine.record = { number, entries in
            written += entries.count
            f.model.consume(.interactionsAnswered(number: number, refusal: nil))
        }
        guide.abandon()
        let sounds = f.cues.records.count, announcements = f.announcements.records.count
        f.model.consume(.commandAnswered(number: 1, rejection: needsReopen ? .needsReopen : nil))
        f.model.consume(.commandRejected(reason: needsReopen ? .needsReopen : .endNotSaved))
        #expect(guide.returning && written > 0 && !guide.saveFailed)
        #expect(f.cues.records.count == sounds && f.announcements.records.count == announcements)
        var quit = false
        f.model.beforeQuit { quit = true }
        #expect(quit && f.engine.commands == [.end])
    }

    @Test func lateRecordAnswerClearsSaveFailure() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let wake = GuideDeadline()
        let guide = prepared(f, recorderWait: { try await wake.wait() })
        var write: UInt64 = 0
        f.engine.record = { number, _ in write = number }
        guide.abandon(); wake.release()
        let limit = ContinuousClock.now + .seconds(300)
        while !guide.returning, ContinuousClock.now < limit { await Task.yield() }
        try #require(guide.saveFailed)
        f.model.consume(.interactionsAnswered(number: write, refusal: nil))
        #expect(!guide.saveFailed && guide.message == "Run abandoned")
    }
    @Test func lateStartDuringSavingGetsANewEndingDeadline() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let ending = GuideDeadlines(), recording = GuideDeadlines()
        let guide = prepared(f, wait: { try await ending.wait() }, recorderWait: { try await recording.wait() })
        var write: UInt64 = 0
        f.engine.record = { number, _ in write = number }
        guide.abandon()
        let limit = ContinuousClock.now + .seconds(300)
        while await ending.count < 1, ContinuousClock.now < limit { await Task.yield() }
        while await recording.count < 1, ContinuousClock.now < limit { await Task.yield() }
        try #require(guide.message == "Saving the run…")
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        try #require(guide.message == "Ending the run…")
        f.model.consume(.interactionsAnswered(number: write, refusal: nil))
        #expect(f.engine.commands == [.end])
        while await ending.count < 2, ContinuousClock.now < limit { await Task.yield() }
        try #require(await ending.count == 2)
        await ending.release(1)
        while await recording.count < 2, ContinuousClock.now < limit { await Task.yield() }
        try #require(await recording.count == 2)
        await recording.release(1)
        while !guide.returning, ContinuousClock.now < limit { await Task.yield() }
        #expect(guide.returning)
    }

    @Test func quitAfterFailedEndWritesWithoutAPauseOrDeadline() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let guide = prepared(f)
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 3))
        f.model.end()
        f.model.consume(.commandAnswered(number: 1, rejection: nil))
        let sounds = f.cues.records.count
        f.model.consume(.commandRejected(reason: .endNotSaved))
        #expect(f.cues.records.count == sounds + 1)
        var written = 0, done = false
        f.engine.record = { number, entries in
            written += entries.count
            f.model.consume(.interactionsAnswered(number: number, refusal: nil))
        }
        f.model.beforeQuit { done = true }
        #expect(done && written > 0 && guide.active)
        #expect(f.engine.commands == [.end])
    }

}
#endif
