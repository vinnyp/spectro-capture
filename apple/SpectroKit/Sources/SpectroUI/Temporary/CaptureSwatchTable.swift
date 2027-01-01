import AppKit
import Dispatch
import Foundation
import SpectroCore
import SwiftUI

struct CaptureSwatchTable: View {
    let rows: [CaptureRow]
    let currentRowID: Int64?
    let display: DisplayGamut?
    var rowBuilt: ((Int64) -> Void)?
    @Environment(\.colorScheme) private var scheme

    private func chip(_ row: CaptureRow) -> some View {
        rowBuilt?(row.id)
        return CaptureChipCell(row: row, display: display)
    }

    var body: some View {
        Table(rows) {
            TableColumn("") { row in chip(row) }.width(128)
            TableColumn("Code") { row in CaptureCodeCell(row: row, display: display) }.width(min: 80, ideal: 100)
            TableColumn("Name") { row in Text(row.name ?? "") }.width(min: 100, ideal: 130)
            TableColumn("State") { row in CaptureStateCell(row: row) }.width(100)
            TableColumn("L*") { row in CaptureNumberCell(row: row, component: .l) }.width(55).alignment(.trailing)
            TableColumn("C*") { row in CaptureNumberCell(row: row, component: .c) }.width(55).alignment(.trailing)
            TableColumn("h°") { row in CaptureNumberCell(row: row, component: .h) }.width(55).alignment(.trailing)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .background(DesignTokens.color("content", scheme))
        .accessibilityLabel(TemporaryCopy.swatchTable)
        .accessibilityIdentifier("swatch-table")
        .background(TableViewport(row: rows.firstIndex { $0.id == currentRowID }))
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
private struct TableViewport: NSViewRepresentable {
    let row: Int?
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        if view.row != row { view.row = row; view.scroll() }
    }
    final class Probe: NSView {
        var row: Int?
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
