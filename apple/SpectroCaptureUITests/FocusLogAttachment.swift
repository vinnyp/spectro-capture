import XCTest

extension XCTestCase {
    /// Kept only when the test fails.
    @MainActor func attachFocusLog(_ root: URL) {
        guard let text = try? String(contentsOf: root.appendingPathComponent("focus.log"), encoding: .utf8) else { return }
        let attachment = XCTAttachment(string: text)
        attachment.name = "focus.log"; attachment.lifetime = .deleteOnSuccess
        add(attachment)
    }
}
