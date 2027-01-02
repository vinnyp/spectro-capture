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

actor GuideDeadlines {
    private var waits: [GuideDeadline] = []
    var count: Int { waits.count }
    func wait() async throws {
        let wake = GuideDeadline(); waits.append(wake)
        try await wake.wait()
    }
    func release(_ index: Int) { waits[index].release() }
}
#endif
