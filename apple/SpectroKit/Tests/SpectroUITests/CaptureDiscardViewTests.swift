import Testing
import SpectroCore
@testable import SpectroUI

@Suite(.serialized) @MainActor struct CaptureDiscardViewTests {
    @Test func discardLineIsVisibleUnderAHaltAndAfterEnding() async throws {
        let fixture = ViewFixture(); defer { fixture.cleanup() }; fixture.ready(); fixture.capturing()
        let host = ViewWindow(CaptureRootView(model: fixture.model)); defer { host.close() }
        fixture.model.consume(.samplesDiscarded(row: 2, count: 1, reason: .sleep))
        fixture.model.consume(.halted(cause: .disconnected))
        await host.settleAsync()
        #expect(host.labels.contains("1 sample on B-002 let go"))
        fixture.model.consume(.sessionSummary(collection: 1, captured: 1, elapsedMs: 4000, chainCaptured: 1))
        await host.settleAsync()
        #expect(host.labels.contains("1 sample on B-002 let go"))
        #expect(host.find("finished") != nil)
    }
}
