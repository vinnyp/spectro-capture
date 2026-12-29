import Foundation
import Synchronization
import Testing
import SpectroCore
import SystemSeamsTesting

// Real waits only guard delivery: all device pacing and deadlines use BoundaryClock.
private final class Probe<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])
    private let ready = DispatchSemaphore(value: 0)
    func push(_ value: Value) { values.withLock { $0.append(value) }; ready.signal() }
    func next() throws -> Value {
        try #require(ready.wait(timeout: .now() + 3) == .success, "Boundary delivery hung")
        return values.withLock { $0.removeFirst() }
    }
}
private final class Harness {
    let clock = BoundaryTestSupport.makeClock()
    let fake: FakeDevice
    let stream: EngineStream
    let events = Probe<EngineEvent>()
    let calls = Probe<(FakeDevice.Request, Bool)>()
    let consumer: Task<Void, Never>
    init() {
        let calls = self.calls
        fake = FakeDevice(clock: clock, onCall: { calls.push(($0, $1)) })
        let clock = self.clock, fake = self.fake
        stream = EngineStream { clock.makeEngine(device: fake, listener: $0) }
        let events = self.events, source = stream.events
        consumer = Task.detached { for await event in source { events.push(event) } }
    }
    var engine: CaptureEngine { stream.engine }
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
    func scan(block: Bool = false) throws -> (UInt64, UInt64) {
        let c = try connect()
        try engine.startSession()
        guard case .sessionStarted = try events.next() else { throw Failure.wrongEvent }
        fake.setSilent(true)
        if block { fake.block(.measure) }
        try engine.trigger()
        guard case let .triggerAccepted(connection, operation) = try events.next() else { throw Failure.wrongEvent }
        #expect(connection == c)
        _ = try call(.measure, returned: !block)
        return (connection, operation)
    }
    deinit { try? engine.shutdown(); fake.releaseCalls(); consumer.cancel() }
}
private enum Failure: Error { case wrongEvent }

@Test func silentMeasurementRejectsImmediately() throws {
    let h = Harness(); _ = try h.scan()
    for _ in 0..<5 {
        try h.engine.trigger()
        #expect(try h.events.next() == .triggerRejected(reason: .scanInFlight))
    }
    #expect(h.fake.requests.filter { $0.call == .measure }.count == 1)
}
@Test func userConnectTakesOverBackground() throws {
    let h = Harness()
    h.fake.block(.connect)
    try h.engine.connect(device: "background", initiator: .background)
    guard case let .connecting(old, _) = try h.events.next() else { throw Failure.wrongEvent }
    _ = try h.call(.connect, returned: false)
    try h.engine.connect(device: "user", initiator: .user)
    #expect(try h.events.next() == .connectSuperseded(connection: old))
    h.clock.advance(1_999_999_999)
    try h.engine.trigger()
    #expect(try h.events.next() == .triggerRejected(reason: .noSession))
    h.clock.advance(1)
    guard case let .connecting(new, _) = try h.events.next() else { throw Failure.wrongEvent }
    #expect(new != old)
    try h.engine.shutdown()
    #expect(try h.events.next() == .shutdown)
    try h.engine.shutdown()
    // Release the foreign calls before dropping the test's owned objects.
    h.fake.releaseCalls()
}
@Test func userConnectCancelsPendingBackgroundBeforeDeadline() throws {
    let h = Harness()
    h.fake.setSilent(true)
    try h.engine.connect(device: "background", initiator: .background)
    guard case let .connecting(old, _) = try h.events.next() else { throw Failure.wrongEvent }
    _ = try h.call(.connect, returned: true)
    // The clock has not delivered the background connection result.
    try h.engine.connect(device: "user", initiator: .user)
    #expect(try h.events.next() == .connectSuperseded(connection: old))
    _ = try h.call(.cancel, returned: true)
    guard case let .connecting(new, _) = try h.events.next() else { throw Failure.wrongEvent }
    #expect(new > old)
    _ = try h.call(.connect, returned: true)
    h.clock.advance(0)
    guard case let .connected(connection, _) = try h.events.next() else { throw Failure.wrongEvent }
    #expect(connection == new)
}
@Test func disconnectHaltsSilentSession() throws {
    let h = Harness(); _ = try h.scan()
    try h.engine.disconnect()
    #expect(try h.events.next() == .halted(cause: .disconnected))
    #expect(try h.events.next() == .disconnected)
    try h.engine.trigger()
    #expect(try h.events.next() == .triggerRejected(reason: .sessionHalted))
}
@Test func livenessDeadlineIsExact() throws {
    let h = Harness(); _ = try h.scan()
    h.clock.advance(9_999_999_999)
    try h.engine.trigger()
    #expect(try h.events.next() == .triggerRejected(reason: .scanInFlight))
    h.clock.advance(1)
    #expect(try h.events.next() == .halted(cause: .deviceNotResponding))
}
@Test func lateOldResultDoesNotChangeState() throws {
    let h = Harness(); let (c, o) = try h.scan()
    try h.engine.endSession()
    #expect(try h.events.next() == .sessionEnded)
    h.fake.emit(DeviceEvent(connection: c, operation: o, kind: .measured(measurement: Measurement(identity: FakeDevice.identity, modes: [ModeReading(condition: .m0, spectrum: Spectrum(startNm: 400, stepNm: 10, reflectances: [0.2, 0.3, 0.4]), color: nil)], rawPayload: nil))))
    #expect(try h.events.next() == .staleResult(connection: c, operation: o))
    try h.engine.trigger()
    #expect(try h.events.next() == .triggerRejected(reason: .noSession))
}
@Test func blockedForeignMeasureStillRejectsAndShutsDownTwice() throws {
    let h = Harness(); _ = try h.scan(block: true)
    try h.engine.trigger()
    #expect(try h.events.next() == .triggerRejected(reason: .scanInFlight))
    try h.engine.shutdown()
    #expect(try h.events.next() == .shutdown)
    try h.engine.shutdown()
    #expect(throws: EngineError.self) { try h.engine.trigger() }
    h.fake.releaseCalls()
}
@Test func swiftFakePassesRustConformanceSuite() {
    let clock = BoundaryTestSupport.makeClock()
    let fake = FakeDevice(clock: clock)
    #expect(clock.runConformance(device: fake, cycle: fake.cycle))
}
@Test func unexpectedSwiftErrorHasNamedMapping() throws {
    let h = Harness(); _ = try h.connect()
    try h.engine.startSession(); _ = try h.events.next()
    h.fake.setUnexpectedError(true)
    try h.engine.trigger()
    guard case .triggerAccepted = try h.events.next() else { throw Failure.wrongEvent }
    #expect(try h.events.next() == .halted(cause: .device(error: .UnrecognizedDeviceError)))
}
@Test(.timeLimit(.minutes(1))) func shutdownFinishesStreamWithoutRetainCycle() async throws {
    let clock = BoundaryTestSupport.makeClock()
    let fake = FakeDevice(clock: clock)
    var stream: EngineStream? = EngineStream { clock.makeEngine(device: fake, listener: $0) }
    weak let weakStream = stream
    let events = stream!.events
    try stream!.shutdown()
    stream = nil
    #expect(weakStream == nil)
    var count = 0
    for await event in events { #expect(event == .shutdown); count += 1 }
    #expect(count == 1)
}
