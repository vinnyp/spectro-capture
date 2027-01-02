import AppKit
import Dispatch
import Foundation
import SpectroCore
import SwiftUI

final class TableScrollGesture {
    private var counted = false
    private var lastWheel: ContinuousClock.Instant?
    func moved(x: Double, y: Double, phase: NSEvent.Phase, momentum: NSEvent.Phase,
               time: ContinuousClock.Instant) -> Bool {
        guard momentum.isEmpty else { return false }
        if phase.contains(.cancelled) { counted = false; return false }
        if phase.contains(.mayBegin) { return false }
        if phase.contains(.began) { counted = false }
        defer { if phase.contains(.ended) { counted = false } }
        guard x != 0 || y != 0 else { return false }
        if phase.isEmpty {
            let fresh = lastWheel.map { $0.duration(to: time) >= .milliseconds(300) } ?? true
            lastWheel = time
            return fresh
        }
        guard !counted else { return false }
        counted = true
        return true
    }
}

struct CaptureSwatchTable: View {
    let rows: [CaptureRow]
    let currentRowID: Int64?
    let display: DisplayGamut?
    var rowBuilt: ((Int64) -> Void)?
    var selection: Binding<Int64?> = .constant(nil)
    var scrollTo: Int64? = nil
    var followsCurrent = false
    var savedRevision = 0
    var scrollRevision = 0
    var userScrolled: () -> Void = {}
    @State private var browsing = false
    @State private var requested: Int64?
    @Environment(\.colorScheme) private var scheme

    private func chip(_ row: CaptureRow) -> some View {
        rowBuilt?(row.id)
        return CaptureChipCell(row: row, display: display)
    }

    var body: some View {
        Table(rows, selection: selection) {
            TableColumn("") { row in chip(row) }.width(128)
            TableColumn("Code") { row in CaptureCodeCell(row: row, display: display) }.width(min: 80, ideal: 100)
            TableColumn("Name") { row in Text(row.name ?? "") }.width(min: 100, ideal: 130)
            TableColumn("State") { row in CaptureStateCell(row: row) }.width(100)
            TableColumn("L*") { row in CaptureNumberCell(row: row, component: .l) }.width(55).alignment(.trailing)
            TableColumn("C*") { row in CaptureNumberCell(row: row, component: .c) }.width(55).alignment(.trailing)
            TableColumn("h°") { row in CaptureNumberCell(row: row, component: .h) }.width(55).alignment(.trailing)
        }
        .tint(DesignTokens.color("selection", scheme))
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .background(DesignTokens.color("content", scheme))
        .accessibilityLabel(TemporaryCopy.swatchTable)
        .accessibilityIdentifier("swatch-table")
        .background(OpaqueTableHeader(color: NSColor(DesignTokens.color("content", scheme))))
        // Rows scrolled past the header show in the few points above it.
        .overlay(alignment: .top) { DesignTokens.color("content", scheme).frame(height: 4).allowsHitTesting(false) }
        .background(TableViewport(row: rows.firstIndex { $0.id == requested }, revision: (followsCurrent ? savedRevision : 0) &+ scrollRevision) { browsing = true; userScrolled() })
        .onAppear { requested = scrollTo ?? (followsCurrent ? currentRowID : nil) }
        .onChange(of: scrollTo) { if let scrollTo { browsing = true; requested = scrollTo } }
        .onChange(of: scrollRevision) { browsing = true; requested = scrollTo }
        .onChange(of: followsCurrent) { if followsCurrent { browsing = false; requested = currentRowID } }
        .onChange(of: selection.wrappedValue) { browsing = true }
        .onChange(of: currentRowID) { if followsCurrent && !browsing { requested = currentRowID } }
        .onChange(of: savedRevision) { if followsCurrent { browsing = false; requested = currentRowID } }
    }
}

/// Holds the focus itself, so a click in the table does not redraw the layout mid-click.
struct TableFocusRing: ViewModifier {
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.focused($focused).focusEffectDisabled().designFocusRing(focused)
    }
}

private struct CaptureChipCell: View {
    let row: CaptureRow
    let display: DisplayGamut?
    var body: some View {
        ColorChip(value: row.lab, marks: row.marks(display: display), size: .row)
            // Native Table adds eight points around its cell content.
            .frame(height: DesignTokens.spacing["row"]! - 8)
    }
}
private struct CaptureStateCell: View {
    let row: CaptureRow
    var body: some View {
        RowStateLabel(row.state == .captured ? .captured : row.state == .setAside ? .setAside : .pending)
    }
}
private struct CaptureCodeCell: View {
    let row: CaptureRow
    let display: DisplayGamut?
    var body: some View {
        Text(row.code).designText(.init(size: 13, line: 18, weight: 600))
            .accessibilityIdentifier("row.\(row.code)")
            .accessibilityLabel(([row.code, row.name ?? "", stateName] +
                SpecimenMark.allCases.filter { row.marks(display: display).contains($0) }.map(\.voiceOverName)).joined(separator: ", "))
            .accessibilityValue(value)
    }
    private var stateName: String {
        (row.state == .captured ? SpecimenMark.captured : row.state == .setAside ? .set_aside : .pending).voiceOverName
    }
    private var value: String {
        let state = stateName
        guard let color = row.color else { return state }
        return state + String(format: ", L* %.1f, C* %.1f, h° %.1f", color.l, color.c, color.h)
    }
}
private struct CaptureNumberCell: View {
    enum Component { case l, c, h }
    let row: CaptureRow
    let component: Component
    var body: some View {
        Text(row.color.map { color in
            let value = component == .l ? color.l : component == .c ? color.c : color.h
            return value.formatted(.number.precision(.fractionLength(1)))
        } ?? "")
        .monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// ScrollViewReader does not scroll the native macOS Table. Keep the current row
// visible through its AppKit viewport, without changing selection or animating.
struct TableViewport: NSViewRepresentable {
    let row: Int?
    let revision: Int
    let userScrolled: () -> Void
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.userScrolled = userScrolled
        if view.row != row || view.revision != revision { view.row = row; view.revision = revision; view.scroll() }
    }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }
    final class Probe: NSView {
        var row: Int?
        var revision = -1
        var userScrolled: (() -> Void)?
        var monitor: Any?
        var liveScroll: NSObjectProtocol?
        let gesture = TableScrollGesture()
        weak var table: NSTableView?
        func scrolled(x: Double, y: Double, phase: NSEvent.Phase, momentum: NSEvent.Phase) {
            if gesture.moved(x: x, y: y, phase: phase, momentum: momentum, time: .now) { userScrolled?() }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
            if let liveScroll { NotificationCenter.default.removeObserver(liveScroll) }; liveScroll = nil
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); scroll() }
        func scroll() {
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil else { return }
                @MainActor func table(in view: NSView) -> NSTableView? {
                    if let table = view as? NSTableView, table.tableColumns.count == 7 { return table }
                    for child in view.subviews { if let found = table(in: child) { return found } }
                    return nil
                }
                var ancestor = superview
                while let view = ancestor {
                    if let table = table(in: view) {
                        self.table = table
                        if liveScroll == nil, let scrollView = table.enclosingScrollView {
                            liveScroll = NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification,
                                object: scrollView, queue: .main) { [weak self] _ in
                                    MainActor.assumeIsolated {
                                        // Scroll-wheel gestures are counted below; this is a drag of the scroller.
                                        if NSApplication.shared.currentEvent?.type != .scrollWheel { self?.userScrolled?() }
                                    }
                                }
                        }
                        if monitor == nil {
                            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                                MainActor.assumeIsolated {
                                    if let self, let table = self.table, event.window === self.window,
                                       table.enclosingScrollView?.bounds.contains(table.enclosingScrollView!.convert(event.locationInWindow, from: nil)) == true {
                                        self.scrolled(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                            phase: event.phase, momentum: event.momentumPhase)
                                    }
                                }
                                return event
                            }
                        }
                        // The design leaves this heading blank; SwiftUI drops a label set on it.
                        table.tableColumns[0].headerCell.setAccessibilityLabel(TemporaryCopy.colorColumn)
                        if let row, row < table.numberOfRows { table.scrollRowToVisible(row) }
                        return
                    }
                    ancestor = view.superview
                }
            }
        }
    }
}

// The native header floats over rows even when its scroll background is hidden.
private struct OpaqueTableHeader: NSViewRepresentable {
    let color: NSColor
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.setAccessibilityElement(false)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let root = view.window?.contentView, let table = Self.table(in: root) else { return }
            let header = table.headerView as? Header ?? Header(frame: table.headerView?.frame ?? .zero)
            header.fill = color
            if table.headerView !== header { table.headerView = header }
            header.needsDisplay = true
        }
    }
    private static func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.tableColumns.count == 7 { return table }
        return view.subviews.lazy.compactMap { table(in: $0) }.first
    }
    final class Header: NSTableHeaderView {
        var fill: NSColor = .clear
        override var isOpaque: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            fill.setFill(); bounds.fill()
            super.draw(dirtyRect)
        }
    }
}
