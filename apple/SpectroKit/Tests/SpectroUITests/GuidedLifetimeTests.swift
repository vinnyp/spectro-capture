#if DEBUG
import Foundation
import SpectroCore
import SystemSeamsTesting
import Testing
@testable import SpectroUI

@MainActor @Suite(.serialized) struct GuidedLifetimeTests {
    @Test(arguments: [false, true]) func quitAndAbandonFlushBeforeLeaving(_ quitting: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-lifetime-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "GuidedLifetimeTests.\(UUID())", clock = TestClock(), time = ViewTime()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let stream = EngineStream { CaptureEngine.demoWithTestClock(listener: $0, clock: clock) }
        defer { try? stream.shutdown() }
        let model = CaptureModel(stream: stream, facts: FixedMachineFacts(freeBytes: 2_000_000_000, outputMuted: false),
            cues: RecordingCuePlayer(), announcements: RecordingAnnouncer(), home: root, support: root,
            defaults: defaults, now: { time.now })
        let guide = GuidedRun(model: model, home: root, defaults: defaults, now: { time.now }, wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        func until(_ predicate: () -> Bool) async throws {
            let limit = ContinuousClock.now + .seconds(300)
            while !predicate(), ContinuousClock.now < limit { clock.advance(nanoseconds: 0); await Task.yield() }
            try #require(predicate())
        }
        guide.start(1)
        #expect(!guide.canStart)
        try await until { model.canStart }
        let file = try #require(model.path)
        model.start(); try await until { guide.step == 2 }
        let scheduled = clock.scheduledTasks()
        model.press(); try await until { model.state == .capturing(.scanning) && clock.scheduledTasks() >= scheduled + 2 }
        clock.advance(nanoseconds: 1_500_000_000); time.now += .milliseconds(1500)
        try await until { model.accepted == 1 }
        if quitting {
            var allowed = false
            model.requestQuit { allowed = $0 }
            try await until { allowed }
        } else {
            guide.abandon(); try await until { guide.returning }
            #expect(guide.message == "Run abandoned")
            guide.goBack()
            #expect(model.state == .choosingPlace)
        }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/tally-seam-runs")
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", """
            import json, runpy, sys
            module = runpy.run_path(sys.argv[1])
            with module["read_file"](sys.argv[2]) as conn:
                print(json.dumps(dict(conn.execute("SELECT count(*) AS count, sum(action='scan') AS scans, sum(action='pause') AS pauses, max(kind='run_abandoned') AS abandoned FROM seam_interaction").fetchone())))
            """, script.path, file.path]
        let pipe = Pipe(); process.standardOutput = pipe
        try process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let values = try #require(JSONSerialization.jsonObject(with: data) as? [String: Int])
        #expect(try #require(values["count"]) > 2)
        #expect(values["scans"] == 1)
        #expect(values["pauses"] == 0)
        #expect(values["abandoned"] == (quitting ? 0 : 1))
    }

    @Test func repeatUsesANewDirectoryAndLeavesTheOriginalAlone() throws {
        let a = ViewFixture(), b = ViewFixture(); defer { a.cleanup(); b.cleanup() }
        a.ready(); b.ready()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = GuidedRun(model: a.model, home: a.root, defaults: UserDefaults(suiteName: a.suite)!, date: { date }, wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        let second = GuidedRun(model: b.model, home: a.root, defaults: UserDefaults(suiteName: b.suite)!, date: { date }, wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        first.start(1)
        let original = try #require(a.model.path)
        try Data("synthetic sentinel".utf8).write(to: original)
        second.start(1)
        #expect(b.model.path != original)
        #expect(try Data(contentsOf: original) == Data("synthetic sentinel".utf8))
        #expect(GuidedRun.versions == [.takeover, .liveCollection, .liveCollection, .takeover, .takeover, .liveCollection])
    }
}
#endif
