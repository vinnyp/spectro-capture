import SpectroUI
import SwiftUI

@main
struct SpectroCaptureApp: App {
    @NSApplicationDelegateAdaptor(CaptureAppDelegate.self) private var delegate
    @State private var version: SeamVersion = .liveCollection
    private let application = CaptureApplication()

    var body: some Scene {
        Window("SpectroCapture", id: "capture") {
            CaptureRootView(model: application.model, version: version)
                .background(CaptureWindow(delegate: delegate))
                .onAppear { delegate.model = application.model }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            #if DEBUG
            CommandMenu("Debug") {
                Picker("Seam version", selection: $version) {
                    Text("Version A — takeover").tag(SeamVersion.takeover)
                    Text("Version B — live collection").tag(SeamVersion.liveCollection)
                }.disabled(!application.model.canSwitchSeamVersion)
                    .accessibilityIdentifier("debug.seam-version")
                Button("Load sample list (developer)") { SampleList.load(into: application.model) }
                    .disabled(application.model.state != .ready)
                Button("Choose where to keep the file again (developer)") { application.model.chooseAnotherPlace() }
                    .disabled(application.model.state.isCapturing)
            }
            #endif
        }
    }
}
