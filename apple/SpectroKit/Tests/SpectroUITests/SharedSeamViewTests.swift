import AppKit
import SwiftUI
import Testing
import SpectroCore
@testable import SpectroUI

@MainActor struct SharedSeamViewTests {
    @Test(arguments: [ColorScheme.light, .dark]) func recentsAreInertWithoutAction(_ theme: ColorScheme) async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready()
        let host = ViewWindow(RecentsStrip(rows: Array(fixture.model.rows.reversed()), display: nil).environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        #expect(host.find("recent.12") != nil)
        #expect(host.find("recent.7") == nil)
        #expect(host.text(try #require(host.find("recent.12")), "accessibilityRole") != "AXButton")
    }
    @Test(arguments: [ColorScheme.light, .dark]) func reviewActionsAndReadOnly(_ theme: ColorScheme) async throws {
        let rows = [SetAsideRow(itemId: 2, code: "S-2", name: "Invented", settled: false,
            latestCause: .skippedMidSet, attempts: 2, samplesKept: 1),
            SetAsideRow(itemId: 3, code: "S-3", name: nil, settled: true,
            latestCause: .flaggedDamaged, attempts: 1, samplesKept: 0)]
        for editable in [false, true] {
            let host = ViewWindow(SetAsideList(rows: rows, scan: editable ? { _ in } : nil,
                leave: editable ? { _ in } : nil, leaveAll: editable ? {} : nil).environment(\.colorScheme, theme))
            defer { host.close() }; await host.settleAsync()
            #expect((host.find("set-aside.scan.2") != nil) == editable)
            #expect((host.find("set-aside.scan.3") != nil) == editable)
            #expect((host.find("set-aside.leave.2") != nil) == editable)
            #expect(host.find("set-aside.leave.3") == nil)
            #expect((host.find("set-aside.leave-all") != nil) == editable)
            #expect(host.find("set-aside.settled.3") != nil)
            #expect(host.labels.contains { $0.contains("2 attempts") && $0.contains("1 sample kept") })
        }
    }
}

extension SharedSeamViewTests {
    @Test(arguments: [ColorScheme.light, .dark]) func triggerStaysBesideTag(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(CaptureRootView(model: f.model).environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        func frame(_ id: String) throws -> NSRect {
            let element = try #require(host.find(id))
            return try #require(element.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        }
        #expect(try frame("scan").maxY > frame("counter").minY)
    }
}

extension SharedSeamViewTests {
    @Test(arguments: [ColorScheme.light, .dark]) func optionalModeIndicatorsEndWithSession(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready(); f.capturing()
        let host = ViewWindow(HStack {
            CaptureCollectionSidebar(model: f.model, showsCaptureIndicator: true)
            ScanningArea(model: f.model, display: nil, focus: CaptureFocus(), showsModeIndicator: true)
        }.environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        #expect(host.find("mode.capture") != nil && host.find("mode.sidebar") != nil)
        f.model.consume(.captureComplete(collection: 1, captured: 1, elapsedMs: 1000, chainCaptured: 0))
        await host.settleAsync()
        #expect(host.find("mode.capture") == nil && host.find("mode.sidebar") == nil)
    }
}

extension SharedSeamViewTests {
    @Test(arguments: [ColorScheme.light, .dark]) func settledListHasNoDecisionActions(_ theme: ColorScheme) async throws {
        let rows = [SetAsideRow(itemId: 2, code: "S-2", name: "Invented", settled: true,
            latestCause: .skippedMidSet, attempts: 2, samplesKept: 1)]
        let host = ViewWindow(SetAsideList(rows: rows, scan: { _ in Issue.record("A settled row scanned") },
            leave: { _ in Issue.record("A settled row was decided") }, leaveAll: { Issue.record("All rows were decided") })
            .environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        #expect(host.find("set-aside.scan.2") != nil)
        #expect(host.find("set-aside.leave.2") == nil)
        #expect(host.find("set-aside.leave-all") == nil)
        #expect(host.find("set-aside.settled.2") != nil)
    }
}
