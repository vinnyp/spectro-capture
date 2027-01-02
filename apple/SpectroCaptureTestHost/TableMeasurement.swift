import Foundation
import Synchronization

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

private struct MeasurementSummary: Encodable {
    private enum CodingKeys: String, CodingKey { case medianMS, percentile95MS, maximumMS, count }
    let medianMS: Double
    let percentile95MS: Double
    let maximumMS: Double
    let count: Int
    let met: Bool
    init(_ values: [Double], limit: Double) {
        precondition(values.allSatisfy { $0.isFinite && $0 >= 0 })
        guard !values.isEmpty else {
            count = 0; medianMS = 0; percentile95MS = 0; maximumMS = 0; met = false
            return
        }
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

private enum MeasurementStatus: String, Codable { case complete, timedOut, notMeasured }

private func measurementVerdict(status: MeasurementStatus, count: Int, required: Int,
                                met: Bool, waitBlockMS: Double, limit: Double, waitedMS: Double = 60_000) -> Bool? {
    if status == .timedOut { return waitBlockMS > limit && waitBlockMS >= waitedMS / 2 ? false : nil }
    guard status == .complete, count >= required else { return nil }
    return met
}

private func measurementCanContinue(timedOut: Bool, resetMatched: Bool) -> Bool { !timedOut || resetMatched }

private func measurementToggle(_ index: Int) -> IndexSet { IndexSet(integersIn: 0..<(index.isMultiple(of: 2) ? 3 : 4)) }

private let measurementInputs = ["searchKeystroke", "filterChange", "sort", "selectOne", "selectRange",
                                 "selectAll", "toggleOne", "savedColor", "showCollection", "pagingEveryRow"]

private struct MeasurementFigure: Encodable {
    var status = MeasurementStatus.notMeasured
    var requiredRepeats = 20
    var latency = MeasurementSummary([], limit: 100)
    var samplesMS: [Double] = []
    var inputWorkMedianMS = 0.0
    var inputWork = ""
    var warmUpMS = 0.0
    var frameDetection = ""
    var missedFrameShare = 0.0
    var longestMainThreadBlockMS = 0.0
    var waitLongestMainThreadBlockMS = 0.0
    var waitedMS = 0.0
    var updatedReceipts = 0
    var drawnReceipts = 0
    var firstVisibleRow = -1
    var limitMS = 100.0
    var limit = "p95 <= 100 ms"
    var met: Bool?
    mutating func decide(_ passed: Bool) {
        met = measurementVerdict(status: status, count: latency.count, required: requiredRepeats,
                                 met: passed, waitBlockMS: waitLongestMainThreadBlockMS, limit: limitMS, waitedMS: waitedMS)
    }
    static func empty(_ name: String) -> Self {
        var figure = Self()
        if name == "showCollection" { figure.limitMS = 1000; figure.limit = "maximum <= 1000 ms" }
        if name == "pagingEveryRow" { figure.requiredRepeats = 3; figure.limitMS = 1000; figure.limit = "missed-frame share <= 0.01" }
        return figure
    }
}

private final class MeasurementCheckpoint: Sendable {
    private let path: URL
    private let expired = Mutex(false)
    private struct Activity {
        var lastAlive = 0.0
        var busy = false
        var waitStarted = 0.0
        var waitBlock = 0.0
    }
    private let activity = Mutex(Activity())
    func alive(at now: Double, busy: Bool) {
        activity.withLock {
            if $0.busy, $0.waitStarted > 0 {
                $0.waitBlock = max($0.waitBlock, now - max($0.lastAlive, $0.waitStarted))
            }
            $0.lastAlive = now; $0.busy = busy
        }
    }
    func beginWait(at now: Double) { activity.withLock { $0.waitStarted = now; $0.waitBlock = 0 } }
    func endWait() { activity.withLock { $0.waitStarted = 0 } }
    func timing(at now: Double) -> (silence: Double, waited: Double, waitBlock: Double) {
        activity.withLock { state in
            (silence: state.busy ? max(0, now - state.lastAlive) * 1000 : 0,
             waited: state.waitStarted > 0 ? max(0, now - state.waitStarted) * 1000 : 0,
             waitBlock: max(state.waitBlock, state.busy && state.waitStarted > 0 ? now - max(state.lastAlive, state.waitStarted) : 0) * 1000)
        }
    }
    init(_ path: URL) { self.path = path }
    func write(_ output: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
        try expired.withLock { if !$0 { try data.write(to: path, options: .atomic) } }
    }
    func expire(at now: Double = ProcessInfo.processInfo.systemUptime) {
        expired.withLock { expired in
            expired = true
            var output = (try? Data(contentsOf: path)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let timing = timing(at: now)
            output["mainThreadSilenceMS"] = timing.silence
            let longest = max(output["longestMainThreadBlockMS"] as? Double ?? 0, timing.silence, timing.waitBlock)
            output["longestMainThreadBlockMS"] = longest
            output["mainThreadLimitMet"] = longest < 1000
            if let input = output["input"] as? String, var figures = output["figures"] as? [String: [String: Any]],
               var figure = figures[input], figure["status"] as? String != "complete", timing.waited > 0 {
                figure["status"] = "timedOut"; figure.removeValue(forKey: "met")
                let block = timing.waitBlock
                figure["waitLongestMainThreadBlockMS"] = block
                figure["longestMainThreadBlockMS"] = max(figure["longestMainThreadBlockMS"] as? Double ?? 0, block)
                figure["waitedMS"] = timing.waited
                if let met = measurementVerdict(status: .timedOut, count: 0, required: 20, met: false,
                    waitBlockMS: block, limit: figure["limitMS"] as? Double ?? 100, waitedMS: timing.waited) {
                    figure["met"] = met
                }
                figures[input] = figure; output["figures"] = figures
            }
            output["measurementError"] = "Harness exceeded 45 minutes"
            let prior = output["overall"] as? String ?? ""
            output["overall"] = ((prior.contains("missed") || longest >= 1000) ? "missed; " : "") + "timed out; incomplete (45-minute limit)"
            if let data = try? JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: path, options: .atomic)
            }
        }
    }
}

#if TABLE_MEASUREMENT_CHECKS
@main
private enum MeasurementChecks {
    private static var failures = 0
    private static func check(_ condition: Bool, _ message: String) {
        if !condition { fputs("Check failed: \(message)\n", stderr); failures += 1 }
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
        check(measurementVerdict(status: .timedOut, count: 3, required: 20, met: true, waitBlockMS: 90, limit: 100) == nil, "partial timeout has no passing verdict")
        check(measurementVerdict(status: .timedOut, count: 3, required: 20, met: true, waitBlockMS: 101, limit: 100) == nil, "short block during long timeout proves nothing")
        check(measurementVerdict(status: .complete, count: 19, required: 20, met: true, waitBlockMS: 0, limit: 100) == nil, "short complete input has no verdict")
        check(measurementVerdict(status: .complete, count: 20, required: 20, met: true, waitBlockMS: 0, limit: 100) == true, "complete input can pass")
        check(measurementCanContinue(timedOut: true, resetMatched: true), "timeout continues after matching reset")
        check(!measurementCanContinue(timedOut: true, resetMatched: false), "failed reset stops remaining inputs")
        check(measurementCanContinue(timedOut: false, resetMatched: false), "complete input needs no recovery")
        check(measurementToggle(-1) == IndexSet(integersIn: 0..<4), "toggle warmup adds to fixed selection")
        check(measurementToggle(0) == IndexSet(integersIn: 0..<3), "toggle removes one row")
        check(measurementToggle(1) == IndexSet(integersIn: 0..<4), "toggle adds one row")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("table-checks-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("measurement.json")
        let checkpoint = MeasurementCheckpoint(path)
        try! checkpoint.write(["overall": "missed", "figures": ["sort": ["status": "timedOut", "samplesMS": [1, 2, 3]]]])
        checkpoint.expire()
        let saved = try! JSONSerialization.jsonObject(with: Data(contentsOf: path)) as! [String: Any]
        check((saved["overall"] as? String)?.contains("missed") == true, "45-minute limit keeps prior miss in overall result")
        check(saved["mainThreadSilenceMS"] as? Double != nil, "expiry records main-thread silence")
        check(saved["measurementError"] as? String == "Harness exceeded 45 minutes", "45-minute limit message")
        let savedFigures = saved["figures"] as? [String: [String: Any]]
        check(savedFigures?["sort"]?["samplesMS"] as? [Int] == [1, 2, 3], "45-minute limit preserves partial samples")
        check(measurementVerdict(status: .timedOut, count: 0, required: 20, met: true,
            waitBlockMS: 30_000, limit: 100, waitedMS: 60_000) == false, "half the wait blocked misses")
        check(measurementVerdict(status: .timedOut, count: 0, required: 20, met: true,
            waitBlockMS: 29_999, limit: 100, waitedMS: 60_000) == nil, "less than half the wait has no verdict")
        let hungPath = directory.appendingPathComponent("hung.json")
        let hung = MeasurementCheckpoint(hungPath)
        try! hung.write(["input": "sort", "mainThreadLimitMet": true, "longestMainThreadBlockMS": 12,
                         "figures": ["sort": ["status": "notMeasured", "limitMS": 100]]])
        hung.alive(at: 10, busy: true)
        hung.beginWait(at: 11)
        hung.expire(at: 71)
        let hungSaved = try! JSONSerialization.jsonObject(with: Data(contentsOf: hungPath)) as! [String: Any]
        check(hungSaved["mainThreadSilenceMS"] as? Double == 61_000, "hung wake silence recorded")
        check(hungSaved["longestMainThreadBlockMS"] as? Double == 61_000 && hungSaved["mainThreadLimitMet"] as? Bool == false,
              "hung wake fails main-thread limit")
        let hungFigures = hungSaved["figures"] as! [String: [String: Any]]
        check(hungFigures["sort"]?["waitLongestMainThreadBlockMS"] as? Double == 60_000 && hungFigures["sort"]?["longestMainThreadBlockMS"] as? Double == 60_000 && hungFigures["sort"]?["met"] as? Bool == false,
              "hung input receives wait block and decided miss")
        let briefPath = directory.appendingPathComponent("brief.json")
        let brief = MeasurementCheckpoint(briefPath)
        try! brief.write(["input": "sort", "figures": ["sort": ["status": "notMeasured",
                         "waitLongestMainThreadBlockMS": 60_000, "limitMS": 100]]])
        brief.beginWait(at: 10); brief.alive(at: 10, busy: true); brief.alive(at: 10.101, busy: false)
        brief.expire(at: 70)
        let briefSaved = try! JSONSerialization.jsonObject(with: Data(contentsOf: briefPath)) as! [String: Any]
        let briefFigures = briefSaved["figures"] as! [String: [String: Any]]
        check(abs((briefFigures["sort"]?["waitLongestMainThreadBlockMS"] as? Double ?? 0) - 101) < 0.001 && briefFigures["sort"]?["met"] == nil,
              "expiry uses only blocks in current wait, not earlier repeats")
        let idlePath = directory.appendingPathComponent("idle.json")
        let idle = MeasurementCheckpoint(idlePath)
        try! idle.write(["longestMainThreadBlockMS": 12])
        idle.alive(at: 10, busy: true); idle.alive(at: 11, busy: false)
        idle.expire(at: 71)
        let idleSaved = try! JSONSerialization.jsonObject(with: Data(contentsOf: idlePath)) as! [String: Any]
        check(idleSaved["mainThreadSilenceMS"] as? Double == 0 && idleSaved["longestMainThreadBlockMS"] as? Double == 12,
              "sleeping run loop is not silent-busy")
        if failures > 0 { exit(1) }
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
    var updatedRows: Set<Int> = []
    var drawnRows: [Int: Double] = [:]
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
                    .background(PaintReceipt(state: state, generation: state.generation, row: row.id))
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
    let row: Int
    func makeNSView(context: Context) -> Receipt { Receipt() }
    func updateNSView(_ view: Receipt, context: Context) {
        view.state = state; view.generation = generation; view.row = row; view.needsDisplay = true
        if generation == state.generation { state.updatedRows.insert(row) }
    }
    final class Receipt: NSView {
        weak var state: MeasurementState?
        var generation = -1
        var row = -1
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard let state, generation == state.generation, state.drawnRows[row] == nil else { return }
            let generation = generation, row = row
            DispatchQueue.main.async { [weak self, weak state] in
                guard let self, let state, generation == state.generation, self.generation == generation, self.row == row, state.drawnRows[row] == nil else { return }
                self.window?.flush()
                state.paintedGeneration = generation
                state.paintedAt = CACurrentMediaTime()
                state.drawnRows[row] = state.paintedAt
            }
        }
    }
}

private final class MeasurementPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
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
    var figures: [String: MeasurementFigure]
    let expectedInputs: [String]
    var expectedFirstRow: Int?
    var resetFailed = false
    let checkpoint: MeasurementCheckpoint
    let started = CACurrentMediaTime()

    init(folder: URL, slowed: Bool) {
        self.folder = folder; self.slowed = slowed
        checkpoint = MeasurementCheckpoint(folder.appendingPathComponent("table-measurement.json"))
        expectedInputs = slowed ? ["searchKeystroke", "selectOne"] : measurementInputs
        figures = Dictionary(uniqueKeysWithValues: expectedInputs.map { ($0, MeasurementFigure.empty($0)) })
        state.slowed = slowed
        super.init()
    }

    func start() {
        persist()
        let checkpoint = checkpoint
        checkpoint.alive(at: CACurrentMediaTime(), busy: true)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2700) {
            checkpoint.expire()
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
                    let now = CACurrentMediaTime()
                    self.checkpoint.alive(at: now, busy: activity == .afterWaiting)
                    if activity == .afterWaiting { self.busySince = now }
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
        let rowDrawn = expectedFirstRow.flatMap { state.drawnRows[$0] }
        let drawn = needsPaint ? (rowDrawn ?? state.paintedAt) : inputCompletedAt
        let painted = !needsPaint || (state.paintedGeneration == state.generation &&
            (expectedFirstRow == nil || rowDrawn != nil))
        switch measurementFrame(timestamp: link.timestamp, callback: now, drawn: drawn, deadline: deadline,
                                valid: valid?() == true && (expectedFirstRow == nil || firstVisibleRow() == expectedFirstRow), painted: painted) {
        case .ready:
            self.continuation = nil
            let elapsed = (link.timestamp - pendingSince) * 1000
            DispatchQueue.main.async { continuation.resume(returning: elapsed) }
        case .timedOut:
            self.continuation = nil
            continuation.resume(throwing: MeasurementError.timedOut)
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
    private func present(paint: Bool = true, firstRow: Int? = nil, valid: @escaping () -> Bool,
                         action: () throws -> Void) async throws -> Double {
        try await withCheckedThrowingContinuation { continuation in
            precondition(self.continuation == nil)
            self.continuation = continuation
            pendingSince = CACurrentMediaTime(); deadline = pendingSince + 60
            checkpoint.beginWait(at: pendingSince)
            blocks.resetWait()
            needsPaint = paint; self.valid = valid; expectedFirstRow = firstRow
            if paint || slowed {
                state.updatedRows = []; state.drawnRows = [:]
                state.generation += 1
            }
            do {
                try action()
                harnessWork.append((CACurrentMediaTime() - pendingSince) * 1000)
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
        persist()
        blocks.resetFigure(); harnessWork = []
        var values: [Double] = []
        var warmUp = 0.0
        do {
            warmUp = try await operation(-1)
            blocks.resetFigure(); missedFrames = 0; frameSlots = 0; previousFrame = 0; harnessWork = []
            let began = CACurrentMediaTime()
            for index in 0..<100 where index < 20 || CACurrentMediaTime() - began < 60 {
                repeatIndex = index
                values.append(try await operation(index))
                storeFigure(name, values: values, warmUp: warmUp, limit: limit, label: label, status: .notMeasured)
            }
            storeFigure(name, values: values, warmUp: warmUp, limit: limit, label: label, status: .complete)
        } catch MeasurementError.timedOut {
            storeFigure(name, values: values, warmUp: warmUp, limit: limit, label: label, status: .timedOut)
        }
    }
    private func storeFigure(_ name: String, values: [Double], warmUp: Double, limit: Double, label: String,
                             status: MeasurementStatus, passed: Bool? = nil) {
        let summary = MeasurementSummary(values, limit: limit)
        let native = name.hasPrefix("select") || name == "toggleOne"
        var figure = MeasurementFigure.empty(name)
        figure.status = status; figure.latency = summary; figure.samplesMS = values
        figure.inputWorkMedianMS = MeasurementSummary(harnessWork, limit: limit).medianMS
        figure.inputWork = native ? "native table selection call" : "in-memory input mutation"
        figure.warmUpMS = warmUp
        figure.frameDetection = native ? "table state and next display-link timestamp" : "cell draw, window flush, subsequent display-link timestamp"
        figure.missedFrameShare = Double(missedFrames) / Double(max(1, frameSlots))
        figure.longestMainThreadBlockMS = blocks.figure * 1000
        let timing = checkpoint.timing(at: CACurrentMediaTime())
        figure.waitLongestMainThreadBlockMS = timing.waitBlock
        figure.waitedMS = timing.waited
        checkpoint.endWait()
        figure.updatedReceipts = state.updatedRows.count; figure.drawnReceipts = state.drawnRows.count
        figure.firstVisibleRow = firstVisibleRow() ?? -1
        figure.limitMS = limit; figure.limit = label
        figure.decide(passed ?? (name == "showCollection" ? summary.maximumMS <= limit : summary.met))
        figures[name] = figure
        persist()
    }
    private func firstVisibleRow() -> Int? {
        guard let table = table(in: window.contentView) else { return nil }
        let index = table.rows(in: table.visibleRect).location
        return state.rows.indices.contains(index) ? state.rows[index].id : nil
    }
    private func recover(_ rows: [MeasurementRow]) async throws -> Bool {
        let timedOut = figures[inputName]?.status == .timedOut
        guard timedOut else { return measurementCanContinue(timedOut: false, resetMatched: false) }
        do {
            _ = try await present(firstRow: rows.first?.id, valid: {
                self.table(in: self.window.contentView)?.numberOfRows == rows.count && self.firstVisibleRow() == rows.first?.id
            }) {
                self.state.rows = rows; self.state.selection = []
                self.table(in: self.window.contentView)?.scrollRowToVisible(0)
            }
            return measurementCanContinue(timedOut: true, resetMatched: true)
        } catch MeasurementError.timedOut {
            resetFailed = true; persist()
            return measurementCanContinue(timedOut: true, resetMatched: false)
        }
    }
    private func measure() async throws {
        let rows = measurementRows(seed: seed)
        guard rows == measurementRows(seed: seed), rows != measurementRows(seed: seed + 1),
              rows.count == 10_000, rows.allSatisfy({ $0.columns.count == 20 && $0.columns.allSatisfy { $0.count == 200 } }) else {
            throw MeasurementError.failed("Fixture self-check failed")
        }
        measuring = true; busySince = CACurrentMediaTime()
        checkpoint.alive(at: busySince, busy: true)
        firstFillMS = try await present(firstRow: rows.first?.id, valid: { self.table(in: self.window.contentView)?.numberOfRows == rows.count }) { state.rows = rows }
        try await record("searchKeystroke") { index in
            let text = index.isMultiple(of: 2) ? "SC-00" : "SC-0"
            let expected = index.isMultiple(of: 2) ? 1000 : 10_000
            return try await self.present(firstRow: 0, valid: { self.table(in: self.window.contentView)?.numberOfRows == expected }) {
                self.state.rows = rows.filter { $0.code.localizedStandardContains(text) }
            }
        }
        guard try await recover(rows) else { return }
        if slowed {
            // Advance a generation for native selection too, so the injection reaches this input.
            try await recordSelection("selectOne")
            return
        }
        try await record("filterChange") { index in
            let remainder = abs(index) % 2
            return try await self.present(firstRow: remainder, valid: { self.table(in: self.window.contentView)?.numberOfRows == 5000 }) {
                self.state.rows = rows.filter { $0.id % 2 == remainder }
            }
        }
        guard try await recover(rows) else { return }
        try await record("sort") { index in
            try await self.present(firstRow: index.isMultiple(of: 2) ? 0 : 9999, valid: { self.table(in: self.window.contentView)?.numberOfRows == 10_000 }) {
                self.state.rows = rows.sorted { index.isMultiple(of: 2) ? $0.code < $1.code : $0.code > $1.code }
            }
        }
        guard try await recover(rows) else { return }
        _ = try await present(firstRow: 0, valid: { self.table(in: self.window.contentView)?.numberOfRows == 10_000 }) { state.rows = rows }
        for kind in ["selectOne", "selectRange", "selectAll", "toggleOne"] {
            try await recordSelection(kind)
            guard try await recover(rows) else { return }
        }
        try await record("savedColor") { index in
            try await self.present(valid: { self.state.paintedGeneration == self.state.generation }) {
                self.state.rows[0].lightness = index.isMultiple(of: 2) ? 25 : 75
            }
        }
        guard try await recover(rows) else { return }
        try await record("showCollection", limit: 1000, label: "maximum <= 1000 ms") { _ in
            _ = try await self.present(paint: false, valid: { self.table(in: self.window.contentView)?.numberOfRows == 0 }) { self.state.rows = [] }
            return try await self.present(firstRow: 0, valid: { self.table(in: self.window.contentView)?.numberOfRows == 10_000 }) { self.state.rows = rows }
        }
        guard try await recover(rows) else { return }
        try await recordPaging()
    }
    private func recordSelection(_ kind: String) async throws {
        try await record(kind) { index in
            let table = try self.table()
            if kind == "toggleOne", index == -1 {
                _ = try await self.present(paint: false, valid: { table.selectedRowIndexes == IndexSet(integersIn: 0..<3) }) {
                    table.selectRowIndexes(IndexSet(integersIn: 0..<3), byExtendingSelection: false)
                    table.needsDisplay = true
                }
            }
            let indexes: IndexSet
            switch kind {
            case "selectOne": indexes = IndexSet(integer: abs(index) % 20)
            case "selectRange": indexes = IndexSet(integersIn: (abs(index) % 10)..<(abs(index) % 10 + 10))
            case "selectAll":
                _ = try await self.present(paint: false, valid: { table.selectedRowIndexes.isEmpty }) {
                    table.deselectAll(nil); table.needsDisplay = true
                }
                indexes = IndexSet(integersIn: 0..<10_000)
            default: indexes = measurementToggle(index)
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
        persist()
        var warmUp = 0.0
        var values: [Double] = []
        blocks.resetFigure(); harnessWork = []
        do {
            warmUp = try await traverse()
            blocks.resetFigure(); missedFrames = 0; frameSlots = 0; previousFrame = 0; harnessWork = []
            // Each pass shows every row, so three give about a thousand pages to count frames over.
            for index in 0..<3 {
                repeatIndex = index
                values.append(try await traverse())
                storePaging(values, warmUp: warmUp, status: .notMeasured)
                fputs("Paging traversal \(index + 1)/3\n", stderr)
            }
            storePaging(values, warmUp: warmUp, status: .complete)
        } catch MeasurementError.timedOut {
            storePaging(values, warmUp: warmUp, status: .timedOut)
        }
    }
    private func storePaging(_ values: [Double], warmUp: Double, status: MeasurementStatus) {
        storeFigure("pagingEveryRow", values: values, warmUp: warmUp, limit: 1000,
                    label: "missed-frame share <= 0.01", status: status,
                    passed: Double(missedFrames) / Double(max(1, frameSlots)) <= 0.01)
    }
    private func finish() throws {
        link?.invalidate()
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        if measuring, busySince > 0 { blocks.record(CACurrentMediaTime() - busySince) }
        let longest = blocks.longest * 1000
        if slowed && (!slowedRunVerified(delays: state.delayCount, repeats: figures.values.reduce(0) { $0 + $1.latency.count }, samples: figures.values.flatMap(\.samplesMS)) || !figures.values.contains(where: { $0.met == false })) {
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
            "schemaVersion": 3, "expectedInputs": expectedInputs, "seed": seed, "rows": 10_000, "extraColumns": 20, "charactersPerColumn": 200,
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
        var result = output
        result["overall"] = overall
        result["resetFailed"] = resetFailed
        try checkpoint.write(result)
        exit(incomplete ? 1 : 0)
    }
    private var incomplete: Bool { resetFailed || figures.values.contains { $0.status != .complete } }
    private var overall: String {
        let missed = blocks.longest >= 1 || figures.values.contains { $0.met == false }
        let timeout = figures.values.contains { $0.status == .timedOut }
        let parts = [missed ? "missed" : nil, timeout ? "timed out" : nil,
                     incomplete ? "incomplete / not measured" : nil].compactMap { $0 }
        return parts.isEmpty ? "met" : parts.joined(separator: "; ")
    }
    private func persist() {
        let output: [String: Any] = ["schemaVersion": 3, "expectedInputs": expectedInputs, "overall": overall, "resetFailed": resetFailed,
            "input": inputName, "repeatIndex": repeatIndex, "firstFillMS": firstFillMS ?? NSNull(),
            "longestMainThreadBlockMS": blocks.longest * 1000, "mainThreadLimitMet": blocks.longest < 1,
            "figures": (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(figures))) ?? [:]]
        try? checkpoint.write(output)
    }
    private func fail(_ message: String) -> Never {
        if measuring, busySince > 0 { blocks.record(CACurrentMediaTime() - busySince) }
        let output: [String: Any] = ["schemaVersion": 3, "expectedInputs": expectedInputs,
            "overall": overall + "; incomplete (" + message + ")", "measurementError": message,
            "updatedReceipts": state.updatedRows.count, "drawnReceipts": state.drawnRows.count,
            "firstVisibleRow": firstVisibleRow() ?? -1,
            "input": inputName, "repeatIndex": repeatIndex,
            "tableRowCount": table(in: window.contentView)?.numberOfRows ?? -1,
            "generation": state.generation, "paintedGeneration": state.paintedGeneration,
            "valid": valid?() ?? false, "waitLongestMainThreadBlockMS": blocks.wait * 1000,
            "longestMainThreadBlockMS": blocks.longest * 1000, "mainThreadLimitMet": blocks.longest < 1,
            "firstFillMS": firstFillMS ?? NSNull(),
            "figures": (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(figures))) ?? [:]]
        try? checkpoint.write(output)
        fputs("Table measurement failed: \(message)\n", stderr)
        exit(1)
    }
}

private enum MeasurementError: Error { case failed(String), timedOut }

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
