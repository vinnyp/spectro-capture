import Foundation
import SpectroCore
import Synchronization
import XCTest

private final class InteractionProbe: EngineListener, Sendable {
    let events = Mutex<[EngineEvent]>([])
    func onEvent(event: EngineEvent) { events.withLock { $0.append(event) } }
    func next() throws -> EngineEvent {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if let event = events.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { return event }
            Thread.sleep(forTimeInterval: 0)
        }
        throw InteractionFailure.deliveryHung
    }
}
private enum InteractionFailure: Error { case deliveryHung, wrongEvent }

final class InteractionTests: XCTestCase {
    func testBatchAcknowledgementAndRefusalCrossTheBoundary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let events = InteractionProbe()
        let engine = CaptureEngine.demo(listener: events)
        defer { try? engine.shutdown() }
        let entry = Interaction(sessionId: nil, elapsedMs: 0, recordedAt: "2027-01-01T00:00:00.000Z",
                                version: "takeover", step: nil, kind: "run_started", action: nil,
                                input: nil, surface: nil, outcome: nil, reason: nil, itemId: nil,
                                targetItemId: nil, needed: nil, waiting: false)
        try engine.recordInteractions(number: 1, entries: [entry])
        guard case let .interactionsAnswered(number, refusal) = try events.next() else { throw InteractionFailure.wrongEvent }
        XCTAssertEqual(number, 1); XCTAssertEqual(refusal, .noFile)
        try engine.createFile(path: directory.appendingPathComponent("run.spectro").path,
                              lock: directory.appendingPathComponent("owner").path)
        guard case .fileReady = try events.next() else { throw InteractionFailure.wrongEvent }
        try engine.recordInteractions(number: 2, entries: [entry])
        try engine.recordInteractions(number: 2, entries: [entry])
        try engine.recordInteractions(number: 3, entries: [])
        for expected in [UInt64(2), 3] {
            guard case let .interactionsAnswered(answer, failure) = try events.next() else { throw InteractionFailure.wrongEvent }
            XCTAssertEqual(answer, expected); XCTAssertNil(failure)
        }
        try engine.prepareToQuit()
        guard case .readyToQuit = try events.next() else { throw InteractionFailure.wrongEvent }
    }
}
