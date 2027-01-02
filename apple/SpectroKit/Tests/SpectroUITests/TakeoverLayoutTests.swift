import AppKit
import SpectroCore
import SwiftUI
import Testing
@testable import SpectroUI

@Suite(.serialized) @MainActor struct TakeoverLayoutTests {
    @Test(arguments: [ColorScheme.light, .dark]) func sharedArrangement(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil).environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        #expect(host.find("capture-area") != nil)
        #expect(host.find("swatch-table") != nil)
        #expect(host.find("collections") != nil)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func takeoverUnmountsCollection(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil).environment(\.colorScheme, theme), width: 1000, height: 680)
        defer { host.close() }; await host.settleAsync()
        #expect(host.find("capture-area") != nil)
        #expect(host.find("swatch-table") == nil)
        #expect(host.find("collections") == nil)
        #expect(host.find("device.menu") == nil)
        #expect(host.views(NSTableView.self).isEmpty)
        #expect(host.views(CaptureKeys.Probe.self).count == 1)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func pausedVisitAndReturnNeverChangeSession(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 5000); f.capturing()
        f.model.consume(.rowSaved(row: 4500, color: ViewFixture.color, spread: nil, nextRow: 3))
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil).environment(\.colorScheme, theme)); defer { host.close() }
        await host.settleAsync()
        let recent = try #require(host.find("recent.4500"))
        #expect(host.text(recent, "accessibilityRole") != "AXButton")
        #expect(host.find("takeover.show-collection") == nil)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 3, paused: true)); await host.settleAsync()
        let before = f.engine.commands.count
        try host.press("recent.4500"); await host.settleAsync()
        #expect(f.model.selection == 4500)
        #expect(host.find("swatch-table") != nil)
        #expect(host.find("simulated") != nil)
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        let visible = table.rows(in: table.visibleRect)
        #expect(visible.location <= 4499 && visible.location + visible.length > 4499)
        #expect(host.find("collections") == nil)
        #expect(host.find("start") == nil)
        try host.press("takeover.back"); await host.settleAsync()
        #expect(f.model.paused && f.model.currentRowID == 3)
        #expect(f.engine.commands.count == before)
        try host.press("takeover.show-collection"); await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 3, paused: false)); await host.settleAsync()
        #expect(host.find("swatch-table") == nil)
        #expect(host.find("capture-area") != nil)
    }

    @Test(arguments: [false, true], [ColorScheme.light, .dark]) func endAndCompletionShowOneSummary(_ complete: Bool, _ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil).environment(\.colorScheme, theme)); defer { host.close() }
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3))
        f.model.selectRow(3)
        if complete { f.model.consume(.captureComplete(collection: 1, captured: 2, elapsedMs: 1000, chainCaptured: 1)) }
        else { f.model.consume(.sessionSummary(collection: 1, captured: 2, elapsedMs: 1000, chainCaptured: 1)) }
        await host.settleAsync()
        #expect(f.model.selection == nil)
        #expect(host.find("takeover") == nil)
        #expect(host.find("finished") != nil && host.find("swatch-table") != nil)
        #expect(host.find("recent.2") != nil)
        try host.press("recent.2"); await host.settleAsync()
        #expect(f.model.selection == 2)
        try host.press("done"); await host.settleAsync()
        #expect(host.find("recents") == nil)
        #expect(f.model.selection == 2)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func reviewReplacesScanningAndReturnsAfterSaveOrSkip(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 2, code: "B-002", name: nil,
            settled: false, latestCause: .skippedMidSet, attempts: 1, samplesKept: 1)]))
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil).environment(\.colorScheme, theme), keyWindow: true); defer { host.close() }
        await host.settleAsync()
        #expect(host.find("set-aside-list") != nil && host.find("capture-area") == nil)
        try host.press("set-aside.scan.2")
        f.model.consume(.captureStateChanged(place: .review, currentRow: 2, paused: false)); await host.settleAsync()
        #expect(host.find("set-aside-list") == nil)
        try await host.key(); #expect(f.engine.presses == 1)
        for saved in [false, true] {
            if saved {
                for n: UInt8 in 1...3 { f.model.consume(.sampleAccepted(row: 2, index: n, color: ViewFixture.color, accepted: n, needed: 3)) }
                f.time.now += .milliseconds(500); await host.settleAsync()
                try host.press("save")
                #expect(f.engine.commands.last == .save(row: 2))
                f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: nil))
            } else {
                try host.press("skip")
                #expect(f.engine.commands.last == .skip(row: 2))
            }
            f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false)); await host.settleAsync()
            #expect(host.find("set-aside-list") != nil && host.find("capture-area") == nil)
            f.model.consume(.captureStateChanged(place: .review, currentRow: 2, paused: false)); await host.settleAsync()
        }
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: true)); await host.settleAsync()
        #expect(host.find("set-aside.scan.2") == nil)
        #expect(host.find("set-aside.leave.2") == nil)
    }
}

@MainActor private func takeoverFive(_ f: ViewFixture) {
    f.ready()
    f.model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 1, name: "Studio samples", samplesPerRow: 5,
        scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: 7),
        rows: (1...12).map { LoadedRow(id: Int64($0), position: Int64($0), code: "B-\(String(format: "%03d", $0))",
            name: "A very long invented swatch name for the minimum window layout", state: .pending, settled: false, color: nil) }, resumeAvailable: false))
    f.capturing()
    f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 7, samplesNeeded: 5))
    for row: Int64 in 2...6 { f.model.consume(.rowSaved(row: row, color: ViewFixture.color, spread: nil, nextRow: 7)) }
    for n: UInt8 in 1...5 { f.model.consume(.sampleAccepted(row: 7, index: n, color: ViewFixture.color, accepted: n, needed: 5)) }
}

@MainActor struct TakeoverMinimumTests {
    @Test(arguments: [ColorScheme.light, .dark]) func fiveSamplesAndRecentsFit(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; takeoverFive(f)
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil).environment(\.colorScheme, theme), width: 1000, height: 680)
        defer { host.close() }; await host.settleAsync()
        for id in ["save", "skip", "flag", "pause", "end-session", "current-code"] +
            (1...5).flatMap({ ["sample.\($0)", "retake.\($0)"] }) + (2...6).map({ "recent.\($0)" }) {
            let element = try #require(host.find(id))
            let rect = try #require(element.value(forKey: "accessibilityFrame") as? NSValue).rectValue
            #expect(rect.width > 0 && rect.height > 0)
            #expect(host.window.frame.insetBy(dx: -1, dy: -1).contains(rect), "\(id): \(rect)")
        }
    }
    @Test(arguments: [ColorScheme.light, .dark]) func summaryRecentsKeepTheirReadableWidth(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; takeoverFive(f)
        f.model.consume(.sessionSummary(collection: 1, captured: 5, elapsedMs: 15000, chainCaptured: 5))
        let host = ViewWindow(CaptureRootView(model: f.model, version: .takeover, displayGamut: { nil }).environment(\.colorScheme, theme), width: 1000, height: 680)
        defer { host.close() }; await host.settleAsync()
        for row in 2...6 {
            let element = try #require(host.find("recent.\(row)"))
            let rect = try #require(element.value(forKey: "accessibilityFrame") as? NSValue).rectValue
            #expect(rect.width >= 96)
            #expect(host.window.frame.contains(rect))
        }
    }

}

extension TakeoverMinimumTests {
    /// Through the root view, whose own margin is part of what has to fit.
    @Test(arguments: [false, true]) func recentsStayInTheSmallestWindow(_ withMessages: Bool) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; takeoverFive(f)
        if withMessages {
            f.model.consume(.flagUnchanged(row: 3, reason: .stillWaiting))
            f.model.consume(.samplesDiscarded(row: 7, count: 5, reason: .paused))
        }
        let host = ViewWindow(CaptureRootView(model: f.model, version: .takeover, displayGamut: { nil }), width: 1000, height: 680)
        defer { host.close() }; await host.settleAsync()
        let recents = try #require(host.find("recents"))
        let frame = try #require(recents.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        let window = host.window.convertToScreen(try #require(host.window.contentView).frame)
        #expect(frame.minY >= window.minY + 8 && frame.maxY <= window.maxY - 8)
    }
}

extension TakeoverLayoutTests {
    @Test func pauseAndEndKeepTheirKeysOverTheReviewList() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 2, code: "B-002", name: nil,
            settled: false, latestCause: .skippedMidSet, attempts: 1, samplesKept: 1)]))
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil), keyWindow: true); defer { host.close() }
        await host.settleAsync()
        try await host.key(".", code: 47, modifiers: .command)
        #expect(f.engine.commands.last == .pause)
        try await host.key("E", code: 14, modifiers: [.command, .shift])
        #expect(f.model.confirmation?.id == "Capture.E23")
    }
}

extension TakeoverLayoutTests {
    @Test(arguments: [false, true]) func collectionShowsTheIgnoredShortcutNotice(_ period: Bool) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        let host = ViewWindow(TakeoverLayout(model: f.model, display: nil), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        try host.press("takeover.show-collection"); await host.settleAsync()
        try await host.key(period ? "." : "\r", code: period ? 47 : 36, modifiers: period ? .command : [])
        #expect(f.model.shortcutNotice == TemporaryCopy.captureFocusRequired)
        #expect(host.find("capture-focus-notice") != nil)
        #expect(host.elements.contains { host.text($0, "accessibilityValue") == TemporaryCopy.captureFocusRequired })
    }
}
