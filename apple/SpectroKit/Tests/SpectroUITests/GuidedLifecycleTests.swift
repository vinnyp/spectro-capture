#if DEBUG
import Foundation
import SpectroCore
import SystemSeamsTesting
import Testing
@testable import SpectroUI

@MainActor private final class GuidedEngineFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-ending-\(UUID())")
    let suite = "GuidedEnding.\(UUID())"
    let clock = TestClock()
    let time = ViewTime()
    let stream: EngineStream
    let model: CaptureModel
    let guide: GuidedRun
    init() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let stream = EngineStream { [clock] in CaptureEngine.demoWithTestClock(listener: $0, clock: clock) }
        self.stream = stream
        model = CaptureModel(stream: stream, facts: FixedMachineFacts(freeBytes: 2_000_000_000, outputMuted: false),
            cues: RecordingCuePlayer(), announcements: RecordingAnnouncer(), home: root, support: root,
            defaults: defaults, now: { [time] in time.now })
        guide = GuidedRun(model: model, home: root, defaults: defaults, now: { [time] in time.now }, wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func until(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(300)
        while !predicate(), ContinuousClock.now < deadline { clock.advance(nanoseconds: 0); await Task.yield() }
        try #require(predicate(), "step \(guide.step), state \(model.state), message \(guide.message ?? "none")")
    }
    func sample() async throws {
        let count = model.accepted, scheduled = clock.scheduledTasks()
        model.press()
        try await until { model.state == .capturing(.scanning) && clock.scheduledTasks() >= scheduled + 2 }
        clock.advance(nanoseconds: 1_500_000_000); time.now += .milliseconds(1500)
        try await until { model.accepted == count + 1 }
    }
    func cleanup() {
        try? stream.engine.shutdown()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor struct GuidedLifecycleTests {
    @Test(arguments: [false, true]) func abandonEndsBeforeTheOwnersFileReopens(_ saving: Bool) async throws {
        let f = try GuidedEngineFixture(); defer { f.cleanup() }
        f.model.choosePlace(f.root)
        try await f.until { f.model.state == .ready }
        let owner = try #require(f.model.path)
        f.guide.start(1)
        try await f.until { f.guide.step == 1 && f.model.canStart }
        f.model.start()
        if saving {
            try await f.until { f.guide.step == 2 }
            for _ in 0..<3 { try await f.sample() }
            f.time.now += .milliseconds(500)
            let consumed = f.model.onConsumed
            f.model.onConsumed = { event in
                if case .savingRow = event { f.guide.abandon() }
                consumed(event)
            }
            f.model.saveAndContinue()
        } else { f.guide.abandon() }
        try await f.until { f.guide.returning }
        #expect(f.guide.finished.isEmpty)
        #expect(!f.guide.saveFailed)
        f.guide.goBack()
        try await f.until { f.model.state == .ready && f.model.path == owner }
        #expect(f.model.notice == nil)
    }

    @Test func reopeningOnlySetAsideWorkStartsInReview() async throws {
        let f = try GuidedEngineFixture(); defer { f.cleanup() }
        f.model.choosePlace(f.root)
        try await f.until { f.model.state == .ready }
        let path = try #require(f.model.path)
        f.model.createCollection(name: "Synthetic review", rows: [NewItem(code: "SYN-001", name: nil, alternateCode: nil, alternateName: nil)])
        try await f.until { f.model.rows.count == 1 }
        f.model.connectDemo()
        try await f.until { f.model.canStart }
        f.model.start()
        try await f.until { f.model.state.isCapturing }
        try await f.sample()
        f.model.skip()
        try await f.until { f.model.place == .review && !f.model.reviewRows.isEmpty }
        f.model.end()
        try await f.until { f.model.state == .finished }
        try f.stream.engine.openFile(path: path.path, lock: f.root.appendingPathComponent("reopen-owner").path)
        try await f.until { f.model.state == .ready && f.model.rows.first?.state == .setAside }
        f.model.start()
        try await f.until { f.model.state.isCapturing && f.model.place == .review && !f.model.reviewRows.isEmpty }
        #expect(!f.model.reviewRows.isEmpty)
    }
}
#endif
