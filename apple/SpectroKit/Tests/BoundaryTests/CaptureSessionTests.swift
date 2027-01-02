import Foundation
import Synchronization
import XCTest
import SpectroCore

private final class CaptureProbe: EngineListener, Sendable {
    private let events = Mutex<[EngineEvent]>([])
    func onEvent(event: EngineEvent) { events.withLock { $0.append(event) } }
    func next(clock: TestClock) throws -> EngineEvent {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            clock.advance(nanoseconds: 0)
            if let event = events.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { return event }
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
            try engine.trigger(row: row)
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
        try engine.saveRow(row: row)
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
