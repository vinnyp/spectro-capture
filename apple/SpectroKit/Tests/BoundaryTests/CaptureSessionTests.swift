import Foundation
import Synchronization
import XCTest
import SpectroCore

private final class CaptureProbe: EngineListener, Sendable {
    private let events = Mutex<[EngineEvent]>([])
    func onEvent(event: EngineEvent) { events.withLock { $0.append(event) } }
    func next(clock: TestClock, all: Bool = false) throws -> EngineEvent {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            clock.advance(nanoseconds: 0)
            if let event = events.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) {
                if all { return event }
                switch event {
                case .captureStateChanged, .reviewListChanged, .commandAnswered: continue
                default: return event
                }
            }
            Thread.sleep(forTimeInterval: 0)
        }
        throw CaptureFailure.deliveryHung
    }
}
private enum CaptureFailure: Error { case deliveryHung, wrongEvent }

final class CaptureSessionTests: XCTestCase {
    func testDemoDeviceSavesAFullRowOnTheTestClock() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(), events = CaptureProbe()
        let engine = CaptureEngine.demoWithTestClock(listener: events, clock: clock)
        defer { try? engine.shutdown() }
        try engine.createFile(path: directory.appendingPathComponent("demo.sqlite").path, lock: directory.appendingPathComponent("owner").path)
        guard case .fileReady = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        try engine.createCollection(name: "Synthetic", rows: [NewItem(code: "SYN-A", name: nil, alternateCode: nil, alternateName: nil)])
        guard case let .collectionCreated(id) = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        try engine.connect(device: "demo", initiator: .user)
        guard case .connecting = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        guard case .connected = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        try engine.startCapture(collection: id, facts: ShellFacts(freeBytes: 2_000_000_000, outputMuted: false))
        guard case let .preflightReport(report) = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        XCTAssertEqual(report.authorization, .notApplicableSimulated)
        guard case let .captureStarted(_, collection, resumed, row, needed) = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        XCTAssertEqual(collection, id); XCTAssertFalse(resumed); XCTAssertEqual(needed, 3)
        guard case .sessionStarted = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        guard let row else { throw CaptureFailure.wrongEvent }
        for accepted in 1...3 {
            let scheduled = clock.scheduledTasks()
            try engine.command(number: UInt64(accepted), command: .trigger(row: row))
            guard case .triggerAccepted = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
            let deadline = ContinuousClock.now + .seconds(20)
            while clock.scheduledTasks() < scheduled + 2 && ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0) }
            XCTAssertGreaterThanOrEqual(clock.scheduledTasks(), scheduled + 2)
            clock.advance(nanoseconds: 1_500_000_000)
            guard case .measurement = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
            guard case let .sampleAccepted(savedRow, index, sampleColor, count, total) = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
            XCTAssertEqual(index, UInt8(accepted)); XCTAssertTrue(sampleColor.l.isFinite)
            XCTAssertEqual(savedRow, row); XCTAssertEqual(count, UInt8(accepted)); XCTAssertEqual(total, 3)
        }
        try engine.command(number: 4, command: .save(row: row))
        guard case .savingRow(row: row) = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        guard case let .rowSaved(savedRow, color, spread, next) = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        XCTAssertEqual(savedRow, row); XCTAssertNil(next); XCTAssertGreaterThan(spread!, 0)
        XCTAssertEqual(color.xyz.count, 3); XCTAssertGreaterThan(color.l, 0)
        XCTAssertEqual(try cannotShow(xyz: color.xyz, display: nil), color.outsideSrgb)
        guard case .captureComplete = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
        try engine.prepareToQuit()
        guard case .readyToQuit = try events.next(clock: clock) else { throw CaptureFailure.wrongEvent }
    }
}


extension CaptureSessionTests {
    func testPauseSkipFlagReviewAndCompletionCrossTheRealBoundary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(), events = CaptureProbe()
        let engine = CaptureEngine.demoWithTestClock(listener: events, clock: clock)
        defer { try? engine.shutdown() }
        var seen: [EngineEvent] = []
        func until(_ matches: (EngineEvent) -> Bool) throws -> EngineEvent {
            while true {
                let event = try events.next(clock: clock, all: true)
                seen.append(event)
                if matches(event) { return event }
            }
        }
        func command(_ number: UInt64, _ action: CaptureCommand) throws {
            try engine.command(number: number, command: action)
            guard case let .commandAnswered(answer, rejection) = try until({
                if case let .commandAnswered(n, _) = $0 { return n == number }; return false
            }) else { throw CaptureFailure.wrongEvent }
            XCTAssertEqual(answer, number); XCTAssertNil(rejection)
        }
        func sample(_ number: UInt64, row: Int64) throws {
            let scheduled = clock.scheduledTasks()
            try command(number, .trigger(row: row))
            let deadline = ContinuousClock.now + .seconds(20)
            while clock.scheduledTasks() < scheduled + 2 && ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0) }
            XCTAssertGreaterThanOrEqual(clock.scheduledTasks(), scheduled + 2)
            clock.advance(nanoseconds: 1_500_000_000)
            _ = try until { if case .sampleAccepted = $0 { true } else { false } }
        }
        try engine.createFile(path: directory.appendingPathComponent("session.sqlite").path, lock: directory.appendingPathComponent("owner").path)
        _ = try until { if case .fileReady = $0 { true } else { false } }
        try engine.createCollection(name: "Synthetic actions", rows: ["SYN-1", "SYN-2"].map { NewItem(code: $0, name: nil, alternateCode: nil, alternateName: nil) })
        guard case let .collectionCreated(collection) = try until({ if case .collectionCreated = $0 { true } else { false } }) else { throw CaptureFailure.wrongEvent }
        try engine.loadCollection(id: collection)
        guard case let .collectionLoaded(_, rows, _) = try until({ if case .collectionLoaded = $0 { true } else { false } }) else { throw CaptureFailure.wrongEvent }
        let first = rows[0].id, second = rows[1].id
        XCTAssertFalse(rows[0].settled)
        try engine.connect(device: "demo", initiator: .user)
        _ = try until { if case .connected = $0 { true } else { false } }
        try engine.startCapture(collection: collection, facts: ShellFacts(freeBytes: 2_000_000_000, outputMuted: false))
        _ = try until { if case .sessionStarted = $0 { true } else { false } }
        try sample(1, row: first)
        try command(2, .pause)
        XCTAssertTrue(seen.contains { if case .samplesDiscarded(row: first, count: 1, reason: .paused) = $0 { true } else { false } })
        try command(3, .resume)
        try sample(4, row: first)
        try command(5, .skip(row: first))
        _ = try until { if case let .captureStateChanged(_, row, _) = $0 { row == second } else { false } }
        try sample(6, row: second)
        try command(7, .flag)
        _ = try until { if case .captureStateChanged(place: .review, currentRow: nil, paused: false) = $0 { true } else { false } }
        guard case let .reviewListChanged(aside) = try until({ if case let .reviewListChanged(rows) = $0 { rows.count == 2 } else { false } }) else { throw CaptureFailure.wrongEvent }
        XCTAssertEqual(aside.map(\.latestCause), [.skippedMidSet, .flaggedDamaged])
        XCTAssertEqual(aside.map(\.samplesKept), [1, 1])
        try command(8, .chooseReview(row: first))
        _ = try until { if case .captureStateChanged(place: .review, currentRow: first, paused: false) = $0 { true } else { false } }
        for number: UInt64 in 9...11 { try sample(number, row: first) }
        try command(12, .save(row: first))
        _ = try until { if case .rowSaved = $0 { true } else { false } }
        try command(13, .leaveSetAside(row: second))
        guard case let .captureComplete(_, captured, _, chain) = try until({ if case .captureComplete = $0 { true } else { false } }) else { throw CaptureFailure.wrongEvent }
        XCTAssertEqual(captured, 1); XCTAssertEqual(chain, 1)
        let answers = seen.compactMap { if case let .commandAnswered(number, _) = $0 { number } else { nil as UInt64? } }
        XCTAssertEqual(answers, Array(1...13))
    }
}
