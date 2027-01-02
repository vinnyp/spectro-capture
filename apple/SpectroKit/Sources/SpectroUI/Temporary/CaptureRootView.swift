import AppKit
import Dispatch
import SpectroCore
import SwiftUI

public struct CaptureRootView: View {
    private let model: CaptureModel
    private let chooseURL: CaptureFilePicker
    private let displayOverride: (() -> DisplayGamut?)?
    @Environment(\.colorScheme) private var scheme
    @FocusState private var captureFocused: Bool
    @FocusState private var tableFocused: Bool
    @FocusState private var sidebarFocused: Bool
    @State private var window: NSWindow?
    @State private var display: DisplayGamutObserver?

    public init(model: CaptureModel) {
        self.init(model: model, chooseURL: liveCaptureFilePicker)
    }

    init(model: CaptureModel, chooseURL: @escaping CaptureFilePicker = liveCaptureFilePicker,
         displayGamut: (() -> DisplayGamut?)? = nil) {
        DesignFonts.register()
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

    public var body: some View {
        HStack(spacing: 0) {
            if !fileChoice { sidebar }
            VStack(spacing: 0) {
                if fileChoice {
                    fileSurface.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    HStack {
                        Text(model.collection?.name ?? "SpectroCapture").designText("title")
                        Spacer()
                        Menu {
                            Button(Copy.demoName, action: model.connectDemo)
                                .accessibilityIdentifier("device.demo")
                            Text(Copy.demoHelper)
                        } label: { Text(deviceTitle) }
                        // On macOS 15 the menu would fill the row, and VoiceOver would have no name for it.
                        .fixedSize()
                        .accessibilityLabel(deviceTitle)
                        .accessibilityIdentifier("device.menu")
                        .disabled(model.state != .ready && model.state != .blocked)
                    }.padding(24)
                    captureArea
                    CaptureSwatchTable(rows: model.rows, currentRowID: model.currentRowID,
                                       display: displayOverride.map { $0() } ?? display?.gamut)
                        .focused($tableFocused).focusEffectDisabled().designFocusRing(tableFocused)
                }
            }
            .background(DesignTokens.color("content", scheme))
        }
        .padding(8)
        .background(DesignTokens.color("drawer", scheme))
        .foregroundStyle(DesignTokens.color("ink", scheme))
        .designText("body")
        .frame(minWidth: 1000, minHeight: 680)
        .background(WindowReader { value in
            window = value
            display = DisplayGamutObserver(window: value)
        })
        .onAppear { focusCapture() }
        .onChange(of: model.scanAvailable) { focusCapture() }
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Collections").designText("label").padding(.horizontal, 16).padding(.top, 24)
            List(model.collections, id: \.id) { collection in
                Button { model.loadCollection(collection.id) } label: {
                    HStack {
                        Text(collection.name)
                        Spacer()
                        Text(String(collection.total)).monospacedDigit()
                    }
                    .padding(8)
                    .foregroundStyle(DesignTokens.color(model.collection?.id == collection.id ? "drawer" : "on-drawer", scheme))
                    .background {
                        if model.collection?.id == collection.id {
                            RoundedRectangle(cornerRadius: 6).fill(DesignTokens.color("on-drawer", scheme))
                        }
                    }
                }.accessibilityIdentifier("collection.\(collection.id)").buttonStyle(.plain)
                    // The open collection stays readable while others can't be chosen.
                    .disabled(!model.canChooseCollection && model.collection?.id != collection.id)
                    .listRowBackground(DesignTokens.color("drawer", scheme))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .focused($sidebarFocused).focusEffectDisabled().designFocusRing(sidebarFocused, onDrawer: true)
            .accessibilityLabel("Collections").accessibilityIdentifier("collections")
        }
        .foregroundStyle(DesignTokens.color("on-drawer", scheme))
        .frame(width: 220)
        .background(DesignTokens.color("drawer", scheme))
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

    private var saveButton: Bool {
        model.state == .capturing(.review) || model.state == .capturing(.saving)
    }

    private var captureArea: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let message = model.notice {
                notice(message) {
                    if model.state == .blocked {
                        Button(Copy.checkAgain, action: model.checkAgain)
                            .buttonStyle(DesignButtonStyle(.primary)).accessibilityIdentifier("check-again")
                    }
                }
                if model.state == .ready { readyOffer }
            } else if let message = model.finishedNotice {
                notice(message) {
                    Button(Copy.done) { model.closeFinished(); tableFocused = true }
                        .buttonStyle(DesignButtonStyle(.primary)).accessibilityIdentifier("done")
                }.accessibilityElement(children: .contain).accessibilityLabel(message.headline).accessibilityIdentifier("finished")
            } else if model.scanAvailable, let row = model.currentRow {
                HStack(alignment: .bottom, spacing: 24) {
                    SwatchTag(code: row.code, name: row.name ?? "", filled: model.samples.map { $0 != nil },
                              activity: model.state == .capturing(.scanning) ? .scanning : model.state == .capturing(.saving) ? .saving : model.state == .capturing(.review) ? .review : .waiting)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .trailing, spacing: 12) {
                        Button(saveButton ? Copy.saveAndContinue : Copy.scan, action: scan)
                            .buttonStyle(DesignButtonStyle(.primary, large: true))
                            // Return invokes this action, so its focus ring goes here.
                            .designFocusRing(captureFocused)
                            .accessibilityIdentifier(saveButton ? "save" : "scan")
                        Text(position).accessibilityIdentifier("position")
                        CaptureTallies(rows: model.rows, captured: model.captured)
                            .foregroundStyle(DesignTokens.color("ink-2", scheme))
                    }.frame(width: 200, alignment: .trailing)
                }
            } else if model.state == .quitting {
                Text(model.quitWaitsForSave ? TemporaryCopy.quitWaiting : TemporaryCopy.quitting).designText("title")
            } else {
                readyOffer
            }
            if let message = model.discardNotice {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.headline)
                    Text(message.body)
                }.accessibilityElement(children: .ignore)
                    .accessibilityLabel(message.headline).accessibilityValue(message.body)
                    .accessibilityIdentifier("samples-discarded")
            }
            if model.state != .blocked {
                ForEach(model.readinessNotices, id: \.id) { message in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.headline)
                        if !message.body.isEmpty { Text(message.body) }
                    }.foregroundStyle(DesignTokens.color("ink-2", scheme))
                }
            }
            if model.scanAvailable {
                SampleStrip(samples: model.samples, simulated: model.demoInUse,
                    display: displayOverride.map { $0() } ?? display?.gamut,
                    disabled: model.state == .capturing(.scanning) || model.state == .capturing(.saving)) { place in
                        model.retake(place); captureFocused = true
                    }
            }
            if model.demoInUse { SimulatedIndicator().accessibilityIdentifier("simulated") }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        // Behind the controls, not around them, so a focused control keeps its own key presses.
        .background { captureFocus }
        .background(DesignTokens.color(model.state == .halted || model.state == .fatal ? "caution-wash" : "sage", scheme))
        // A click anywhere here, the tag included, brings the scan key back.
        .simultaneousGesture(TapGesture().onEnded { if model.scanAvailable { captureFocused = true } })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TemporaryCopy.captureArea)
        .accessibilityIdentifier("capture-area")
        .padding(.horizontal, 24).padding(.bottom, 24)
    }

    private var captureFocus: some View {
        Color.clear.contentShape(Rectangle())
            .focusable(model.scanAvailable)
            .focused($captureFocused)
            .focusEffectDisabled()
            .onKeyPress(.return, phases: [.down, .repeat]) { press in
                guard captureFocused, model.scanAvailable else { return .ignored }
                if press.phase == .down { scan() }
                return .handled
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var readyOffer: some View {
        if let nothing = model.nothingToScan {
            Text(nothing).designText("title")
        } else if let message = model.resumeNotice {
            notice(message) { startButton(resume: true) }
        } else {
            startButton(resume: false)
        }
    }

    private var deviceTitle: String { model.demoInUse ? "Demo Device" : Copy.deviceE35.actions }

    private var position: String {
        let index = model.rows.firstIndex { $0.id == model.currentRowID }.map { $0 + 1 } ?? 0
        return "row \(index) of \(model.rows.count)"
    }

    private func scan() { model.primaryAction(); captureFocused = true }

    /// The capture area can take the keyboard only once it has been drawn as focusable. macOS 15 drops a
    /// request made in the same update, and Return then does nothing, so the request waits a turn.
    private func focusCapture() {
        guard model.scanAvailable else { captureFocused = false; return }
        Task { captureFocused = model.scanAvailable }
    }

    private func startButton(resume: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(resume ? Copy.resume : Copy.start, action: model.start)
                .buttonStyle(DesignButtonStyle(.primary))
                .disabled(!model.canStart)
                .accessibilityIdentifier(resume ? "resume" : "start")
            if let reason = model.startDisabledReason {
                Text(reason).designText("heading")
                    .accessibilityIdentifier("notice").accessibilityValue(reason)
                Text(Copy.deviceE35.body)
            }
        }
    }

    private func notice<Actions: View>(_ message: CaptureNotice, @ViewBuilder actions: () -> Actions) -> some View {
        // Temporary wording is one run of sentences; only the first belongs in the headline.
        let split = message.body.isEmpty ? message.headline.range(of: ". ") : nil
        let headline = split.map { String(message.headline[..<$0.lowerBound]) } ?? message.headline
        let body = split.map { String(message.headline[$0.upperBound...]) } ?? message.body
        return VStack(alignment: .leading, spacing: 16) {
            Text(headline).designText("title")
                .accessibilityIdentifier("notice").accessibilityValue(headline)
            if !body.isEmpty { Text(body).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 12, content: actions)
        }.padding(24).frame(maxWidth: 780, alignment: .leading)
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

private struct CaptureTallies: View {
    let rows: [CaptureRow]
    let captured: Int64
    var body: some View {
        let setAside = rows.lazy.filter { $0.state == .setAside }.count
        Text("\(captured) scanned, \(setAside) set aside, \(rows.count - Int(captured) - setAside) to go")
    }
}
