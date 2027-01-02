#if DEBUG
import Foundation

func neverGuideDeadline() async throws {
    let wake = AsyncStream<Void>.makeStream()
    defer { wake.continuation.finish() }
    for await _ in wake.stream {}
    try Task.checkCancellation()
}

struct GuideDeadline: Sendable {
    private let wake = AsyncStream<Void>.makeStream()
    func release() { wake.continuation.yield(()) }
    func wait() async throws {
        for await _ in wake.stream { break }
        try Task.checkCancellation()
    }
}
#endif
