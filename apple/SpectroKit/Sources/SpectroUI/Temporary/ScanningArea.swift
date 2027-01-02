import SpectroCore
import SwiftUI

struct ScanningArea: View {
    let model: CaptureModel
    let display: DisplayGamut?
    let focus: CaptureFocus
    var showsModeIndicator = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsModeIndicator && model.state.isCapturing {
                Text(model.paused ? Copy.paused : TemporaryCopy.scanning).designText("label")
                    .accessibilityIdentifier("mode.capture")
            }
            if model.state.isCapturing && model.confirmation != nil {
                CaptureConfirmation(model: model)
            } else if let message = model.notice, !model.state.isCapturing {
                notice(message) {
                    if model.state == .blocked {
                        Button(Copy.checkAgain, action: model.checkAgain)
                            .buttonStyle(DesignButtonStyle(.primary)).accessibilityIdentifier("check-again")
                    }
                }
                if model.state == .ready { readyOffer }
            } else if model.finishedNotice != nil {
                CaptureSummary(model: model, display: display, chooseRecent: model.showInCollection)
            } else if model.paused {
                PausedNotice(model: model)
            } else if model.scanAvailable, let row = model.currentRow {
                HStack(alignment: .bottom, spacing: 24) {
                    SwatchTag(code: row.code, name: row.name ?? "", filled: model.samples.map { $0 != nil },
                              activity: model.state == .capturing(.scanning) ? .scanning : model.state == .capturing(.saving) ? .saving : model.state == .capturing(.review) ? .review : .waiting)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .trailing, spacing: 12) {
                        CaptureControls(model: model, focused: focus.focused, focusCapture: focus.focusCapture, showsManagement: false)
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
            if model.scanAvailable, model.confirmation == nil, let message = model.notice {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.headline).designText("heading")
                        .accessibilityIdentifier("notice").accessibilityValue(message.headline)
                    if !message.body.isEmpty { Text(message.body) }
                }
            }
            if model.state.isCapturing && model.confirmation == nil { CaptureControls(model: model, focusCapture: focus.focusCapture, showsPrimary: false) }
            if let line = model.shortcutNotice {
                Text(line).designText("body").accessibilityIdentifier("capture-focus-notice")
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
                    display: display,
                    disabled: model.confirmation != nil || model.state == .capturing(.scanning) || model.state == .capturing(.saving)) { place in
                        model.retake(place); focus.focusCapture()
                    }
            }
            if model.demoInUse { SimulatedIndicator().accessibilityIdentifier("simulated") }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        // Behind the controls, not around them, so a focused control keeps its own key presses.
        .background { CaptureKeyTarget(model: model, focus: focus) }
        .background(DesignTokens.color(model.state == .halted || model.state == .fatal ? "caution-wash" : "sage", scheme))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TemporaryCopy.captureArea)
        .accessibilityIdentifier("capture-area")
        .padding(.horizontal, 24).padding(.bottom, 24)
        .onAppear { focusCapture() }
        .onChange(of: model.scanAvailable) { focusCapture() }
        .onChange(of: model.paused) { if !model.paused { focusCapture() } }
        .onChange(of: model.currentRowID) { if model.place == .review { focusCapture() } }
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

    private var position: String {
        let index = model.rows.firstIndex { $0.id == model.currentRowID }.map { $0 + 1 } ?? 0
        return "row \(index) of \(model.rows.count)"
    }

    private func focusCapture() {
        if model.state.isCapturing { focus.focusCapture() }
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

    private func notice<Actions: View>(_ message: CaptureNotice, @ViewBuilder actions: @escaping () -> Actions) -> some View {
        CaptureNoticeView(message: message, actions: actions)
    }

}

struct CaptureTallies: View {
    let rows: [CaptureRow]
    let captured: Int64
    var body: some View {
        let setAside = rows.lazy.filter { $0.state == .setAside }.count
        Text("\(captured) scanned, \(setAside) set aside, \(rows.count - Int(captured) - setAside) to go")
    }
}
