import SpectroUI
import SwiftUI

@main
struct SpectroCaptureApp: App {
    @NSApplicationDelegateAdaptor(CaptureAppDelegate.self) private var delegate
    @State private var version: SeamVersion = .liveCollection
    private let application: CaptureApplication
    #if DEBUG
    @State private var run: GuidedRun
    #endif

    init() {
        let application = CaptureApplication()
        self.application = application
        #if DEBUG
        _run = State(initialValue: GuidedRun(model: application.model, home: FileManager.default.homeDirectoryForCurrentUser,
            defaults: .standard))
        #endif
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        CaptureRootView(model: application.model, version: version).guidedRun(run)
        #else
        CaptureRootView(model: application.model, version: version)
        #endif
    }

    var body: some Scene {
        Window("SpectroCapture", id: "capture") {
            root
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
                }.disabled(!application.model.canSwitchSeamVersion || run.active || run.returning)
                    .accessibilityIdentifier("debug.seam-version")
                Menu("Seam runs") {
                    ForEach(1...6, id: \.self) { number in
                        Button {
                            run.start(number)
                            version = run.version
                        } label: {
                            let name = "Run \(number) \(GuidedRun.versions[number - 1] == .takeover ? "A" : "B")"
                            if run.finished.contains(number) { Label(name, systemImage: "checkmark") }
                            else { Text(name) }
                        }.disabled(!run.canStart)
                    }
                    Divider()
                    Button("Abandon this run", action: run.abandon).disabled(!run.active)
                }
                Button("Load sample list (developer)") { SampleList.load(into: application.model) }
                    .disabled(application.model.state != .ready || run.active || run.returning)
                Button("Choose where to keep the file again (developer)") { application.model.chooseAnotherPlace() }
                    .disabled(application.model.state.isCapturing || run.active || run.returning)
            }
            #endif
        }
    }
}
