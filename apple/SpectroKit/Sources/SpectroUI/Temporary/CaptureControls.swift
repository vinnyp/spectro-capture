import SwiftUI

struct CaptureControls: View {
    let model: CaptureModel
    var focused = false
    var focusCapture: () -> Void = {}
    var showsPrimary = true
    var showsManagement = true

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsPrimary && model.scanAvailable {
                Button(save ? Copy.saveAndContinue : Copy.scan) { model.primaryAction(); focusCapture() }
                    .buttonStyle(DesignButtonStyle(.primary, large: true))
                    .designFocusRing(focused).accessibilityIdentifier(save ? "save" : "scan")
            }
            if showsManagement && model.scanAvailable {
                Button(TemporaryCopy.skip, action: model.skip).disabled(!model.canMove)
                    .accessibilityIdentifier("skip")
                Button(TemporaryCopy.flag, action: model.flag).disabled(!model.canMove)
                    .accessibilityIdentifier("flag")
            }
            if showsManagement && (model.canPause || model.canResume) {
                Button(model.paused ? Copy.resumeScanning : TemporaryCopy.pause) {
                    if model.paused { model.resume() } else { model.pause() }
                }.accessibilityIdentifier(model.paused ? "capture.resume" : "pause")
            }
            if showsManagement { Spacer(minLength: 32) }
            if showsManagement && model.canEnd {
                Button(Copy.endSession, action: model.offerEnd).accessibilityIdentifier("end-session")
            }
        }.buttonStyle(DesignButtonStyle())
    }
    private var save: Bool { model.state == .capturing(.review) || model.state == .capturing(.saving) }
}

struct CaptureNoticeView<Actions: View>: View {
    let message: CaptureNotice
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        let split = message.body.isEmpty ? message.headline.range(of: ". ") : nil
        let headline = split.map { String(message.headline[..<$0.lowerBound]) } ?? message.headline
        let body = split.map { String(message.headline[$0.upperBound...]) } ?? message.body
        VStack(alignment: .leading, spacing: 16) {
            Text(headline).designText("title").accessibilityIdentifier("notice").accessibilityValue(headline)
            if !body.isEmpty { Text(body).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 12, content: actions)
        }.padding(24).frame(maxWidth: 780, alignment: .leading)
    }
}

struct PausedNotice: View {
    let model: CaptureModel
    var body: some View {
        if let message = model.pausedNotice {
            CaptureNoticeView(message: message) { EmptyView() }
                .accessibilityElement(children: .contain).accessibilityLabel(Copy.paused)
                .accessibilityIdentifier("paused")
        }
    }
}

struct CaptureConfirmation: View {
    let model: CaptureModel
    var body: some View {
        if let message = model.confirmation {
            CaptureNoticeView(message: message) {
                ForEach(Array(message.actions.enumerated()), id: \.offset) { index, title in
                    Button(title) {
                        if index == 0 { model.confirm() }
                        else if title == Copy.reviewSetAside { model.reviewNow() }
                        else if message.id == "Capture.E27" { model.tryLeftSwatchAgain() }
                        else { model.cancelConfirmation() }
                    }.buttonStyle(DesignButtonStyle(index == 0 ? .primary : .standard))
                        .accessibilityIdentifier("confirmation.\(index)")
                }
            }.accessibilityElement(children: .contain).accessibilityLabel(message.headline)
                .accessibilityIdentifier(message.id == "Capture.E23" ? "end-offer" : message.id == "Capture.E27" ? "leave-one" : "leave-all")
        }
    }
}

struct CaptureSummary: View {
    let model: CaptureModel
    let display: DisplayGamut?
    var chooseRecent: ((Int64) -> Void)? = nil
    var done: () -> Void = {}
    var body: some View {
        if let message = model.finishedNotice {
            HStack(alignment: .top, spacing: 16) {
                CaptureNoticeView(message: message) {
                    Button(Copy.done) { model.closeFinished(); done() }
                        .buttonStyle(DesignButtonStyle(.primary)).accessibilityIdentifier("done")
                }.accessibilityElement(children: .contain).accessibilityLabel(message.headline)
                    .accessibilityIdentifier("finished")
                RecentsStrip(rows: model.recents, display: display, action: chooseRecent)
            }
        }
    }
}
