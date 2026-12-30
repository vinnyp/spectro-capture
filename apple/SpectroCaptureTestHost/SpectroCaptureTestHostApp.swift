import Foundation
import SpectroUI
import SwiftUI
import SystemSeamsTesting

@main
struct SpectroCaptureTestHostApp: App {
    @NSApplicationDelegateAdaptor(CaptureAppDelegate.self) private var delegate
    private let application: CaptureApplication

    init() {
        TestHostBoundary.verify()
        guard let folder = ProcessInfo.processInfo.environment["SPECTRO_TEST_FOLDER"],
              folder.hasPrefix("/"),
              FileManager.default.fileExists(atPath: folder) else {
            fatalError("Test host requires SPECTRO_TEST_FOLDER naming an existing temporary folder")
        }
        let root = URL(fileURLWithPath: folder, isDirectory: true)
        guard let defaults = UserDefaults(suiteName: "org.spectrocapture.testhost." + root.lastPathComponent) else {
            fatalError("Could not create test defaults")
        }
        application = CaptureApplication(home: root, support: root, defaults: defaults)
    }

    var body: some Scene {
        Window("SpectroCapture", id: "capture") {
            CaptureRootView(model: application.model)
                .background(CaptureWindow(delegate: delegate))
                .onAppear { delegate.model = application.model }
                .toolbar {
                    Text("Core " + application.coreVersion).accessibilityIdentifier("core-version")
                    Button("Load sample list (developer)") { SampleList.load(into: application.model, short: true) }
                        .accessibilityIdentifier("test.load-list")
                        .disabled(application.model.state != .ready)
                }
        }
        .windowResizability(.contentMinSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
