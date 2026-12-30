import SpectroUI
import SwiftUI

@main
struct SpectroCaptureApp: App {
    @NSApplicationDelegateAdaptor(CaptureAppDelegate.self) private var delegate
    private let application = CaptureApplication()

    var body: some Scene {
        Window("SpectroCapture", id: "capture") {
            CaptureRootView(model: application.model)
                .background(CaptureWindow(delegate: delegate))
                .onAppear { delegate.model = application.model }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            #if DEBUG
            CommandMenu("Debug") {
                Button("Load sample list (developer)") { SampleList.load(into: application.model) }
                    .disabled(application.model.state != .ready)
                Button("Choose where to keep the file again (developer)") { application.model.chooseAnotherPlace() }
                    .disabled(application.model.state.isCapturing)
            }
            #endif
        }
    }
}
