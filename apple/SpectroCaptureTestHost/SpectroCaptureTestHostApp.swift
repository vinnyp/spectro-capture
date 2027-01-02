import Foundation
import SpectroUI
import SwiftUI
import SystemSeamsTesting

@main
enum SpectroCaptureTestHostMain {
    @MainActor static func main() {
        TableMeasurement.runIfRequested()
        SpectroCaptureTestHostApp.main()
    }
}

struct SpectroCaptureTestHostApp: App {
    @NSApplicationDelegateAdaptor(CaptureAppDelegate.self) private var delegate
    private let version: SeamVersion
    private let application: CaptureApplication
    private let focusLog: URL

    init() {
        TestHostBoundary.verify()
        let name = ProcessInfo.processInfo.environment["SPECTRO_TEST_VERSION"] ?? SeamVersion.liveCollection.rawValue
        guard let version = SeamVersion(rawValue: name) else { fatalError("Unknown SPECTRO_TEST_VERSION: \(name)") }
        self.version = version
        guard let folder = ProcessInfo.processInfo.environment["SPECTRO_TEST_FOLDER"],
              folder.hasPrefix("/"),
              FileManager.default.fileExists(atPath: folder) else {
            fatalError("Test host requires SPECTRO_TEST_FOLDER naming an existing temporary folder")
        }
        let root = URL(fileURLWithPath: folder, isDirectory: true)
        focusLog = root.appendingPathComponent("focus.log")
        guard let defaults = UserDefaults(suiteName: "org.spectrocapture.testhost." + root.lastPathComponent) else {
            fatalError("Could not create test defaults")
        }
        application = CaptureApplication(home: root, support: root, defaults: defaults)
    }

    var body: some Scene {
        Window("SpectroCapture", id: "capture") {
            CaptureRootView(model: application.model, version: version)
                .background(CaptureWindow(delegate: delegate))
                .background(FocusLog(file: focusLog))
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
