/// An ordered, lossless event stream. The listener owns only the continuation,
/// so neither Rust nor the continuation retains this wrapper.
public final class EngineStream: Sendable {
    public let engine: CaptureEngine
    public let events: AsyncStream<EngineEvent>

    public convenience init(device: any ForeignDevice) {
        self.init { listener in CaptureEngine(device: device, listener: listener) }
    }

    public init(makeEngine: @Sendable (any EngineListener) -> CaptureEngine) {
        let (stream, continuation) = AsyncStream<EngineEvent>.makeStream(bufferingPolicy: .unbounded)
        events = stream
        engine = makeEngine(StreamListener(continuation))
    }

    public func shutdown() throws { try engine.shutdown() }
    deinit { try? engine.shutdown() }
}

private final class StreamListener: EngineListener, Sendable {
    let continuation: AsyncStream<EngineEvent>.Continuation
    init(_ continuation: AsyncStream<EngineEvent>.Continuation) { self.continuation = continuation }
    func onEvent(event: EngineEvent) {
        continuation.yield(event)
        switch event {
        case .shutdown, .fatal: continuation.finish()
        default: break
        }
    }
}
