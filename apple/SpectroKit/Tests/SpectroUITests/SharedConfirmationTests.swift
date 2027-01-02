import AppKit
import SwiftUI
import Testing
import SpectroCore
@testable import SpectroUI

@MainActor struct SharedConfirmationTests {
    @Test(arguments: [ColorScheme.light, .dark]) func controlsAndInlineConfirmations(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.reviewListChanged(rows: [SetAsideRow(itemId: 2, code: "B-002", name: "Invented", settled: false,
            latestCause: .skippedMidSet, attempts: 1, samplesKept: 2)]))
        let host = ViewWindow(CaptureRootView(model: f.model).environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        for id in ["scan", "skip", "flag", "pause", "end-session"] {
            let button = try #require(host.find(id))
            #expect(host.text(button, "accessibilityLabel")?.isEmpty == false)
        }
        #expect(!host.labels.contains { $0.lowercased().contains("cancel") || $0.lowercased().contains("abandon") })
        f.model.consume(.flagUnchanged(row: 3, reason: .stillWaiting)); await host.settleAsync()
        #expect(host.find("scan") != nil)
        f.model.offerEnd(); await host.settleAsync()
        #expect(host.find("end-offer") != nil)
        #expect(host.window.sheets.isEmpty)
        for id in ["confirmation.0", "confirmation.1", "confirmation.2"] { #expect(host.find(id) != nil) }
        try host.press("confirmation.2"); await host.settleAsync()
        #expect(f.model.confirmation == nil)
        #expect(host.find("scan") != nil)
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false))
        f.model.offerLeaveSetAside(2); await host.settleAsync()
        #expect(host.find("leave-one") != nil)
        #expect(host.window.sheets.isEmpty)
        try host.press("confirmation.1"); await host.settleAsync()
        #expect(f.model.confirmation == nil)
        f.model.offerLeaveAllSetAside(); await host.settleAsync()
        #expect(host.find("leave-all") != nil)
        #expect(host.window.sheets.isEmpty)
        try host.press("confirmation.0"); await host.settleAsync()
        #expect(f.model.confirmation == nil)
        f.model.offerEnd()
        f.model.consume(.halted(cause: .disconnected)); await host.settleAsync()
        #expect(host.find("end-offer") == nil)
        let parts = TemporaryCopy.disconnected.components(separatedBy: ". ")
        #expect(host.text(try #require(host.find("notice")), "accessibilityValue") == parts[0])
        #expect(host.elements.contains {
            host.text($0, "accessibilityValue") == parts.dropFirst().joined(separator: ". ") ||
                host.text($0, "accessibilityLabel") == parts.dropFirst().joined(separator: ". ")
        })
    }

    @Test(arguments: [ColorScheme.light, .dark]) func recentsButtonsChooseAndSummaryHasRecents(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        for row: Int64 in 2...7 { f.model.consume(.rowSaved(row: row, color: ViewFixture.color, spread: nil, nextRow: row + 1)) }
        let host = ViewWindow(CaptureRootView(model: f.model).environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        #expect(f.model.recents.map(\.id) == [7, 6, 5, 4, 3])
        try host.press("recent.6"); await host.settleAsync()
        #expect(f.model.selection == 6)
        for ended in [false, true] {
            f.model.consume(ended ? .sessionSummary(collection: 1, captured: 7, elapsedMs: 4000, chainCaptured: 6)
                : .captureComplete(collection: 1, captured: 7, elapsedMs: 4000, chainCaptured: 6))
            await host.settleAsync()
            #expect(f.model.selection == nil)
            #expect(host.find("finished") != nil)
            #expect(host.find("recent.7") != nil)
            try host.press("recent.7"); await host.settleAsync()
            #expect(f.model.selection == 7)
        }
    }
}
