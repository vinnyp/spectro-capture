import Foundation
import SystemSeams

@MainActor public final class RecordingCuePlayer: CuePlaying {
    public struct Record: Sendable {
        public let cue: Cue
        public let time: ContinuousClock.Instant
    }
    public private(set) var records: [Record] = []
    public init() {}
    public func play(_ cue: Cue) { records.append(Record(cue: cue, time: .now)) }
}

@MainActor public final class RecordingAnnouncer: Announcing {
    public struct Record: Sendable {
        public let text: String
        public let time: ContinuousClock.Instant
        public let interrupting: Bool
    }
    public private(set) var records: [Record] = []
    public init() {}
    public func announce(_ text: String, interrupting: Bool) {
        records.append(Record(text: text, time: .now, interrupting: interrupting))
    }
}

public struct FixedMachineFacts: MachineFacts {
    public let bytes: UInt64?
    public let muted: Bool?
    public init(freeBytes: UInt64?, outputMuted: Bool?) { bytes = freeBytes; muted = outputMuted }
    public func freeBytes(at url: URL) -> UInt64? { bytes }
    public func outputMuted() -> Bool? { muted }
}

@MainActor public final class ManualSleep: SleepObserving {
    private var action: (@MainActor () -> Void)?
    public init() {}
    public func onWillSleep(_ action: @escaping @MainActor () -> Void) { self.action = action }
    public func sendWillSleep() { action?() }
}
