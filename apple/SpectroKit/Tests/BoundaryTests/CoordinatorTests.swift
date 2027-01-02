import Foundation
import Synchronization
import XCTest
import SpectroCore
import SystemSeamsTesting

// Real waits only guard delivery: all device pacing and deadlines use BoundaryClock.
private final class Probe<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])
    private let ready = DispatchSemaphore(value: 0)
    func push(_ value: Value) { values.withLock { $0.append(value) }; ready.signal() }
    func next() throws -> Value {
        guard ready.wait(timeout: .now() + 20) == .success else { throw Failure.deliveryHung }
        let value = values.withLock { $0.removeFirst() }
        if let event = value as? EngineEvent {
            switch event {
            case .commandAnswered, .captureStateChanged, .reviewListChanged, .sessionSummary, .preflightReport, .captureStarted, .captureRefused, .sampleAccepted, .samplesDiscarded, .savingRow: return try next()
            default: break
            }
        }
        return value
    }
}
private final class Harness {
    let clock = BoundaryTestSupport.makeClock()
    let fake: FakeDevice
    let stream: EngineStream
    let events = Probe<EngineEvent>()
    let calls = Probe<(FakeDevice.Request, Bool)>()
    let consumer: Task<Void, Never>
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var prepared = false
    init() {
        let calls = self.calls
        fake = FakeDevice(clock: clock, onCall: { calls.push(($0, $1)) })
        let clock = self.clock, fake = self.fake
        stream = EngineStream { clock.makeEngine(device: fake, listener: $0) }
        let events = self.events, source = stream.events
        consumer = Task.detached { for await event in source { events.push(event) } }
    }
    var engine: CaptureEngine { stream.engine }
    func nextAfterCleanup() throws -> EngineEvent {
        while true {
            let event = try events.next()
            if case .staleResult = event { continue }
            return event
        }
    }
    func call(_ name: FakeDevice.Call, returned: Bool) throws -> FakeDevice.Request {
        while true {
            let (request, done) = try calls.next()
            if request.call == name && done == returned { return request }
        }
    }
    func connect() throws -> UInt64 {
        try engine.connect(device: "a", initiator: .user)
        guard case let .connecting(connection, _) = try events.next() else { throw Failure.wrongEvent }
        _ = try call(.connect, returned: true)
        clock.advance(0)
        guard case .connected = try events.next() else { throw Failure.wrongEvent }
        return connection
    }
    func start() throws {
        if !prepared {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try engine.createFile(path: directory.appendingPathComponent("test.sqlite").path, lock: directory.appendingPathComponent("owner").path)
            guard case .fileReady = try events.next() else { throw Failure.wrongEvent }
            try engine.createCollection(name: "Synthetic", rows: (0..<24).map { NewItem(code: "SYN-\($0)", name: nil, alternateCode: nil, alternateName: nil) })
            guard case .collectionCreated = try events.next() else { throw Failure.wrongEvent }
            prepared = true
        }
        try engine.startCapture(collection: 1, facts: ShellFacts(freeBytes: 2_000_000_000, outputMuted: false))
    }
    func scan(block: Bool = false) throws -> (UInt64, UInt64) {
        let c = try connect()
        try start()
        guard case .sessionStarted = try events.next() else { throw Failure.wrongEvent }
        fake.setSilent(true)
        if block { fake.block(.measure) }
        try engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        guard case let .triggerAccepted(connection, operation) = try events.next() else { throw Failure.wrongEvent }
        XCTAssertTrue(connection == c)
        _ = try call(.measure, returned: !block)
        return (connection, operation)
    }
    deinit { try? engine.shutdown(); fake.releaseCalls(); consumer.cancel() }
}
private enum Failure: Error { case wrongEvent, deliveryHung }

// macOS 15 cannot load Swift Testing bundles built by Xcode 27; XCTest bundles load there.
final class CoordinatorTests: XCTestCase {
    func testLinkedRustCoreVersion() {
        XCTAssertEqual(CoreVersion.current, "0.1.0")
    }
    func testSilentMeasurementRejectsImmediately() throws {
        let h = Harness(); _ = try h.scan()
        for _ in 0..<5 {
            try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
            XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .scanInFlight))
        }
        XCTAssertTrue(h.fake.requests.filter { $0.call == .measure }.count == 1)
    }
    func testUserConnectTakesOverBackground() throws {
        let h = Harness()
        h.fake.block(.connect)
        try h.engine.connect(device: "background", initiator: .background)
        guard case let .connecting(old, _) = try h.events.next() else { throw Failure.wrongEvent }
        _ = try h.call(.connect, returned: false)
        try h.engine.connect(device: "user", initiator: .user)
        XCTAssertTrue(try h.events.next() == .connectSuperseded(connection: old))
        h.clock.advance(1_999_999_999)
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .noSession))
        h.clock.advance(1)
        guard case let .connecting(new, _) = try h.events.next() else { throw Failure.wrongEvent }
        XCTAssertTrue(new != old)
        let target = try h.call(.connect, returned: false)
        XCTAssertEqual(target.device, "user")
        try h.engine.shutdown()
        XCTAssertTrue(try h.nextAfterCleanup() == .shutdown)
        try h.engine.shutdown()
        // Release the foreign calls before dropping the test's owned objects.
        h.fake.releaseCalls()
    }
    func testUserConnectCancelsPendingBackgroundBeforeDeadline() throws {
        let h = Harness()
        h.fake.setSilent(true)
        try h.engine.connect(device: "background", initiator: .background)
        guard case let .connecting(old, _) = try h.events.next() else { throw Failure.wrongEvent }
        _ = try h.call(.connect, returned: true)
        // The clock has not delivered the background connection result.
        try h.engine.connect(device: "user", initiator: .user)
        XCTAssertTrue(try h.events.next() == .connectSuperseded(connection: old))
        _ = try h.call(.cancel, returned: true)
        guard case let .connecting(new, _) = try h.events.next() else { throw Failure.wrongEvent }
        XCTAssertTrue(new > old)
        let target = try h.call(.connect, returned: true)
        XCTAssertEqual(target.device, "user")
        h.clock.advance(0)
        guard case let .connected(connection, _) = try h.nextAfterCleanup() else { throw Failure.wrongEvent }
        XCTAssertTrue(connection == new)
    }
    func testDisconnectHaltsSilentSession() throws {
        let h = Harness(); _ = try h.scan()
        try h.engine.disconnect()
        XCTAssertTrue(try h.events.next() == .halted(cause: .disconnected))
        XCTAssertTrue(try h.events.next() == .disconnected)
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .sessionHalted))
    }
    func testLivenessDeadlineIsExact() throws {
        let h = Harness(); _ = try h.scan()
        h.clock.advance(9_999_999_999)
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .scanInFlight))
        h.clock.advance(1)
        XCTAssertTrue(try h.events.next() == .halted(cause: .deviceNotResponding))
    }
    func testLateOldResultDoesNotChangeState() throws {
        let h = Harness(); let (c, o) = try h.scan()
        try h.engine.command(number: captureCommandNumber(), command: .end)
        XCTAssertTrue(try h.events.next() == .sessionEnded)
        h.fake.emit(DeviceEvent(connection: c, operation: o, kind: .measured(measurement: Measurement(identity: FakeDevice.identity, modes: [ModeReading(condition: .m0, spectrum: Spectrum(startNm: 400, stepNm: 10, reflectances: [0.2, 0.3, 0.4]), color: nil)], rawPayload: nil))))
        XCTAssertTrue(try h.events.next() == .staleResult(connection: c, operation: o))
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .noSession))
    }
    func testBlockedForeignMeasureStillRejectsAndShutsDownTwice() throws {
        let h = Harness(); _ = try h.scan(block: true)
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .scanInFlight))
        try h.engine.shutdown()
        XCTAssertTrue(try h.events.next() == .shutdown)
        try h.engine.shutdown()
        XCTAssertThrowsError(try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))) { XCTAssertTrue($0 is EngineError) }
        h.fake.releaseCalls()
    }
    func testSwiftFakePassesRustConformanceSuite() {
        let clock = BoundaryTestSupport.makeClock()
        let fake = FakeDevice(clock: clock)
        XCTAssertTrue(clock.runConformance(device: fake, cycle: fake.cycle))
    }
    func testUnexpectedSwiftErrorHasNamedMapping() throws {
        let h = Harness(); _ = try h.connect()
        try h.start(); _ = try h.events.next()
        h.fake.setUnexpectedError(true)
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        guard case .triggerAccepted = try h.events.next() else { throw Failure.wrongEvent }
        XCTAssertTrue(try h.events.next() == .halted(cause: .device(error: .UnrecognizedDeviceError)))
    }
    func testShutdownFinishesStreamWithoutRetainCycle() async throws {
        executionTimeAllowance = 60
        let clock = BoundaryTestSupport.makeClock()
        let fake = FakeDevice(clock: clock)
        var stream: EngineStream? = EngineStream { clock.makeEngine(device: fake, listener: $0) }
        weak let weakStream = stream
        let events = stream!.events
        try stream!.shutdown()
        stream = nil
        XCTAssertTrue(weakStream == nil)
        var count = 0
        for await event in events { XCTAssertTrue(event == .shutdown); count += 1 }
        XCTAssertTrue(count == 1)
    }

    func testReconnectWaitsForDisconnectAndPreservesCallOrder() throws {
        let h = Harness(); _ = try h.connect()
        h.fake.block(.disconnect)
        try h.engine.disconnect()
        XCTAssertTrue(try h.events.next() == .disconnected)
        _ = try h.call(.disconnect, returned: false)
        try h.engine.connect(device: "a", initiator: .user)
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .noSession))
        XCTAssertEqual(h.fake.requests.filter { $0.call == .connect }.count, 1)
        h.fake.releaseCalls()
        guard case .connecting = try h.events.next() else { throw Failure.wrongEvent }
        _ = try h.call(.connect, returned: true)
        XCTAssertEqual(h.fake.requests.map(\.call), [.connect, .disconnect, .connect])
        h.clock.advance(0)
        // The old disconnect callback is intentionally stale.
        while true {
            switch try h.events.next() {
            case .staleResult: continue
            case .connected: return
            default: throw Failure.wrongEvent
            }
        }
    }
    func testLivenessCancelsTheSameOperationWithoutWaiting() throws {
        let h = Harness(); let (c, o) = try h.scan()
        h.fake.block(.cancel)
        h.clock.advance(10_000_000_000)
        XCTAssertTrue(try h.events.next() == .halted(cause: .deviceNotResponding))
        let request = try h.call(.cancel, returned: false)
        XCTAssertEqual(request.connection, c)
        XCTAssertEqual(request.operation, o)
        try h.engine.shutdown()
        XCTAssertTrue(try h.events.next() == .shutdown)
        h.fake.releaseCalls()
    }
    func testOldMeasurementCannotConsumeLaterSessionsScan() throws {
        let h = Harness(); let (c, old) = try h.scan()
        try h.engine.command(number: captureCommandNumber(), command: .end)
        XCTAssertTrue(try h.events.next() == .sessionEnded)
        let cancel = try h.call(.cancel, returned: true)
        XCTAssertEqual(cancel.operation, old)
        try h.start(); _ = try h.events.next()
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        guard case let .triggerAccepted(_, current) = try h.events.next() else { throw Failure.wrongEvent }
        _ = try h.call(.measure, returned: true)
        let value = Measurement(identity: FakeDevice.identity, modes: [], rawPayload: nil)
        h.fake.emit(DeviceEvent(connection: c, operation: old, kind: .measured(measurement: value)))
        XCTAssertTrue(try h.events.next() == .staleResult(connection: c, operation: old))
        try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
        XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .scanInFlight))
        h.fake.emit(DeviceEvent(connection: c, operation: current, kind: .measured(measurement: value)))
        guard case let .measurement(_, operation, _) = try h.events.next() else { throw Failure.wrongEvent }
        XCTAssertEqual(operation, current)
    }

    func testLateMeasurementsAfterHaltAndDisconnectStayStale() throws {
        for disconnect in [false, true] {
            let h = Harness(); let (c, o) = try h.scan()
            if disconnect { try h.engine.disconnect() } else { h.clock.advance(10_000_000_000) }
            guard case .halted = try h.events.next() else { throw Failure.wrongEvent }
            if disconnect { XCTAssertTrue(try h.events.next() == .disconnected) }
            h.fake.emit(DeviceEvent(connection: c, operation: o, kind: .measured(measurement: Measurement(identity: FakeDevice.identity, modes: [], rawPayload: nil))))
            XCTAssertTrue(try h.events.next() == .staleResult(connection: c, operation: o))
            try h.engine.command(number: captureCommandNumber(), command: .trigger(row: 1))
            XCTAssertTrue(try h.events.next() == .triggerRejected(reason: .sessionHalted))
        }
    }
    func testDisconnectEscapesBlockedMeasureAtDeadline() throws {
        let h = Harness(); let (c, _) = try h.scan(block: true)
        try h.engine.disconnect()
        XCTAssertTrue(try h.events.next() == .halted(cause: .disconnected))
        XCTAssertTrue(try h.events.next() == .disconnected)
        h.clock.advance(2_000_000_000)
        let release = try h.call(.disconnect, returned: true)
        XCTAssertEqual(release.connection, c)
    }
    func testReleaseFailureCrossesBoundary() throws {
        let h = Harness(); _ = try h.connect()
        h.fake.setUnexpectedError(true)
        try h.engine.disconnect()
        XCTAssertTrue(try h.events.next() == .disconnected)
        XCTAssertTrue(try h.events.next() == .releaseFailed(error: .UnrecognizedDeviceError))
    }

}

private let commandNumbers = Mutex<UInt64>(0)
private func captureCommandNumber() -> UInt64 { commandNumbers.withLock { $0 += 1; return $0 } }
