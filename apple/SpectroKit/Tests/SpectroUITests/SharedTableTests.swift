import AppKit
import SwiftUI
import Testing
@testable import SpectroUI

@MainActor struct SharedTableTests {
    @Test(arguments: [ColorScheme.light, .dark]) func selectionScrollsWithoutFollowingUntilSave(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 5000)
        let host = ViewWindow(CaptureRootView(model: f.model).environment(\.colorScheme, theme)); defer { host.close() }
        f.capturing(); await host.settleAsync()
        f.model.showInCollection(4500); await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        #expect(table.selectedRow == 4499)
        #expect(NSLocationInRange(4499, table.rows(in: table.visibleRect)))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 3000, paused: false)); await host.settleAsync()
        #expect(NSLocationInRange(4499, table.rows(in: table.visibleRect)))
        f.model.consume(.rowSaved(row: 3000, color: ViewFixture.color, spread: nil, nextRow: 3001)); await host.settleAsync()
        #expect(NSLocationInRange(3000, table.rows(in: table.visibleRect)))
        #expect(table.selectedRow == 4499)
    }
}

extension SharedTableTests {
    @Test(arguments: [ColorScheme.light, .dark]) func ownerScrollSuspendsFollowingUntilSave(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 5000)
        let host = ViewWindow(CaptureRootView(model: f.model).environment(\.colorScheme, theme))
        defer { host.close() }; f.capturing(); await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        let viewport = try #require(host.views(TableViewport.Probe.self).first)
        viewport.scrolled(x: 0, y: 1, phase: .began, momentum: [])
        table.scrollRowToVisible(4499); await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 3000, paused: false)); await host.settleAsync()
        #expect(NSLocationInRange(4499, table.rows(in: table.visibleRect)))
        f.model.consume(.rowSaved(row: 3000, color: ViewFixture.color, spread: nil, nextRow: 3001)); await host.settleAsync()
        #expect(NSLocationInRange(3000, table.rows(in: table.visibleRect)))
        table.selectRowIndexes(IndexSet(integer: 3200), byExtendingSelection: false); await host.settleAsync()
        #expect(f.model.selection == 3201)
    }
}

extension SharedTableTests {
    @Test func choosingSameRowAgainScrollsBackToIt() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 5000)
        let host = ViewWindow(CaptureRootView(model: f.model)); defer { host.close() }
        f.model.showInCollection(4500); await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        table.scrollRowToVisible(100); await host.settleAsync()
        #expect(!NSLocationInRange(4499, table.rows(in: table.visibleRect)))
        f.model.showInCollection(4500); await host.settleAsync()
        #expect(NSLocationInRange(4499, table.rows(in: table.visibleRect)))
    }
}

extension SharedTableTests {
    @Test func restingFingersDoNotStopFollowing() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 5000)
        let host = ViewWindow(CaptureRootView(model: f.model)); defer { host.close() }
        f.capturing(); await host.settleAsync()
        let viewport = try #require(host.views(TableViewport.Probe.self).first)
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        var moves: [CaptureMove] = []
        f.model.onMove = { moves.append($0) }
        viewport.scrolled(x: 0, y: 0, phase: .mayBegin, momentum: [])
        viewport.scrolled(x: 0, y: 0, phase: .began, momentum: [])
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 3000, paused: false))
        await host.settleAsync()
        #expect(NSLocationInRange(2999, table.rows(in: table.visibleRect)))
        #expect(moves.isEmpty)
    }
}

extension SharedTableTests {
    @Test func draggingTheScrollerCountsAsOneScroll() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 5000)
        let host = ViewWindow(CaptureRootView(model: f.model)); defer { host.close() }
        await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        var moves: [CaptureMove] = []
        f.model.onMove = { moves.append($0) }
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: table.enclosingScrollView)
        #expect(moves.map(\.action) == ["scroll"])
    }
}

extension SharedTableTests {
    @Test func pressAndDragRecordsOnlyTheFinalSelection() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let host = ViewWindow(CaptureRootView(model: f.model)); defer { host.close() }
        await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        let keys = try #require(host.views(CaptureKeys.Probe.self).first)
        var selections: [Int64?] = []
        f.model.onMove = { if $0.action == "selection" { selections.append(f.model.selection) } }
        keys.tablePressed(table, row: 1, modifiers: [])
        table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        await host.settleAsync()
        #expect(f.model.selection == 4)
        #expect(selections == [4])
    }
}

extension SharedTableTests {
    @Test func wheelEventRecordsOneMoveAndSuspendsFollowing() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(count: 5000); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model), keyWindow: true)
        defer { host.close() }
        try await waitForUI(host) { host.views(TableViewport.Probe.self).contains { $0.table != nil && $0.monitor != nil } }
        let table = try #require(host.views(NSTableView.self).first { $0.numberOfRows == 5000 })
        var moves: [CaptureMove] = []
        f.model.onMove = { moves.append($0) }
        let point = table.convert(NSPoint(x: table.visibleRect.midX, y: table.visibleRect.midY), to: nil)
        // Seed Cocoa window coordinates before converting the CG event to a wheel event.
        let cg = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: host.window.windowNumber, context: nil, eventNumber: 1,
            clickCount: 0, pressure: 0)?.cgEvent)
        cg.type = .scrollWheel
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
        cg.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -100)
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -100)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -100)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        let event = try #require(NSEvent(cgEvent: cg))
        #expect(event.type == .scrollWheel)
        #expect(event.window === host.window)
        #expect(event.locationInWindow == point)
        NSApplication.shared.sendEvent(event)
        await host.settleAsync()
        #expect(moves.map(\.action) == ["scroll"])
        table.scrollRowToVisible(4499); await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 3000, paused: false))
        await host.settleAsync()
        #expect(!NSLocationInRange(2999, table.rows(in: table.visibleRect)))
        f.model.consume(.rowSaved(row: 3000, color: ViewFixture.color, spread: nil, nextRow: 3001))
        try await waitForUI(host) { NSLocationInRange(3000, table.rows(in: table.visibleRect)) }
        #expect(NSLocationInRange(3000, table.rows(in: table.visibleRect)))
    }
}
