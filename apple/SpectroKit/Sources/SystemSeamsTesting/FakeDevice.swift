import Foundation
import Synchronization
import SpectroCore

/// The generated support file supplies the test-controls-only implementations.
/// This type and the fake also compile against the shipping core.
public final class BoundaryClock: Sendable {
    let move: @Sendable (UInt64) -> Void
    let enqueue: @Sendable (UInt64, @escaping @Sendable () -> Void) -> Void
    let construct: @Sendable (any ForeignDevice, any EngineListener) -> CaptureEngine
    let conformance: @Sendable (any ForeignDevice, UInt64) -> Bool
    init(move: @escaping @Sendable (UInt64) -> Void,
         enqueue: @escaping @Sendable (UInt64, @escaping @Sendable () -> Void) -> Void,
         construct: @escaping @Sendable (any ForeignDevice, any EngineListener) -> CaptureEngine,
         conformance: @escaping @Sendable (any ForeignDevice, UInt64) -> Bool) {
        self.move = move; self.enqueue = enqueue; self.construct = construct; self.conformance = conformance
    }
    public func advance(_ nanoseconds: UInt64) { move(nanoseconds) }
    public func makeEngine(device: any ForeignDevice, listener: any EngineListener) -> CaptureEngine {
        construct(device, listener)
    }
    public func runConformance(device: any ForeignDevice, cycle: UInt64) -> Bool { conformance(device, cycle) }
}

public final class FakeDevice: ForeignDevice, Sendable {
    public enum Call: Sendable { case connect, measure, cancel, disconnect }
    public struct Request: Sendable { public let connection: UInt64; public let operation: UInt64; public let call: Call; public var device: String? = nil }
    private struct Key: Hashable { let connection: UInt64; let operation: UInt64 }
    private struct State {
        var sink: DeviceEventSink?
        var connection: UInt64?
        var connected = false
        var measuring: UInt64?
        var pending: Set<Key> = []
        var silent = false
        var block: Call?
        var unexpectedError = false
        var requests: [Request] = []
    }
    private let state = Mutex(State())
    private let release = DispatchSemaphore(value: 0)
    private let onCall: @Sendable (Request, Bool) -> Void
    private let clock: BoundaryClock
    public let cycle: UInt64
    public static let identity = DeviceIdentity(kind: .simulated, model: "Swift fake", serial: "SYNTHETIC-SWIFT", firmware: "synthetic-1")
    public static let deviceState = DeviceState(identity: identity, batteryPercent: 100, calibration: .notDue, modes: [.m0])
    public init(clock: BoundaryClock, cycle: UInt64 = 1_500_000_000, onCall: @escaping @Sendable (Request, Bool) -> Void = { _, _ in }) { self.clock = clock; self.cycle = cycle; self.onCall = onCall }
    public func setSilent(_ value: Bool) { state.withLock { $0.silent = value } }
    public func block(_ call: Call?) { state.withLock { $0.block = call } }
    public func setUnexpectedError(_ value: Bool) { state.withLock { $0.unexpectedError = value } }
    public var requests: [Request] { state.withLock { $0.requests } }
    public func releaseCalls() {
        state.withLock { $0.block = nil }
        for _ in 0..<16 { release.signal() }
    }
    private struct Unexpected: Error {}
    private func enter(_ call: Call, _ c: UInt64, _ o: UInt64, device: String? = nil) throws {
        let (blocked, error) = state.withLock { s in
            s.requests.append(Request(connection: c, operation: o, call: call, device: device))
            return (s.block == call, s.unexpectedError)
        }
        onCall(Request(connection: c, operation: o, call: call, device: device), false)
        if blocked { release.wait() }
        if error { throw Unexpected() }
    }
    private func later(_ event: DeviceEvent, delay: UInt64 = 0) {
        let key = Key(connection: event.connection, operation: event.operation!)
        _ = state.withLock { $0.pending.insert(key) }
        clock.enqueue(delay) { [weak self] in
            guard let self else { return }
            let sink = self.state.withLock { s -> DeviceEventSink? in
                guard s.pending.remove(key) != nil else { return nil }
                switch event.kind {
                case .connected: s.connected = true
                case .measured: s.measuring = nil
                default: break
                }
                return s.sink
            }
            sink?.onEvent(event: event)
        }
    }
    public func emit(_ event: DeviceEvent) {
        let sink = state.withLock { $0.sink }
        sink?.onEvent(event: event)
    }
    public func discover(connection: UInt64, operation: UInt64, sink: DeviceEventSink) throws {
        state.withLock { $0.sink = sink }
        later(DeviceEvent(connection: connection, operation: operation, kind: .discovered(entry: DiscoveryEntry(id: "a", deviceType: "Swift fake", name: "Synthetic device", signalStrength: nil, transport: .simulated))))
    }
    public func stopDiscovery(connection: UInt64, operation: UInt64) throws {
        _ = state.withLock { $0.pending.remove(Key(connection: connection, operation: operation)) }
    }
    public func connect(connection: UInt64, operation: UInt64, device: String, sink: DeviceEventSink) throws {
        state.withLock { $0.sink = sink }
        defer { onCall(Request(connection: connection, operation: operation, call: .connect, device: device), true) }
        try enter(.connect, connection, operation, device: device)
        state.withLock { $0.connection = connection; $0.connected = false }
        later(DeviceEvent(connection: connection, operation: operation, kind: .connected(state: Self.deviceState)))
    }
    public func disconnect(connection: UInt64, operation: UInt64) throws {
        defer { onCall(Request(connection: connection, operation: operation, call: .disconnect), true) }
        try enter(.disconnect, connection, operation)
        try state.withLock { s in
            guard s.connection == connection else { throw DeviceError.StaleConnection }
            s.connection = nil; s.connected = false; s.measuring = nil
            s.pending = s.pending.filter { $0.connection != connection }
        }
        later(DeviceEvent(connection: connection, operation: operation, kind: .disconnected))
    }
    public func readState(connection: UInt64, operation: UInt64) throws {
        try state.withLock { s in
            guard s.connection == connection else { throw DeviceError.StaleConnection }
            guard s.connected else { throw DeviceError.NotConnected }
        }
        later(DeviceEvent(connection: connection, operation: operation, kind: .state(state: Self.deviceState)))
    }
    public func measure(connection: UInt64, operation: UInt64) throws {
        defer { onCall(Request(connection: connection, operation: operation, call: .measure), true) }
        try enter(.measure, connection, operation)
        let silent = try state.withLock { s in
            guard s.connection == connection else { throw DeviceError.StaleConnection }
            guard s.connected else { throw DeviceError.NotConnected }
            guard s.measuring == nil else { throw DeviceError.Busy }
            s.measuring = operation
            return s.silent
        }
        if !silent {
            let value = Measurement(identity: Self.identity, modes: [ModeReading(condition: .m0, spectrum: Spectrum(startNm: 400, stepNm: 10, reflectances: [0.2, 0.3, 0.4]), color: nil)], rawPayload: nil)
            later(DeviceEvent(connection: connection, operation: operation, kind: .measured(measurement: value)), delay: cycle)
        }
    }
    public func cancel(connection: UInt64, operation: UInt64) throws {
        defer { onCall(Request(connection: connection, operation: operation, call: .cancel), true) }
        try enter(.cancel, connection, operation)
        try state.withLock { s in
            guard s.connection == connection else { throw DeviceError.StaleConnection }
            s.pending.remove(Key(connection: connection, operation: operation))
            if s.measuring == operation { s.measuring = nil }
        }
    }
}
