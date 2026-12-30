import SpectroCore
import SwiftUI

/// Temporary launch surface for the Rust/Swift boundary proof, before product screens.
public struct ShellView: View {
    public init() { DesignFonts.register() }

    public var body: some View {
        VStack(spacing: 12) {
            Text("SpectroCapture")
                .font(.title)
            Text("Core \(CoreVersion.current)")
                .accessibilityIdentifier("core-version")
        }
        .frame(minWidth: 480, minHeight: 320)
    }
}
