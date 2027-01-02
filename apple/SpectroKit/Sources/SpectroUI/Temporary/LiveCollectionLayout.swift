import SpectroCore
import SwiftUI

struct LiveCollectionLayout: View {
    let model: CaptureModel
    let display: DisplayGamut?
    @State private var focus = CaptureFocus()
    @State private var showsSetAside = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            CaptureCollectionSidebar(model: model, showsCaptureIndicator: true)
            VStack(spacing: 0) {
                header
                if model.state.isCapturing { scanning }
                else if let message = model.finishedNotice { summary(message) }
                else { ScanningArea(model: model, display: display, focus: focus) }
                collectionBody.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.background(DesignTokens.color("content", scheme))
        }
        .background(CaptureKeys(model: model, focus: focus))
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
        .onChange(of: model.state.isCapturing) {
            showsSetAside = false
            if model.state.isCapturing { focus.focusCapture() }
        }
        .onChange(of: model.currentRowID) { if model.scanAvailable && model.place == .review { focus.focusCapture() } }
        .onChange(of: model.paused) { if !model.paused && model.scanAvailable { focus.focusCapture() } }
        .onChange(of: model.collection?.id) { showsSetAside = false }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(model.collection?.name ?? "SpectroCapture").designText("title")
            Spacer(minLength: 8)
            if !model.reviewRows.isEmpty && !reviewing {
                Button(showsSetAside ? "Show swatches" : "Set aside (\(model.reviewRows.count))") { showsSetAside.toggle(); model.move(showsSetAside ? "show_set_aside" : "hide_set_aside", surface: "collection") }
                    .accessibilityLabel(showsSetAside ? "Show swatches" : "Set aside (\(model.reviewRows.count))")
                    .accessibilityIdentifier("set-aside.toggle")
            }
            Menu {
                Button(Copy.demoName, action: model.connectDemo).accessibilityIdentifier("device.demo")
                Text(Copy.demoHelper)
            } label: { Text(model.demoInUse ? Copy.demoName : Copy.deviceE35.actions) }
                .fixedSize().accessibilityLabel(model.demoInUse ? Copy.demoName : Copy.deviceE35.actions)
                .accessibilityIdentifier("device.menu")
                .disabled(model.state != .ready && model.state != .blocked)
        }.buttonStyle(DesignButtonStyle()).padding(.horizontal, 12).padding(.vertical, 4)
    }

    private var reviewing: Bool { model.place == .review && model.state.isCapturing }

    private var scanning: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(model.paused ? Copy.paused : TemporaryCopy.scanning).designText("label")
                    .accessibilityIdentifier("mode.capture")
                Spacer(minLength: 0)
                if model.currentRowID != nil && !model.paused {
                    HStack(spacing: 12) {
                        Text(position).accessibilityIdentifier("position")
                        CaptureTallies(rows: model.rows, captured: model.captured)
                    }.designText("label")
                }
            }
            CaptureFocusNotice(focus: focus)
            if model.confirmation != nil { CaptureConfirmation(model: model) }
            else if model.paused { PausedNotice(model: model) }
            else if model.scanAvailable, let row = model.currentRow {
                tag(row).overlay(alignment: .bottomTrailing) {
                    FocusedCaptureControls(model: model, focus: focus)
                        .fixedSize().padding(.leading, 8).background(DesignTokens.color("sage", scheme))
                }
                SampleStrip(samples: model.samples, simulated: model.demoInUse, display: display,
                    disabled: model.state == .capturing(.scanning) || model.state == .capturing(.saving)) {
                        model.retake($0); focus.focusCapture()
                    }
            } else { Text(TemporaryCopy.review).designText("heading") }
            recents
            HStack(spacing: 8) {
                if model.confirmation == nil {
                    CaptureControls(model: model, focusCapture: focus.focusCapture, showsPrimary: false)
                }
                if model.demoInUse { SimulatedIndicator().frame(width: 400).accessibilityIdentifier("simulated") }
            }
            if let message = model.notice {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.headline).designText("heading").accessibilityIdentifier("notice").accessibilityValue(message.headline)
                    if !message.body.isEmpty { Text(message.body) }
                }
            }
            discardedSamples
            ForEach(model.readinessNotices, id: \.id) { message in
                Text(message.headline + (message.body.isEmpty ? "" : " " + message.body)).designText("body")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background { CaptureKeyTarget(model: model, focus: focus) }
        .background(DesignTokens.color("sage", scheme))
        .accessibilityElement(children: .contain).accessibilityLabel(TemporaryCopy.captureArea)
        .accessibilityIdentifier("capture-area")
        .onAppear { focus.focusCapture() }
    }

    private func summary(_ message: CaptureNotice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(message.headline).designText("title")
                    Text(message.body).designText("body")
                    Button(Copy.done, action: model.closeFinished)
                        .buttonStyle(DesignButtonStyle(.primary)).accessibilityIdentifier("done")
                }.frame(width: 240, alignment: .leading)
                    .accessibilityElement(children: .contain).accessibilityLabel(message.headline)
                    .accessibilityIdentifier("finished")
                RecentsStrip(rows: model.recents, display: display) {
                    showsSetAside = false; model.showInCollection($0)
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.demoInUse { SimulatedIndicator().accessibilityIdentifier("simulated") }
            discardedSamples
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignTokens.color("sage", scheme))
    }

    @ViewBuilder private var discardedSamples: some View {
        if let message = model.discardNotice {
            VStack(alignment: .leading, spacing: 4) {
                Text(message.headline)
                Text(message.body)
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel(message.headline).accessibilityValue(message.body)
                .accessibilityIdentifier("samples-discarded")
        }
    }

    private func tag(_ row: CaptureRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                Circle().fill(DesignTokens.color("sage", scheme))
                    .overlay(Circle().strokeBorder(DesignTokens.color("action", scheme), lineWidth: 4))
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                Text(row.code).designText("scan-code").fixedSize()
                    .accessibilityIdentifier("current-code")
                Text(row.name ?? "").designText("scan-name").frame(maxWidth: .infinity, alignment: .leading)
            }
            SampleCounter(filled: model.samples.map { $0 != nil }, activity: activity)
                .accessibilityIdentifier("counter").frame(height: 48, alignment: .leading)
        }.padding(.horizontal, 16).padding(.vertical, 4)
            .background(DesignTokens.color("tag", scheme), in: SwatchTagShape())
    }

    @ViewBuilder private var recents: some View {
        if !model.recents.isEmpty {
            RecentsStrip(rows: model.recents, display: display) {
                showsSetAside = false; model.showInCollection($0); focus.focusCapture()
            }
        }
    }

    @ViewBuilder private var collectionBody: some View {
        if reviewing || showsSetAside {
            SetAsideList(rows: model.reviewRows,
                scan: model.canDecide ? { row in model.onSurface("collection") { model.chooseReview(row) }; focus.focusCapture() } : nil,
                leave: model.canDecide ? { row in model.onSurface("collection") { model.offerLeaveSetAside(row) } } : nil,
                leaveAll: model.canDecide ? { model.onSurface("collection", model.offerLeaveAllSetAside) } : nil,
                close: model.canDecide ? { model.onSurface("collection", model.leaveReview) } : nil)
        } else {
            CaptureSwatchTable(rows: model.rows, currentRowID: model.currentRowID, display: display,
                selection: Binding(get: { model.selection }, set: { model.selectRow($0) }),
                scrollTo: model.selection, followsCurrent: model.state.isCapturing,
                savedRevision: model.savedRevision, scrollRevision: model.scrollRevision, userScrolled: model.scrolled)
                .modifier(TableFocusRing())
        }
    }

    private var activity: SampleCounter.Activity {
        model.state == .capturing(.scanning) ? .scanning : model.state == .capturing(.saving) ? .saving :
            model.state == .capturing(.review) ? .review : .waiting
    }
    private var position: String {
        let index = model.rows.firstIndex { $0.id == model.currentRowID }.map { $0 + 1 } ?? 0
        return "row \(index) of \(model.rows.count)"
    }
}

// The views below read the focus themselves. Were the layout to read it, a click in
// the table would redraw the table halfway through the click and lose the selection.
private struct CaptureFocusNotice: View {
    let focus: CaptureFocus
    var body: some View {
        // Always takes its space, so the table does not move under the pointer.
        Text(TemporaryCopy.captureFocusRequired).designText("label")
            .accessibilityIdentifier("capture-focus-notice")
            .opacity(focus.focused ? 0 : 1).accessibilityHidden(focus.focused)
    }
}

private struct FocusedCaptureControls: View {
    let model: CaptureModel
    let focus: CaptureFocus
    var body: some View {
        CaptureControls(model: model, focused: focus.focused, focusCapture: focus.focusCapture, showsManagement: false)
    }
}
