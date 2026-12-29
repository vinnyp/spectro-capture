import SpectroCore
import XCTest

// XCTest, not Swift Testing: these run on macOS 15, whose newest Xcode carries a Testing
// library too old to load a bundle built with Xcode 27. XCTest bundles still load there.
final class CoreVersionFloorTests: XCTestCase {
    func testLinkedRustCoreVersion() {
        XCTAssertEqual(CoreVersion.current, "0.1.0")
    }
}
