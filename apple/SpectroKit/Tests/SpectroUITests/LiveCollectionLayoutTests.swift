import AppKit
import SpectroCore
import SwiftUI
import Testing
@testable import SpectroUI

@MainActor @Suite(.serialized) struct LiveCollectionLayoutTests {
    /// A screen of unknown colors shows every mark, which is the tallest recents get.
    private func host(_ f: ViewFixture, _ theme: ColorScheme = .light) -> ViewWindow {
        ViewWindow(CaptureRootView(model: f.model, version: .liveCollection, displayGamut: { nil }).environment(\.colorScheme, theme),
            width: 1000, height: 680, keyWindow: true)
    }
    private func aside(_ f: ViewFixture) {
        f.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 12, code: "B-012", name: "Synthetic swatch 12",
            settled: false, latestCause: .skippedMidSet, attempts: 2, samplesKept: 2)]))
    }
    private func sample(_ f: ViewFixture, _ index: UInt8) {
        f.model.consume(.sampleAccepted(row: 2, index: index, color: ViewFixture.color, accepted: index, needed: 3))
    }
    private func frame(_ host: ViewWindow, _ id: String) throws -> NSRect {
        let object = try #require(host.find(id))
        return try #require(object.value(forKey: "accessibilityFrame") as? NSRect)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func collectionAndTwoIndicatorsStayThroughPause(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let h = host(f, theme); defer { h.close() }; await h.settleAsync()
        for paused in [false, true, false] {
            f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: paused)); await h.settleAsync()
            for id in ["capture-area", "swatch-table", "collections", "mode.capture", "mode.sidebar"] { #expect(h.find(id) != nil) }
        }
        f.model.consume(.sessionSummary(collection: 1, captured: 1, elapsedMs: 4000, chainCaptured: 0)); await h.settleAsync()
        #expect(h.find("mode.capture") == nil); #expect(h.find("mode.sidebar") == nil)
        #expect(h.find("swatch-table") != nil)
    }

    @Test func tableFocusIgnoresEveryShortcutUntilCaptureReturns() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing(); sample(f, 1)
        let h = host(f); defer { h.close() }; await h.settleAsync()
        let table = try #require(h.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        h.window.makeFirstResponder(table); await h.settleAsync()
        #expect(h.find("capture-focus-notice") != nil)
        let count = f.engine.commands.count
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        for (text, code, modifiers): (String, UInt16, NSEvent.ModifierFlags) in [
            ("\r", 36, []), ("", 124, .command), ("", 51, .command), (".", 47, .command),
            ("1", 18, .command), ("2", 19, .command), ("3", 20, .command), ("4", 21, .command),
            ("5", 23, .command), ("E", 14, [.command, .shift])] {
            try await h.key(text, code: code, modifiers: modifiers)
        }
        #expect(f.engine.commands.count == count)
        #expect(results.count == 10)
        #expect(results.allSatisfy { $0.ignored && $0.reason == TemporaryCopy.captureFocusRequired })
        #expect(f.model.shortcutNotice == TemporaryCopy.captureFocusRequired)
        try h.press("scan"); await h.settleAsync()
        #expect(h.find("capture-focus-notice") == nil)
    }

    /// Pressing the mouse in the table moves the focus there before the button comes up.
    @Test func losingFocusDoesNotMoveTheTableUnderThePointer() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let h = host(f); defer { h.close() }; await h.settleAsync()
        let table = try #require(h.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        #expect(h.window.firstResponder is CaptureKeyTarget.Probe)
        let before = table.convert(table.rect(ofRow: 2), to: nil)
        h.window.makeFirstResponder(table)
        await h.settleAsync()
        #expect(h.find("capture-focus-notice") != nil)
        #expect(table.convert(table.rect(ofRow: 2), to: nil) == before)
    }

    @Test func recentSelectsScrollsAndReturnsFocus() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 100); f.capturing()
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 90))
        f.time.now += .seconds(1)
        let h = host(f); defer { h.close() }; await h.settleAsync()
        let table = try #require(h.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        h.window.makeFirstResponder(table)
        try h.press("recent.2"); await h.settleAsync()
        #expect(f.model.selection == 2)
        #expect(table.selectedRow == 1)
        #expect(table.visibleRect.intersects(table.rect(ofRow: 1)))
        #expect(h.window.firstResponder is CaptureKeyTarget.Probe)
        try await h.key(); #expect(f.engine.presses == 1)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func setAsideToggleKeepsSamplesAndReviewReplacesTable(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing(); aside(f); sample(f, 1); sample(f, 2)
        let h = host(f, theme); defer { h.close() }; await h.settleAsync()
        let commands = f.engine.commands.count
        try h.press("set-aside.toggle"); await h.settleAsync()
        #expect(f.model.accepted == 2); #expect(f.model.samples.compactMap { $0 }.count == 2)
        #expect(f.engine.commands.count == commands)
        #expect(h.find("swatch-table") == nil); #expect(h.find("set-aside-list") != nil)
        #expect(h.find("set-aside.scan.12") == nil); #expect(h.find("set-aside.leave.12") == nil)
        try h.press("set-aside.toggle"); await h.settleAsync(); #expect(h.find("swatch-table") != nil)
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false)); await h.settleAsync()
        #expect(h.find("swatch-table") == nil); #expect(h.find("set-aside.scan.12") != nil)
        #expect(h.find("set-aside.toggle") == nil)
        try h.press("set-aside.scan.12"); await h.settleAsync()
        #expect(f.engine.commands.last == .chooseReview(row: 12))
        f.model.consume(.captureStateChanged(place: .review, currentRow: 12, paused: false)); await h.settleAsync()
        #expect(h.window.firstResponder is CaptureKeyTarget.Probe)
        try await h.key(); #expect(f.engine.commands.last == .trigger(row: 12))
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: true)); await h.settleAsync()
        #expect(h.find("set-aside.scan.12") == nil)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func tableHeaderKeepsSwatchesBehindItsLabels(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        for row: Int64 in 1...5 { f.model.consume(.rowSaved(row: row, color: ViewFixture.color, spread: nil, nextRow: row + 1)) }
        let h = host(f, theme); defer { h.close() }; await h.settleAsync()
        let table = try #require(h.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        let header = try #require(table.headerView)
        let bounds = h.host.convert(header.bounds, from: header)
        let bitmap = try #require(h.host.bitmapImageRepForCachingDisplay(in: h.host.bounds))
        h.host.cacheDisplay(in: h.host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / h.host.bounds.width
        let color = try #require(bitmap.colorAt(x: Int((bounds.minX + 28) * scale), y: Int(bounds.midY * scale))?.usingColorSpace(.deviceRGB))
        #expect(abs(color.redComponent - color.greenComponent) < 0.01)
        #expect(abs(color.greenComponent - color.blueComponent) < 0.01)
    }

    @Test func followingStopsWhenSessionEndsAndFileOpens() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 100); f.capturing()
        let h = host(f); defer { h.close() }; await h.settleAsync()
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 90)); await h.settleAsync()
        let table = try #require(h.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        #expect(table.visibleRect.intersects(table.rect(ofRow: 89)))
        table.scrollRowToVisible(40); await h.settleAsync()
        f.model.consume(.sessionSummary(collection: 1, captured: 2, elapsedMs: 4000, chainCaptured: 1)); await h.settleAsync()
        #expect(!table.visibleRect.intersects(table.rect(ofRow: 89)))
        #expect(f.model.selection == nil)
        f.ready(count: 100)
        f.model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 1, name: "Studio samples", samplesPerRow: 3,
            scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: 90), rows: f.model.rows.map {
                LoadedRow(id: $0.id, position: $0.id, code: $0.code, name: $0.name, state: $0.state, settled: $0.settled, color: $0.color)
            }, resumeAvailable: false)); await h.settleAsync()
        #expect(f.model.selection == nil)
        #expect(!table.visibleRect.intersects(table.rect(ofRow: 89)))
    }

    @Test func reviewCanBeLeftWithoutDecidingAnotherSwatch() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing(); aside(f)
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        let h = host(f); defer { h.close() }; await h.settleAsync()
        try h.press("set-aside.close-review"); await h.settleAsync()
        #expect(f.engine.commands.last == .leaveReview)
    }

    @Test func summaryRecentReopensTableFromSetAsideList() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing(); aside(f)
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3))
        f.model.consume(.sessionSummary(collection: 1, captured: 2, elapsedMs: 4000, chainCaptured: 1))
        let h = host(f); defer { h.close() }; await h.settleAsync()
        try h.press("set-aside.toggle"); await h.settleAsync()
        #expect(h.find("swatch-table") == nil)
        try h.press("recent.2"); await h.settleAsync()
        #expect(h.find("swatch-table") != nil)
        #expect(f.model.selection == 2)
    }

    @Test func selectionSurvivesSaveAndSummaryDone() async throws {
        for complete in [false, true] {
            let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
            let h = host(f); defer { h.close() }; await h.settleAsync()
            f.model.selectRow(1)
            f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3)); await h.settleAsync()
            #expect(f.model.selection == 1)
            f.model.consume(complete ? .captureComplete(collection: 1, captured: 2, elapsedMs: 4000, chainCaptured: 1)
                : .sessionSummary(collection: 1, captured: 2, elapsedMs: 4000, chainCaptured: 1)); await h.settleAsync()
            #expect(f.model.selection == nil)
            #expect(h.find("finished") != nil); #expect(h.find("recent.2") != nil)
            try h.press("recent.2"); await h.settleAsync(); #expect(f.model.selection == 2)
            try h.press("done"); await h.settleAsync()
            #expect(f.model.selection == 2); #expect(h.find("recents") == nil); #expect(h.find("finished") == nil)
        }
    }

    @Test(arguments: [ColorScheme.light, .dark]) func liveCollectionReservesFourRowsAtMinimumSize(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.collectionLoaded(collection: SpectroCore.Collection(id: 1, name: "Studio samples", samplesPerRow: 5,
            scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: 6), rows: (1...12).map {
                LoadedRow(id: Int64($0), position: Int64($0), code: "B-\(String(format: "%03d", $0))",
                    name: "A long invented swatch name for the collection", state: .pending, settled: false, color: nil)
            }, resumeAvailable: false))
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 1, samplesNeeded: 5))
        for row: Int64 in 1...5 { f.model.consume(.rowSaved(row: row, color: ViewFixture.color, spread: nil, nextRow: row + 1)) }
        for index: UInt8 in 1...5 { f.model.consume(.sampleAccepted(row: 6, index: index, color: ViewFixture.color, accepted: index, needed: 5)) }
        let h = host(f, theme); defer { h.close() }; await h.settleAsync()
        let table = try #require(h.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        #expect(table.visibleRect.height >= 4 * DesignTokens.spacing["row"]! + (table.headerView?.frame.height ?? 0))
        let area = try frame(h, "capture-area"), list = try frame(h, "swatch-table")
        #expect(area.minY >= list.maxY - 1)
        for id in ["save", "skip", "flag", "pause", "end-session", "sample.5", "retake.5", "recent.1"] {
            let rect = try frame(h, id)
            #expect(h.window.convertToScreen(h.host.bounds).contains(rect))
        }
        h.window.makeFirstResponder(table); await h.settleAsync()
        #expect(h.find("capture-focus-notice") != nil)
        #expect(table.visibleRect.height >= 4 * DesignTokens.spacing["row"]! + (table.headerView?.frame.height ?? 0))
        f.model.consume(.captureComplete(collection: 1, captured: 5, elapsedMs: 9000, chainCaptured: 5)); await h.settleAsync()
        #expect(table.visibleRect.height >= 4 * DesignTokens.spacing["row"]! + (table.headerView?.frame.height ?? 0))
        for id in ["done", "recent.1", "recent.5"] {
            let rect = try frame(h, id)
            #expect(h.window.convertToScreen(h.host.bounds).contains(rect))
            #expect(rect.height <= 170)
        }
    }
}
