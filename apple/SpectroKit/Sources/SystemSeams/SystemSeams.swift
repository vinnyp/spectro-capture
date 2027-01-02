import Foundation

public enum Cue: CaseIterable, Sendable { case sampleAccepted, rowSaved, pressRejected, stopped, samplesDiscarded }
/// Plays capture feedback without waiting for the instrument.
@MainActor public protocol CuePlaying { func play(_ cue: Cue) }
/// Announces capture state without moving keyboard focus.
@MainActor public protocol Announcing { func announce(_ text: String, interrupting: Bool) }
/// Reads macOS facts used by preflight.
public protocol MachineFacts: Sendable {
    /// Free bytes on the volume holding `url`, or nil when macOS does not say.
    func freeBytes(at url: URL) -> UInt64?
    /// Whether sound output is muted or at zero, or nil when it cannot be read.
    func outputMuted() -> Bool?
}
/// Observes impending system sleep.
@MainActor public protocol SleepObserving { func onWillSleep(_ action: @escaping @MainActor () -> Void) }
