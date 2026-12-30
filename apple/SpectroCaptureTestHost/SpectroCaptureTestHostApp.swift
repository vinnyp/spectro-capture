import SpectroUI
import SwiftUI
import SystemSeamsTesting

@main
struct SpectroCaptureTestHostApp: App {
    init() {
        TestHostBoundary.verify()
    }

    var body: some Scene {
        WindowGroup("SpectroCapture") {
            ShellView()
        }
    }
}
