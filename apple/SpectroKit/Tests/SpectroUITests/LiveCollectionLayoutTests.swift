import SwiftUI
import Testing
@testable import SpectroUI

@MainActor struct LiveCollectionLayoutTests {
    @Test(arguments: [ColorScheme.light, .dark]) func sharedArrangement(_ theme: ColorScheme) async throws {
        let f = ViewFixture(); defer { f.cleanup() }; f.ready()
        let host = ViewWindow(LiveCollectionLayout(model: f.model, display: nil).environment(\.colorScheme, theme))
        defer { host.close() }; await host.settleAsync()
        #expect(host.find("capture-area") != nil)
        #expect(host.find("swatch-table") != nil)
        #expect(host.find("collections") != nil)
    }
}
