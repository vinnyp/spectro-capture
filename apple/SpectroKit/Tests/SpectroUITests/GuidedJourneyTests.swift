#if DEBUG
import AppKit
import Foundation
import SpectroCore
import SwiftUI
import SystemSeamsTesting
import Testing
@testable import SpectroUI

@MainActor @Suite(.serialized) struct GuidedJourneyTests {
    @Test func bothLayoutsCompleteAndTallyMatches() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-journey-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try await journey(root: root.appendingPathComponent("A"), number: 1, remembered: true)
        let b = try await journey(root: root.appendingPathComponent("B"), number: 2)
        let result = try tally([a.path, b.path, "--compare", a.path, b.path])
        #expect(result["comparison"] as? [String: Any] != nil)
        let comparison = try #require(result["comparison"] as? [String: Any])
        #expect(comparison["match"] as? Bool == true)
        let runs = try #require(result["runs"] as? [[String: Any]])
        #expect(runs.count == 2)
        #expect(runs.allSatisfy { $0["complete"] as? Bool == true && $0["slips"] as? Int == 0 })
        let lookups = runs.compactMap { $0["lookups"] as? [String: [String: Any]] }
        for step in ["12", "18"] {
            #expect(lookups[0][step]?["steps"] as? Int == 1)
            #expect(lookups[1][step]?["steps"] as? Int == 1)
        }
        #expect(lookups[0]["8"]?["steps"] as? Int == 2) // Pause, then choose the recent scan.
        #expect(lookups[1]["8"]?["steps"] as? Int == 1)
    }

    @Test(arguments: [1, 2]) func knownSlipsAreCountedAtTheirPressTime(_ number: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-slips-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try await journey(root: root, number: number, slips: true)
        let result = try tally([file.path])
        let runs = try #require(result["runs"] as? [[String: Any]])
        #expect(runs.first?["complete"] as? Bool == true)
        #expect(runs.first?["slips"] as? Int == 3)
    }

    @Test func scrollingAndSelectingAreTwoLookupInputs() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("seam-scroll-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await journey(root: root, number: 2, scrollingLookup: true)
    }

    private func tally(_ arguments: [String]) throws -> [String: Any] {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/tally-seam-runs")
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [script.path, "--json"] + arguments
        let pipe = Pipe(); process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        #expect(process.terminationStatus == 1, "\(String(decoding: data, as: UTF8.self))")
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func journey(root: URL, number: Int, slips: Bool = false, remembered: Bool = false, scrollingLookup: Bool = false) async throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "GuidedJourneyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = TestClock(), time = ViewTime()
        let stream = EngineStream { CaptureEngine.demoWithTestClock(listener: $0, clock: clock) }
        defer { try? stream.engine.shutdown() }
        let model = CaptureModel(stream: stream, facts: FixedMachineFacts(freeBytes: 2_000_000_000, outputMuted: false),
            cues: RecordingCuePlayer(), announcements: RecordingAnnouncer(), home: root, support: root,
            defaults: defaults, now: { time.now })
        let guide = GuidedRun(model: model, home: root, defaults: defaults, now: { time.now }, wait: neverGuideDeadline, recorderWait: neverGuideDeadline)
        var owner: URL?
        if remembered {
            model.choosePlace(root)
            let deadline = ContinuousClock.now + .seconds(300)
            while model.state != .ready, ContinuousClock.now < deadline { clock.advance(nanoseconds: 0); await Task.yield() }
            try #require(model.state == .ready)
            owner = model.path
        }
        guide.start(number)
        let version = GuidedRun.versions[number - 1]
        let host = ViewWindow(CaptureRootView(model: model, version: version).guidedRun(guide), height: 1000, keyWindow: true)
        defer { host.close() }
        func until(_ predicate: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(300)
            while !predicate(), ContinuousClock.now < deadline {
                clock.advance(nanoseconds: 0)
                await Task.yield()
            }
            try #require(predicate(), "step \(guide.step), state \(model.state)")
        }
        func draw() async { await host.settleAsync() }
        func button(_ id: String) async throws {
            await draw(); try #require(host.find(id) != nil, "Missing \(id) at step \(guide.step), state \(model.state), labels: \(host.labels)"); try host.press(id); await Task.yield()
        }
        func focusCapture() throws {
            let target = try #require(host.views(CaptureKeyTarget.Probe.self).first)
            host.window.makeFirstResponder(target)
        }
        func sample() async throws {
            let count = model.accepted, scheduled = clock.scheduledTasks()
            await draw()
            // Send the actual key through both layouts' app-level monitor.
            try await host.key()
            try await until { model.state == .capturing(.scanning) && clock.scheduledTasks() >= scheduled + 2 }
            time.now += .milliseconds(1500); clock.advance(nanoseconds: 1_500_000_000)
            try await until { model.accepted == count + 1 }
            #expect(host.window.firstResponder is CaptureKeyTarget.Probe)
        }
        func save(_ nextStep: Int) async throws {
            time.now += .milliseconds(500)
            let responder = host.window.firstResponder
            try await button("save")
            try await until { guide.step == nextStep }
            await draw()
            if nextStep != 16 { #expect(host.window.firstResponder === responder) }
            time.now += .milliseconds(500)
        }
        func scanSet(_ nextStep: Int) async throws {
            for _ in 0..<3 { try await sample() }
            try await save(nextStep)
        }
        func recent(_ code: String) async throws {
            let id = try #require(model.rows.first { $0.code == code }?.id)
            try await button("recent.\(id)")
        }
        try await until { model.canStart && guide.step == 1 }
        let runFile = try #require(model.path)
        #expect(defaults.string(forKey: CaptureModel.rememberedPathKey) == owner?.path)
        try await button("start"); try await until { guide.step == 2 }
        try await scanSet(3); try await scanSet(4)
        try await button("flag"); try await until { guide.step == 5 }
        try await sample(); try await button("skip"); try await until { guide.step == 6 }
        try await button("skip"); try await until { guide.step == 7 }
        try await sample(); try await sample()
        await draw(); try await host.key("2", code: 19, modifiers: .command)
        try await until { model.accepted == 1 }
        try await sample(); try await sample(); try await save(8)
        if version == .takeover { try await button("pause"); try await until { model.paused } }
        try await recent("SC-001"); try await until { guide.step == 9 }
        // The guide itself must not take focus as its instruction changes.
        #expect(!(host.window.firstResponder is NSButton))
        if slips {
            if version == .takeover {
                try await button("takeover.back"); await draw()
            } else {
                let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
                host.window.makeFirstResponder(table)
            }
            try await host.key(); try await host.key()
        }
        if model.paused {
            if !slips { try await button("takeover.back") }
            try await host.key(".", code: 47, modifiers: .command)
            try await until { !model.paused }
        }
        if slips && version == .liveCollection { try focusCapture() } // The slip deliberately moved focus into the table.
        try await scanSet(10)
        try await sample(); try await button("flag"); try await until { guide.step == 11 }
        try await sample()
        // Looking it up early must not stop the same choice counting once it is asked for.
        if version == .liveCollection && !slips { try await recent("SC-006") }
        try await button("pause"); try await until { guide.step == 12 }
        if scrollingLookup {
            if version == .takeover { try await button("takeover.show-collection") }
            model.move("scroll", surface: "collection")
            model.selectRow(try #require(model.rows.first { $0.code == "SC-006" }?.id))
        } else { try await recent("SC-006") }
        try await until { guide.step == 13 }
        if version == .takeover { try await button("takeover.back"); await draw() }
        if slips { try focusCapture(); try await host.key() }
        try await host.key(".", code: 47, modifiers: .command); try await until { !model.paused }
        try await scanSet(14)
        try await button("end-session"); try await button("confirmation.1")
        try await until { guide.step == 15 && model.place == .review }
        let second = try #require(model.rows.first { $0.code == "SC-002" }?.id)
        try await button("set-aside.scan.\(second)"); try await until { model.currentRowID == second }
        try await scanSet(16)
        let third = try #require(model.rows.first { $0.code == "SC-003" }?.id)
        try await button("set-aside.leave.\(third)"); try await button("confirmation.0")
        try await until { guide.step == 17 }
        try await button("set-aside.close-review"); try await until { guide.step == 18 }
        try await recent("SC-002"); try await until { guide.returning }
        #expect(guide.finished.contains(number))
        #expect(GuidedRun(model: model, home: root, defaults: defaults, wait: neverGuideDeadline, recorderWait: neverGuideDeadline).finished == [number], "A later launch still shows it done")
        try await button("seam-run.back")
        try await until { remembered ? model.state == .ready && model.path == owner : model.state == .choosingPlace }
        let persisted = try tally([runFile.path])
        if scrollingLookup {
            let rows = try #require(persisted["runs"] as? [[String: Any]])
            let lookups = try #require(rows[0]["lookups"] as? [String: [String: Any]])
            #expect(lookups["12"]?["steps"] as? Int == 2)
        }
        #expect((persisted["runs"] as? [[String: Any]])?.first?["complete"] as? Bool == true)
        #expect(defaults.string(forKey: CaptureModel.rememberedPathKey) == owner?.path)
        return runFile
    }
}
#endif
