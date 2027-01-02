import Foundation

private struct MeasurementRow: Identifiable, Equatable {
    let id: Int
    let code: String
    let columns: [String]
    var lightness: Double
}

private func measurementRows(seed: UInt64) -> [MeasurementRow] {
    var state = seed
    func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
    return (0..<10_000).map { id in
        let columns = (0..<20).map { _ in
            String((0..<200).map { _ in Character(UnicodeScalar(97 + Int(next() % 26))!) })
        }
        return MeasurementRow(id: id, code: String(format: "SC-%05d", id), columns: columns,
                              lightness: Double(next() % 10_000) / 100)
    }
}

private struct MeasurementSummary: Codable {
    let medianMS: Double
    let percentile95MS: Double
    let maximumMS: Double
    let count: Int
    let met: Bool
    init(_ values: [Double], limit: Double) {
        precondition(!values.isEmpty && values.allSatisfy { $0.isFinite && $0 >= 0 })
        let sorted = values.sorted()
        count = sorted.count
        medianMS = count.isMultiple(of: 2) ? (sorted[count / 2 - 1] + sorted[count / 2]) / 2 : sorted[count / 2]
        percentile95MS = sorted[Int(ceil(Double(count) * 0.95)) - 1]
        maximumMS = sorted[count - 1]
        met = percentile95MS <= limit
    }
}

private struct MeasurementBlocks {
    var longest = 0.0
    var figure = 0.0
    var wait = 0.0
    mutating func record(_ seconds: Double) {
        longest = max(longest, seconds); figure = max(figure, seconds); wait = max(wait, seconds)
    }
    mutating func resetFigure() { figure = 0 }
    mutating func resetWait() { wait = 0 }
}

private enum MeasurementFrame { case ready, waiting, timedOut }

private func measurementFrame(timestamp: Double, callback: Double, drawn: Double, deadline: Double,
                              valid: Bool, painted: Bool) -> MeasurementFrame {
    if timestamp <= deadline && valid && painted && timestamp > drawn { return .ready }
    return callback > deadline ? .timedOut : .waiting
}

private func slowedRunVerified(delays: Int, repeats: Int, samples: [Double]) -> Bool {
    repeats > 0 && delays >= repeats && (samples.min() ?? 0) >= 125
}

#if TABLE_MEASUREMENT_CHECKS
@main
private enum MeasurementChecks {
    private static func check(_ condition: Bool, _ message: String) {
        guard condition else { fputs("Check failed: \(message)\n", stderr); exit(1) }
    }
    static func main() {
        let rows = measurementRows(seed: 8421)
        check(rows.count == 10_000, "10,000 rows")
        check(rows == measurementRows(seed: 8421), "fixed seed")
        check(rows != measurementRows(seed: 8422), "seed affects content")
        check(rows.allSatisfy { $0.columns.count == 20 && $0.columns.allSatisfy { $0.count == 200 } }, "wide fixture")
        let summary = MeasurementSummary((1...100).map(Double.init), limit: 94)
        check(summary.count == 100 && summary.medianMS == 50.5 && summary.percentile95MS == 95 && summary.maximumMS == 100 && !summary.met, "nearest-rank percentile and limit")
        check(!MeasurementSummary(Array(repeating: 150, count: 100), limit: 100).met, "slowed measurements miss")
        var blocks = MeasurementBlocks()
        blocks.record(1.5); blocks.resetFigure(); blocks.resetWait(); blocks.record(0.2)
        check(blocks.longest == 1.5 && blocks.figure == 0.2 && blocks.wait == 0.2, "run-wide block survives figure and wait resets")
        check(measurementFrame(timestamp: 59, callback: 61, drawn: 58, deadline: 60, valid: true, painted: true) == .ready, "matching frame before deadline survives late callback")
        check(measurementFrame(timestamp: 61, callback: 61, drawn: 58, deadline: 60, valid: true, painted: true) == .timedOut, "late frame rejected")
        check(slowedRunVerified(delays: 20, repeats: 20, samples: [125, 150]), "short slowed run checks every repeat")
        check(!slowedRunVerified(delays: 19, repeats: 20, samples: [125, 150]), "missing injected repeat rejected")
        check(!slowedRunVerified(delays: 20, repeats: 20, samples: [124, 150]), "fast slowed sample rejected")
        print("Table measurement checks passed")
    }
}
#endif

#if !TABLE_MEASUREMENT_CHECKS
import AppKit
import Darwin
import QuartzCore
import SpectroUI
import SwiftUI

@MainActor
private final class MeasurementState: ObservableObject {
    @Published var rows: [MeasurementRow] = []
    @Published var selection: Set<Int> = []
    @Published var generation = 0
    var paintedGeneration = -1
    var paintedAt = 0.0
    var slowed = false
    var delayedGeneration = -1
    var delayedAt = 0.0
    var delayCount = 0
    var minimumDelay = Double.greatestFiniteMagnitude
    func delayRendering() {
        guard slowed && delayedGeneration != generation else { return }
        delayedGeneration = generation
        let start = CACurrentMediaTime()
        Thread.sleep(forTimeInterval: 0.125)
        delayedAt = CACurrentMediaTime()
        minimumDelay = min(minimumDelay, delayedAt - start)
        delayCount += 1
    }
}

private struct MeasurementTable: View {
    @ObservedObject var state: MeasurementState
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        state.delayRendering()
        return Table(state.rows, selection: $state.selection) {
            TableColumn("") { row in
                ColorChip(value: LabD50(l: row.lightness, a: 0, b: 0), size: .row)
                    .frame(height: DesignTokens.spacing["row"]! - 8)
            }.width(128)
            TableColumn("Code") { row in
                Text(row.code).designText("body").fontWeight(.semibold)
                    .background(PaintReceipt(state: state, generation: state.generation))
            }.width(100)
            TableColumn("Name") { row in Text("Invented swatch \(row.id)") }.width(130)
            TableColumn("State") { _ in RowStateLabel(.captured) }.width(100)
            TableColumn("L*") { row in Text(row.lightness.formatted(.number.precision(.fractionLength(1)))).monospacedDigit() }.width(55)
            TableColumn("C*") { _ in Text("0.0").monospacedDigit() }.width(55)
            TableColumn("h°") { _ in Text("0.0").monospacedDigit() }.width(55)
            TableColumnForEach(0..<20, id: \.self) { column in
                TableColumn("Extra \(column + 1)") { row in Text(row.columns[column]) }.width(220)
            }
        }
        .tint(DesignTokens.color("selection", scheme))
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .background(DesignTokens.color("content", scheme))
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}

private struct PaintReceipt: NSViewRepresentable {
    let state: MeasurementState
    let generation: Int
    func makeNSView(context: Context) -> Receipt { Receipt() }
    func updateNSView(_ view: Receipt, context: Context) {
        view.state = state; view.generation = generation; view.needsDisplay = true
    }
    final class Receipt: NSView {
        weak var state: MeasurementState?
        var generation = -1
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard let state, generation == state.generation, state.paintedGeneration != generation else { return }
            let generation = generation
            DispatchQueue.main.async { [weak self, weak state] in
                guard let self, let state, generation == state.generation, state.paintedGeneration != generation else { return }
                self.window?.flush()
                state.paintedGeneration = generation
                state.paintedAt = CACurrentMediaTime()
            }
        }
    }
}

private final class MeasurementPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct MeasurementFigure: Codable {
    let latency: MeasurementSummary
    let samplesMS: [Double]
    let inputWorkMedianMS: Double
    let inputWork: String
    let warmUpMS: Double
    let frameDetection: String
    let missedFrameShare: Double
    let longestMainThreadBlockMS: Double
    let limit: String
    let met: Bool
}

@MainActor
private final class MeasurementRun: NSObject {
    let folder: URL
    let slowed: Bool
    let seed: UInt64 = 8421
    let state = MeasurementState()
    let window = MeasurementPanel(contentRect: NSRect(x: 40, y: 40, width: 1200, height: 800),
                                  styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    var link: CADisplayLink?
    var observer: CFRunLoopObserver?
    var busySince = 0.0
    var blocks = MeasurementBlocks()
    var firstFillMS: Double?
    var inputName = "firstFill"
    var repeatIndex = -1
    var measuring = false
    var previousFrame = 0.0
    var missedFrames = 0
    var frameSlots = 0
    var period = 1.0 / 60
    var continuation: CheckedContinuation<Double, Error>?
    var pendingSince = 0.0
    var inputCompletedAt = 0.0
    var deadline = 0.0
    var needsPaint = true
    var harnessWork: [Double] = []
    var valid: (() -> Bool)?
    var figures: [String: MeasurementFigure] = [:]
    let started = CACurrentMediaTime()

    init(folder: URL, slowed: Bool) {
        self.folder = folder; self.slowed = slowed
        state.slowed = slowed
        super.init()
    }

    func start() {
        let folder = folder
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1800) {
            let error = ["measurementError": "Harness exceeded 30 minutes"]
            if let data = try? JSONEncoder().encode(error) { try? data.write(to: folder.appendingPathComponent("table-measurement.json")) }
            exit(1)
        }
        window.title = "SwiftUI Table measurement — invented data"
        window.isRestorable = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MeasurementTable(state: state))
        window.orderFrontRegardless()
        guard let content = window.contentView else { fail("No content view") }
        link = content.displayLink(target: self, selector: #selector(frame(_:)))
        link?.add(to: .main, forMode: .common)
        observer = CFRunLoopObserverCreateWithHandler(nil,
            CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self] _, activity in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if activity == .afterWaiting { self.busySince = CACurrentMediaTime() }
                    else if self.busySince > 0 {
                        if self.measuring { self.blocks.record(CACurrentMediaTime() - self.busySince) }
                        self.busySince = 0
                    }
                }
            }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        Task { @MainActor in
            do { try await measure(); try finish() }
            catch { fail(String(describing: error)) }
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard !NSApplication.shared.isActive, !window.isKeyWindow, !window.isMainWindow else {
            fail("Measurement window took application or keyboard focus")
        }
        let interval = link.targetTimestamp - link.timestamp
        if interval > 0 { period = interval }
        if previousFrame > 0 {
            let slots = max(1, Int(((link.timestamp - previousFrame) / period).rounded()))
            missedFrames += slots - 1; frameSlots += slots
        }
        previousFrame = link.timestamp
        guard let continuation else { return }
        if measuring, busySince > 0 { blocks.record(now - busySince) }
        let drawn = needsPaint ? state.paintedAt : max(inputCompletedAt, slowed ? state.delayedAt : 0)
        let painted = (!needsPaint || state.paintedGeneration == state.generation) &&
            (!slowed || state.delayedGeneration == state.generation)
        switch measurementFrame(timestamp: link.timestamp, callback: now, drawn: drawn, deadline: deadline,
                                valid: valid?() == true, painted: painted) {
        case .ready:
            self.continuation = nil
            let elapsed = (link.timestamp - pendingSince) * 1000
            DispatchQueue.main.async { continuation.resume(returning: elapsed) }
        case .timedOut:
            self.continuation = nil
            continuation.resume(throwing: MeasurementError.failed("No matching displayed table frame within 60 seconds"))
        case .waiting: break
        }
    }

    private func table(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }
    private func table() throws -> NSTableView {
        guard let table = table(in: window.contentView), table.tableColumns.count == 27 else {
            throw MeasurementError.failed("Expected SwiftUI's native table with 27 columns")
        }
        return table
    }
    private func present(paint: Bool = true, valid: @escaping () -> Bool,
                         action: () throws -> Void) async throws -> Double {
        try await withCheckedThrowingContinuation { continuation in
            precondition(self.continuation == nil)
            self.continuation = continuation
            pendingSince = CACurrentMediaTime(); deadline = pendingSince + 60
            blocks.resetWait()
            needsPaint = paint; self.valid = valid
            do {
                try action()
                harnessWork.append((CACurrentMediaTime() - pendingSince) * 1000)
                if paint || slowed { state.generation += 1 }
                window.contentView?.needsLayout = true
                inputCompletedAt = CACurrentMediaTime()
            } catch {
                self.continuation = nil
                continuation.resume(throwing: error)
            }
        }
    }
    private func record(_ name: String, limit: Double = 100, label: String = "p95 <= 100 ms",
                        operation: (Int) async throws -> Double) async throws {
        inputName = name; repeatIndex = -1
        let warmUp = try await operation(-1)
        blocks.resetFigure(); missedFrames = 0; frameSlots = 0; previousFrame = 0; harnessWork = []
        var values: [Double] = []
        // Twenty repeats settle a miss this large; a hundred would take most of an hour.
        let began = CACurrentMediaTime()
        for index in 0..<100 where index < 20 || CACurrentMediaTime() - began < 60 {
            repeatIndex = index
            values.append(try await operation(index))
            storeFigure(name, values: values, warmUp: warmUp, limit: limit, label: label)
        }
        let summary = MeasurementSummary(values, limit: limit)
        fputs("\(name): p95 \(summary.percentile95MS) ms, max \(summary.maximumMS) ms\n", stderr)
    }
    private func storeFigure(_ name: String, values: [Double], warmUp: Double, limit: Double, label: String) {
        let summary = MeasurementSummary(values, limit: limit)
        let native = name.hasPrefix("select") || name == "toggleOne"
        figures[name] = MeasurementFigure(latency: summary, samplesMS: values,
            inputWorkMedianMS: MeasurementSummary(harnessWork, limit: limit).medianMS,
            inputWork: native ? "native table selection call" : "in-memory input mutation",
            warmUpMS: warmUp, frameDetection: native ? "table state and next display-link timestamp" :
                "cell draw, window flush, subsequent display-link timestamp",
            missedFrameShare: Double(missedFrames) / Double(max(1, frameSlots)),
            longestMainThreadBlockMS: blocks.figure * 1000, limit: label,
            met: name == "showCollection" ? summary.maximumMS <= limit : summary.met)
    }
    private func measure() async throws {
        let rows = measurementRows(seed: seed)
        guard rows == measurementRows(seed: seed), rows != measurementRows(seed: seed + 1),
              rows.count == 10_000, rows.allSatisfy({ $0.columns.count == 20 && $0.columns.allSatisfy { $0.count == 200 } }) else {
            throw MeasurementError.failed("Fixture self-check failed")
        }
        measuring = true; busySince = CACurrentMediaTime()
        firstFillMS = try await present(valid: { self.table(in: self.window.contentView)?.numberOfRows == rows.count }) { state.rows = rows }
        try await record("searchKeystroke") { index in
            let text = index.isMultiple(of: 2) ? "SC-00" : "SC-0"
            let expected = index.isMultiple(of: 2) ? 1000 : 10_000
            return try await self.present(valid: { self.table(in: self.window.contentView)?.numberOfRows == expected }) {
                self.state.rows = rows.filter { $0.code.localizedStandardContains(text) }
            }
        }
        if slowed {
            // Advance a generation for native selection too, so the injection reaches this input.
            try await recordSelection("selectOne")
            return
        }
        try await record("filterChange") { index in
            let remainder = abs(index) % 2
            return try await self.present(valid: { self.table(in: self.window.contentView)?.numberOfRows == 5000 }) {
                self.state.rows = rows.filter { $0.id % 2 == remainder }
            }
        }
        try await record("sort") { index in
            try await self.present(valid: { self.table(in: self.window.contentView)?.numberOfRows == 10_000 }) {
                self.state.rows = rows.sorted { index.isMultiple(of: 2) ? $0.code < $1.code : $0.code > $1.code }
            }
        }
        _ = try await present(valid: { self.table(in: self.window.contentView)?.numberOfRows == 10_000 }) { state.rows = rows }
        for kind in ["selectOne", "selectRange", "selectAll", "toggleOne"] { try await recordSelection(kind) }
        try await record("savedColor") { index in
            try await self.present(valid: { self.state.paintedGeneration == self.state.generation }) {
                self.state.rows[0].lightness = index.isMultiple(of: 2) ? 25 : 75
            }
        }
        try await record("showCollection", limit: 1000, label: "maximum <= 1000 ms") { _ in
            _ = try await self.present(paint: false, valid: { self.table(in: self.window.contentView)?.numberOfRows == 0 }) { self.state.rows = [] }
            return try await self.present(valid: { self.table(in: self.window.contentView)?.numberOfRows == 10_000 }) { self.state.rows = rows }
        }
        try await recordPaging()
    }
    private func recordSelection(_ kind: String) async throws {
        try await record(kind) { index in
            let table = try self.table()
            let indexes: IndexSet
            switch kind {
            case "selectOne": indexes = IndexSet(integer: abs(index) % 20)
            case "selectRange": indexes = IndexSet(integersIn: (abs(index) % 10)..<(abs(index) % 10 + 10))
            case "selectAll":
                _ = try await self.present(paint: false, valid: { table.selectedRowIndexes.isEmpty }) {
                    table.deselectAll(nil); table.needsDisplay = true
                }
                indexes = IndexSet(integersIn: 0..<10_000)
            default:
                _ = try await self.present(paint: false, valid: { table.selectedRowIndexes.isEmpty }) {
                    table.deselectAll(nil); table.needsDisplay = true
                }
                var toggled = table.selectedRowIndexes
                let row = abs(index) % 20
                if toggled.contains(row) { toggled.remove(row) } else { toggled.insert(row) }
                indexes = toggled
            }
            return try await self.present(paint: false, valid: { table.selectedRowIndexes == indexes }) {
                table.selectRowIndexes(indexes, byExtendingSelection: false)
                table.needsDisplay = true
            }
        }
    }
    private func recordPaging() async throws {
        let table = try table()
        func traverse() async throws -> Double {
            let start = CACurrentMediaTime()
            var row = 0
            while row < 10_000 {
                let target = row
                _ = try await present(paint: false, valid: {
                    let visible = table.rows(in: table.visibleRect)
                    return visible.location <= target && NSMaxRange(visible) > target
                }) {
                    guard let scroll = table.enclosingScrollView else { throw MeasurementError.failed("No table scroll view") }
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: target).minY))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    table.needsDisplay = true
                }
                let visible = table.rows(in: table.visibleRect)
                let next = NSMaxRange(visible)
                guard next > row else { throw MeasurementError.failed("Paging did not advance") }
                row = next
            }
            return (CACurrentMediaTime() - start) * 1000
        }
        inputName = "pagingEveryRow"; repeatIndex = -1
        let warmUp = try await traverse()
        blocks.resetFigure(); missedFrames = 0; frameSlots = 0; previousFrame = 0; harnessWork = []
        var values: [Double] = []
        // Each pass shows every row, so three give about a thousand pages to count frames over.
        for index in 0..<3 {
            repeatIndex = index
            values.append(try await traverse())
            storePaging(values, warmUp: warmUp)
            fputs("Paging traversal \(index + 1)/3\n", stderr)
        }
    }
    private func storePaging(_ values: [Double], warmUp: Double) {
        let share = Double(missedFrames) / Double(max(1, frameSlots))
        figures["pagingEveryRow"] = MeasurementFigure(latency: MeasurementSummary(values, limit: .greatestFiniteMagnitude),
            samplesMS: values, inputWorkMedianMS: MeasurementSummary(harnessWork, limit: .greatestFiniteMagnitude).medianMS,
            inputWork: "native table scrolling call", warmUpMS: warmUp,
            frameDetection: "table visible rows and next display-link timestamp",
            missedFrameShare: share, longestMainThreadBlockMS: blocks.figure * 1000,
            limit: "missed-frame share <= 0.01", met: share <= 0.01)
    }
    private func finish() throws {
        link?.invalidate()
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        if measuring, busySince > 0 { blocks.record(CACurrentMediaTime() - busySince) }
        let longest = blocks.longest * 1000
        if slowed && (!slowedRunVerified(delays: state.delayCount, repeats: figures.values.reduce(0) { $0 + $1.latency.count }, samples: figures.values.flatMap(\.samplesMS)) || !figures.values.contains(where: { !$0.met })) {
            throw MeasurementError.failed("Deliberately slowed table did not inject its delay and report a miss")
        }
        func systemString(_ name: String) -> String {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return "unavailable" }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "unavailable" }
            return String(cString: buffer)
        }
        let machineName = systemString("hw.model")
        let output: [String: Any] = [
            "schemaVersion": 2, "seed": seed, "rows": 10_000, "extraColumns": 20, "charactersPerColumn": 200,
            "slowed": slowed, "slowInjectionCount": state.delayCount,
            "minimumInjectedDelayMS": slowed ? state.minimumDelay * 1000 : 0, "machine": machineName, "processor": systemString("machdep.cpu.brand_string"),
            "logicalProcessors": ProcessInfo.processInfo.processorCount,
            "macOSVersionAndBuild": ProcessInfo.processInfo.operatingSystemVersionString,
            "displayRefreshRateHz": 1 / period, "buildConfiguration": "Release",
            "elapsedSeconds": CACurrentMediaTime() - started, "longestMainThreadBlockMS": longest,
            "mainThreadLimitMet": longest < 1000,
            "frameDetection": "per figure",
            "firstFillMS": firstFillMS ?? NSNull(),
            "presentationVerified": false,
            "frameSamplingErrorMS": period * 1000,
            "compositorErrorBound": "unbounded: compositor presentation is not observed",
            "figures": try JSONSerialization.jsonObject(with: JSONEncoder().encode(figures))
        ]
        try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
            .write(to: folder.appendingPathComponent("table-measurement.json"), options: .atomic)
        exit(0)
    }
    private func fail(_ message: String) -> Never {
        if measuring, busySince > 0 { blocks.record(CACurrentMediaTime() - busySince) }
        let output: [String: Any] = ["measurementError": message,
            "input": inputName, "repeatIndex": repeatIndex,
            "tableRowCount": table(in: window.contentView)?.numberOfRows ?? -1,
            "generation": state.generation, "paintedGeneration": state.paintedGeneration,
            "valid": valid?() ?? false, "waitLongestMainThreadBlockMS": blocks.wait * 1000,
            "longestMainThreadBlockMS": blocks.longest * 1000, "mainThreadLimitMet": blocks.longest < 1,
            "firstFillMS": firstFillMS ?? NSNull(),
            "figures": (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(figures))) ?? [:]]
        if let data = try? JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: folder.appendingPathComponent("table-measurement.json"), options: .atomic)
        }
        fputs("Table measurement failed: \(message)\n", stderr)
        exit(1)
    }
}

private enum MeasurementError: Error { case failed(String) }

@MainActor
enum TableMeasurement {
    static func runIfRequested() {
        guard let folder = ProcessInfo.processInfo.environment["SPECTRO_TABLE_MEASUREMENT"] else { return }
        guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder) else {
            fatalError("SPECTRO_TABLE_MEASUREMENT must name an existing isolated folder")
        }
        #if DEBUG
        fatalError("Table measurement requires Release configuration")
        #else
        NSApplication.shared.setActivationPolicy(.accessory)
        let run = MeasurementRun(folder: URL(fileURLWithPath: folder, isDirectory: true),
                                 slowed: ProcessInfo.processInfo.environment["SPECTRO_TABLE_SLOW"] == "1")
        run.start()
        withExtendedLifetime(run) { NSApplication.shared.run() }
        exit(1)
        #endif
    }
}
#endif
