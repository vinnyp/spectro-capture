import AppKit
import Dispatch
import SpectroCore
import SwiftUI

public struct CaptureRootView: View {
    private let model: CaptureModel
    private let chooseURL: CaptureFilePicker
    private let displayOverride: (() -> DisplayGamut?)?
    @Environment(\.colorScheme) private var scheme
    private let version: SeamVersion
    #if DEBUG
    private var guidedRun: GuidedRun?
    public func guidedRun(_ run: GuidedRun) -> Self {
        var view = self; view.guidedRun = run; return view
    }
    #endif
    @State private var window: NSWindow?
    @State private var display: DisplayGamutObserver?

    public init(model: CaptureModel, version: SeamVersion = .liveCollection) {
        self.init(model: model, version: version, chooseURL: liveCaptureFilePicker)
    }

    init(model: CaptureModel, version: SeamVersion = .liveCollection, chooseURL: @escaping CaptureFilePicker = liveCaptureFilePicker,
         displayGamut: (() -> DisplayGamut?)? = nil) {
        DesignFonts.register()
        self.version = version
        self.model = model
        self.chooseURL = chooseURL
        self.displayOverride = displayGamut
    }

    private var fileChoice: Bool {
        switch model.state {
        case .choosingPlace, .opening, .refused, .creationRefused: true
        default: false
        }
    }

    private var minimumHeight: CGFloat {
        #if DEBUG
        if let guidedRun, guidedRun.active || guidedRun.message != nil { return 744 }
        #endif
        return 680
    }

    public var body: some View {
        VStack(spacing: 0) {
            #if DEBUG
            if let guidedRun, guidedRun.active || guidedRun.message != nil { GuidedRunStrip(run: guidedRun) }
            #endif
            surface.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(8)
        .background(DesignTokens.color("drawer", scheme))
        .foregroundStyle(DesignTokens.color("ink", scheme))
        .designText("body")
        .frame(minWidth: 1000, minHeight: minimumHeight)
        .background(WindowReader { value in
            window = value
            display = DisplayGamutObserver(window: value)
        })
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }

    private var surface: some View {
        Group {
            if fileChoice {
                fileSurface.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DesignTokens.color("content", scheme))
            } else {
                switch version {
                case .takeover: TakeoverLayout(model: model, display: displayOverride.map { $0() } ?? display?.gamut)
                case .liveCollection: LiveCollectionLayout(model: model, display: displayOverride.map { $0() } ?? display?.gamut)
                }
            }
        }
    }

    @ViewBuilder private var fileSurface: some View {
        if model.state == .choosingPlace {
            notice(model.locationNotice) {
                Button(model.locationNotice.actions[0]) { model.choosePlace() }
                    .buttonStyle(DesignButtonStyle(.primary)).accessibilityIdentifier("place.use")
                Button(Copy.chooseFolder) { pick(folder: true) }
                    .buttonStyle(DesignButtonStyle()).accessibilityIdentifier("place.other")
            }
        } else if let message = model.notice {
            notice(message) {
                ForEach(Array(message.actions.enumerated()), id: \.offset) { index, title in
                    Button(title) { fileAction(title) }
                        .buttonStyle(DesignButtonStyle(index == 0 ? .primary : .standard))
                        .accessibilityIdentifier(actionID(title))
                }
            }
        } else {
            Text(TemporaryCopy.opening).designText("title")
        }
    }

    private func notice<Actions: View>(_ message: CaptureNotice, @ViewBuilder actions: @escaping () -> Actions) -> some View {
        CaptureNoticeView(message: message, actions: actions)
    }

    private func pick(folder: Bool) {
        guard let window else { return }
        chooseURL(window, folder) { url in
            guard let url else { return }
            if folder { model.choosePlace(url) } else { model.openOther(url) }
        }
    }
    private func actionID(_ title: String) -> String {
        switch title {
        case Copy.tryAgain: "file.retry"
        case Copy.openThatFile: "file.openThat"
        case Copy.chooseFolder: "place.other"
        default: "file.other"
        }
    }
    private func fileAction(_ title: String) {
        switch title {
        case Copy.tryAgain: model.tryAgain()
        case Copy.openThatFile: if let path = model.path { model.openOther(path) }
        case Copy.chooseFolder: pick(folder: true)
        default: pick(folder: false)
        }
    }
}

typealias CaptureFilePicker = @MainActor (NSWindow, Bool, @escaping @MainActor (URL?) -> Void) -> Void
private var liveCaptureFilePicker: CaptureFilePicker {
    { window, folder, completion in
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder; panel.canChooseFiles = !folder
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            completion(response == .OK ? panel.url : nil)
        }
    }
}

private struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void
    func makeNSView(context: Context) -> Probe { Probe(found: found) }
    func updateNSView(_ nsView: Probe, context: Context) {}
    final class Probe: NSView {
        let found: @MainActor (NSWindow) -> Void
        init(found: @escaping @MainActor (NSWindow) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { DispatchQueue.main.async { [found] in found(window) } }
        }
    }
}
