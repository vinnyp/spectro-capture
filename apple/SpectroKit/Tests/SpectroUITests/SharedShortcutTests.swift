import Testing
import SpectroCore
@testable import SpectroUI

@MainActor struct SharedShortcutTests {
    @Test func pausedReturnReachesEngine() {
        let fixture = ViewFixture(); defer { fixture.cleanup() }
        fixture.ready(); fixture.capturing()
        fixture.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        fixture.model.performShortcut("Return", captureFocused: true)
        #expect(fixture.engine.presses == 1)
    }
}

import AppKit
import SwiftUI

extension CaptureKeyboardViewTests {
    @Test(arguments: [ColorScheme.light, .dark]) func shortcutsReportEveryUnfocusedPressOnce(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model).environment(\.colorScheme, theme), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        host.window.makeFirstResponder(table)
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        let keys: [(String, UInt16, NSEvent.ModifierFlags)] = [("\r", 36, []), ("\u{f703}", 124, .command),
            ("\u{7f}", 51, .command), (".", 47, .command), ("E", 14, [.command, .shift])] +
            zip(["1", "2", "3", "4", "5"], [UInt16(18), 19, 20, 21, 23]).map { ($0, $1, .command) }
        for (text, code, modifiers) in keys {
            let before = results.count
            try await host.key(text, code: code, modifiers: modifiers)
            #expect(results.count == before + 1)
            #expect(results.last?.ignored == true)
            #expect(results.last?.reason == TemporaryCopy.captureFocusRequired)
            try await host.key(text, code: code, repeatEvent: true, modifiers: modifiers)
            #expect(results.count == before + 1)
        }
        #expect(f.engine.presses == 0)
        #expect(host.find("capture-focus-notice") != nil)
        let target = try #require(host.views(CaptureKeyTarget.Probe.self).first)
        host.window.makeFirstResponder(target); await host.settleAsync()
        #expect(f.model.shortcutNotice == nil)
        #expect(host.find("capture-focus-notice") == nil)
        try await host.key(); #expect(f.engine.presses == 1)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func pausedReturnKeepsFocusAndShowsRejection(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model).environment(\.colorScheme, theme), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true)); await host.settleAsync()
        try await host.key(); #expect(f.engine.presses == 1)
        f.model.consume(.triggerRejected(reason: .paused)); await host.settleAsync()
        #expect(f.cues.records.last?.cue == .pressRejected)
        #expect(f.announcements.records.last?.text == TemporaryCopy.rejected(.paused))
        #expect(host.elements.contains { host.text($0, "accessibilityValue")?.contains("trigger is off") == true })
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: false)); await host.settleAsync()
        try await host.key(); #expect(f.engine.presses == 2)
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: false)); await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .review, currentRow: 2, paused: false)); await host.settleAsync()
        try await host.key(); #expect(f.engine.presses == 3)
    }
}

@MainActor private final class ReturnButtonTarget: NSObject {
    var presses = 0
    @objc func press() { presses += 1 }
}

private final class ImmediateReturnCell: NSButtonCell {
    // Native click animation stops Swift Testing's main run loop after the test returns.
    override func performClick(_ sender: Any?) {
        guard let control = controlView as? NSControl else { return }
        _ = control.sendAction(control.action, to: control.target)
    }
}

private struct NativeReturnButton: NSViewRepresentable {
    let target: ReturnButtonTarget
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton()
        button.cell = ImmediateReturnCell(textCell: "Test action")
        button.target = target; button.action = #selector(ReturnButtonTarget.press)
        button.keyEquivalent = "\r"
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {}
}

extension CaptureKeyboardViewTests {
    @Test func returnOnButtonKeepsItsActionAndReportsIgnored() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let target = ReturnButtonTarget()
        let host = ViewWindow(CaptureRootView(model: f.model).overlay(alignment: .bottomTrailing) {
            NativeReturnButton(target: target).frame(width: 140, height: 32)
        }, keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        let button = try #require(host.views(NSButton.self).first { $0.title == "Test action" })
        host.window.makeFirstResponder(button)
        // Tests running beside this one open key windows of their own.
        let other = ViewWindow(Text("Another test"), keyWindow: true); defer { other.close() }
        var results: [CaptureActionResult] = []
        f.model.onAction = { results.append($0) }
        try await host.key()
        #expect(target.presses == 1)
        #expect(results.count == 1 && results[0].ignored)
        #expect(f.engine.presses == 0)
    }
}

extension SharedShortcutTests {
    @Test func acceptedActionClearsUnfocusedNotice() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.performShortcut("Return", captureFocused: false)
        #expect(f.model.shortcutNotice == TemporaryCopy.captureFocusRequired)
        f.model.skip()
        f.model.consume(.commandAnswered(number: 1, rejection: nil))
        #expect(f.model.shortcutNotice == nil)
        f.model.performShortcut("Return", captureFocused: false)
        f.model.consume(.triggerAccepted(connection: 1, operation: 1))
        #expect(f.model.shortcutNotice == nil)
    }
    @Test func versionsRejectUnknownValues() {
        #expect(SeamVersion(rawValue: "takeover") == .takeover)
        #expect(SeamVersion(rawValue: "liveCollection") == .liveCollection)
        #expect(SeamVersion(rawValue: "A") == nil)
    }
}

extension SharedShortcutTests {
    @Test func versionSwitchWaitsForSessionToEnd() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        #expect(f.model.canSwitchSeamVersion)
        f.capturing(); #expect(!f.model.canSwitchSeamVersion)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        #expect(!f.model.canSwitchSeamVersion)
        f.model.consume(.halted(cause: .disconnected)); #expect(!f.model.canSwitchSeamVersion)
        f.model.consume(.captureComplete(collection: 1, captured: 1, elapsedMs: 1000, chainCaptured: 0))
        #expect(f.model.canSwitchSeamVersion)
    }
}

extension SharedShortcutTests {
    @Test func pausedReturnIsSentEvenDuringSaveLockout() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.sampleAccepted(row: 2, index: 3, color: ViewFixture.color, accepted: 3, needed: 3))
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        f.model.performShortcut("Return", captureFocused: true)
        #expect(f.engine.presses == 1)
    }
}

extension CaptureKeyboardViewTests {
    @Test func everyFocusedShortcutRoutesOnceAndNeverRepeats() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 2, samplesNeeded: 5))
        for n: UInt8 in 1...5 {
            f.model.consume(.sampleAccepted(row: 2, index: n, color: ViewFixture.color, accepted: n, needed: 5))
        }
        f.time.now += .milliseconds(500)
        let host = ViewWindow(CaptureRootView(model: f.model), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        let keys: [(String, UInt16, NSEvent.ModifierFlags)] = [("\r", 36, []), ("\u{f703}", 124, .command),
            ("\u{7f}", 51, .command), (".", 47, .command)] +
            zip(["1", "2", "3", "4", "5"], [UInt16(18), 19, 20, 21, 23]).map { ($0, $1, .command) }
        for (index, key) in keys.enumerated() {
            try await host.key(key.0, code: key.1, modifiers: key.2)
            #expect(f.engine.commands.count == index + 1)
            try await host.key(key.0, code: key.1, repeatEvent: true, modifiers: key.2)
            #expect(f.engine.commands.count == index + 1)
        }
        #expect(f.engine.commands == [.save(row: 2), .skip(row: 2), .flag, .pause] +
            (1...5).map { .retake(row: 2, index: UInt8($0)) })
        var offers = 0
        f.model.onAction = { if $0.action == .end { offers += 1 } }
        try await host.key("E", code: 14, modifiers: [.command, .shift])
        try await host.key("E", code: 14, repeatEvent: true, modifiers: [.command, .shift])
        #expect(offers == 1 && f.model.confirmation != nil)
    }

    @Test func clickingScanningAreaAndRecentsReturnsFocus() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        host.window.makeFirstResponder(table)
        let code = try #require(host.find("current-code"))
        let screen = try #require(code.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        let frame = host.window.convertFromScreen(screen)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: frame.midX, y: frame.midY),
                modifierFlags: [], timestamp: 0, windowNumber: host.window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            NSApplication.shared.sendEvent(event)
        }
        await host.settleAsync()
        let target = try #require(host.views(CaptureKeyTarget.Probe.self).first)
        #expect(host.window.firstResponder === target)
        try await host.key(); #expect(f.engine.presses == 1)
        f.model.consume(.rowSaved(row: 2, color: ViewFixture.color, spread: nil, nextRow: 3)); await host.settleAsync()
        host.window.makeFirstResponder(table)
        try host.press("recent.2"); await host.settleAsync()
        #expect(host.window.firstResponder === target)
        f.time.now += .milliseconds(500)
        try await host.key(); #expect(f.engine.presses == 2)
    }
}

extension CaptureKeyboardViewTests {
    @Test(arguments: [SeamVersion.liveCollection, .takeover]) func clickingARowGivesTheTableTheFocus(_ version: SeamVersion) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        if version == .liveCollection { f.capturing() }
        let host = ViewWindow(CaptureRootView(model: f.model, version: version), keyWindow: true)
        defer { host.close() }
        try await waitForUI(host) { host.views(CaptureKeys.Probe.self).contains { $0.monitor != nil } &&
            host.views(NSTableView.self).contains { $0.tableColumns.count == 7 && $0.numberOfRows == f.model.rows.count } }
        let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        #expect(host.window.firstResponder !== table)
        let keys = try #require(host.views(CaptureKeys.Probe.self).first)
        var selections: [Int64?] = []
        f.model.onMove = { if $0.action == "selection" { selections.append(f.model.selection) } }
        let rect = table.rect(ofRow: 1)
        let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: host.window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            NSApplication.shared.sendEvent(event)
        }
        #expect(host.window.firstResponder !== table)
        try await waitForUI(host) { host.window.firstResponder === table && f.model.selection == f.model.rows[1].id }
        #expect(selections == [f.model.rows[1].id])
        #expect(host.window.firstResponder === table)
        #expect(f.model.selection == f.model.rows[1].id)
        var moves: [CaptureMove] = []
        f.model.onMove = { moves.append($0) }
        keys.tablePressed(table, row: 1, modifiers: [])
        await host.settleAsync()
        #expect(moves.isEmpty)
        f.model.clearSelection()
        keys.tablePressed(table, row: -1, modifiers: [])
        keys.tablePressed(table, row: f.model.rows.count, modifiers: [])
        for modifiers: NSEvent.ModifierFlags in [.command, .shift, .capsLock] {
            keys.tablePressed(table, row: 1, modifiers: modifiers)
        }
        await host.settleAsync()
        #expect(f.model.selection == nil && moves.isEmpty)
    }

    @Test func aFocusRequestWaitsForTheViewToReachItsWindow() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let focus = CaptureFocus(), view = CaptureKeyTarget.Probe(model: f.model, focus: focus)
        focus.target = view
        focus.focusCapture(); try await Task.sleep(for: .milliseconds(20))
        #expect(!focus.focused)
        let host = ViewWindow(Text("Empty"), keyWindow: true); defer { host.close() }
        host.host.addSubview(view); await host.settleAsync()
        #expect(focus.focused && host.window.firstResponder === view)
    }
}

extension SharedShortcutTests {
    @Test func pausedReviewReturnStillReachesEngineWithoutCurrentRow() {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        f.model.consume(.captureStateChanged(place: .review, currentRow: nil, paused: true))
        f.model.performShortcut("Return", captureFocused: true)
        #expect(f.engine.presses == 1)
    }
}

extension CaptureKeyboardViewTests {
    @Test func pausedTakeoverReturnsFocusBeforeResuming() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model, version: .takeover), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        await host.settleAsync()
        try host.press("takeover.show-collection"); await host.settleAsync()
        try host.press("takeover.back"); await host.settleAsync()
        #expect(host.window.firstResponder is CaptureKeyTarget.Probe)
        try await host.key(".", code: 47, modifiers: .command)
        #expect(f.engine.commands.last == .resume)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: false))
        await host.settleAsync(); try await host.key()
        #expect(f.engine.presses == 1)
    }
}

extension CaptureKeyboardViewTests {
    @Test func scrollingCountsMovementOncePerGesture() {
        let gesture = TableScrollGesture()
        let time = ContinuousClock.now
        #expect(!gesture.moved(x: 0, y: 0, phase: .mayBegin, momentum: [], time: time))
        #expect(!gesture.moved(x: 0, y: 0, phase: .began, momentum: [], time: time))
        #expect(gesture.moved(x: 0, y: 1, phase: .changed, momentum: [], time: time))
        #expect(!gesture.moved(x: 0, y: 2, phase: .changed, momentum: [], time: time + .seconds(1)))
        #expect(!gesture.moved(x: 0, y: 0, phase: .ended, momentum: [], time: time + .seconds(1)))
        #expect(!gesture.moved(x: 0, y: 2, phase: [], momentum: .changed, time: time + .seconds(1)))
        #expect(!gesture.moved(x: 0, y: 2, phase: .cancelled, momentum: [], time: time + .seconds(1)))
        #expect(gesture.moved(x: 1, y: 0, phase: .began, momentum: [], time: time + .seconds(1)))
        #expect(gesture.moved(x: 0, y: 1, phase: [], momentum: [], time: time + .seconds(2)))
        #expect(!gesture.moved(x: 0, y: 1, phase: [], momentum: [], time: time + .milliseconds(2299)))
        #expect(gesture.moved(x: 0, y: 1, phase: [], momentum: [], time: time + .milliseconds(2599)))
    }
}

extension CaptureKeyboardViewTests {
    @Test func liveCollectionResumeRefocusesFromTheTable() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model, version: .liveCollection), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        host.window.makeFirstResponder(table)
        try host.press("capture.resume")
        #expect(f.engine.commands.last == .resume)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: false))
        await host.settleAsync(); try await host.key()
        #expect(f.engine.presses == 1)
    }
}

extension CaptureKeyboardViewTests {
    @Test func tableFocusAndSelectionWaitForDefaultRunLoopMode() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let host = ViewWindow(CaptureRootView(model: f.model), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        let table = try #require(host.views(NSTableView.self).first { $0.tableColumns.count == 7 })
        let keys = try #require(host.views(CaptureKeys.Probe.self).first)
        host.window.makeFirstResponder(nil)
        let responder = host.window.firstResponder
        keys.tablePressed(table, row: 1, modifiers: [])
        runMode(.eventTracking)
        #expect(host.window.firstResponder === responder)
        #expect(f.model.selection == nil)
        runMode(.default)
        #expect(host.window.firstResponder === table)
        #expect(f.model.selection == f.model.rows[1].id)
    }

    @Test func takeoverResumeRestoresLostFocus() async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model, version: .takeover), keyWindow: true)
        defer { host.close() }; await host.settleAsync()
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: true))
        try await waitForUI(host) { host.find("capture.resume") != nil }
        host.window.makeFirstResponder(nil)
        f.model.consume(.captureStateChanged(place: .queue, currentRow: 2, paused: false))
        try await waitForUI(host) { host.window.firstResponder is CaptureKeyTarget.Probe }
        #expect(host.window.firstResponder is CaptureKeyTarget.Probe)
        try await host.key()
        #expect(f.engine.presses == 1)
    }
}

@MainActor private func runMode(_ mode: RunLoop.Mode) {
    RunLoop.main.run(mode: mode, before: Date(timeIntervalSinceNow: 0.05))
}

@MainActor func waitForUI(_ host: ViewWindow, until ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(300)
    while !ready() && ContinuousClock.now < deadline { await host.settleAsync() }
    try #require(ready())
}
