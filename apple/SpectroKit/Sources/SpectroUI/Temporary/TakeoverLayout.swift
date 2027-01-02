import SwiftUI

struct TakeoverLayout: View {
    let model: CaptureModel
    let display: DisplayGamut?
    @State private var focus = CaptureFocus()
    @State private var visiting = false
    @Environment(\.colorScheme) private var scheme

    private var takeover: Bool { model.state.isCapturing && !(model.paused && visiting) }

    var body: some View {
        Group {
            if takeover {
                VStack(spacing: 0) {
                    if model.place == .review && model.currentRowID == nil && model.confirmation == nil {
                        VStack(spacing: 0) {
                            if model.paused { PausedNotice(model: model) }
                            SetAsideList(rows: model.reviewRows,
                                scan: model.canDecide ? { model.chooseReview($0) } : nil,
                                leave: model.canDecide ? { model.offerLeaveSetAside($0) } : nil,
                                leaveAll: model.canDecide ? { model.offerLeaveAllSetAside() } : nil,
                                close: model.canDecide ? { model.leaveReview() } : nil)
                            CaptureControls(model: model, showsPrimary: false).padding(24)
                            if model.demoInUse { SimulatedIndicator().accessibilityIdentifier("simulated").padding(.horizontal, 24).padding(.bottom, 16) }
                        }
                        // The list is the scanning surface here, so "Pause" and "End session" keep their keys.
                        .background { CaptureKeyTarget(model: model, focus: focus) }
                        .onAppear { focus.focusCapture() }
                    } else {
                        // Messages can make this taller than a small window; recents stay on screen.
                        ScrollView { ScanningArea(model: model, display: display, focus: focus) }
                            .scrollBounceBehavior(.basedOnSize)
                    }
                    if model.paused {
                        Button(TemporaryCopy.showCollection) { visiting = true; model.move("open_collection", surface: "collection") }
                            .buttonStyle(DesignButtonStyle()).accessibilityIdentifier("takeover.show-collection")
                            .padding(.bottom, 16)
                    }
                    RecentsStrip(rows: model.recents, display: display,
                        action: model.paused ? { visit($0) } : nil)
                }.padding(.top, 8).accessibilityElement(children: .contain)
                    .accessibilityLabel(TemporaryCopy.scanning).accessibilityIdentifier("takeover")
            } else {
                HStack(spacing: 0) {
                    if !model.state.isCapturing && model.finishedNotice == nil { CaptureCollectionSidebar(model: model) }
                    VStack(spacing: 0) {
                        if model.state.isCapturing {
                            HStack {
                                Text(model.collection?.name ?? "SpectroCapture").designText("title")
                                Spacer()
                                if let line = model.shortcutNotice {
                                    Text(line).designText("body").accessibilityIdentifier("capture-focus-notice")
                                }
                                Button(TemporaryCopy.backToScanning) { visiting = false; model.move("leave_collection", surface: "capture") }
                                    .buttonStyle(DesignButtonStyle()).accessibilityIdentifier("takeover.back")
                            }.padding(24)
                            if model.demoInUse { SimulatedIndicator().accessibilityIdentifier("simulated").padding(.horizontal, 24).padding(.bottom, 24) }
                        } else {
                            CaptureCollectionHeader(model: model)
                            if let message = model.finishedNotice {
                                HStack(alignment: .top, spacing: 16) {
                                    CaptureNoticeView(message: message) {
                                        Button(Copy.done, action: model.closeFinished)
                                            .buttonStyle(DesignButtonStyle(.primary)).accessibilityIdentifier("done")
                                    }.accessibilityElement(children: .contain)
                                        .accessibilityLabel(message.headline).accessibilityIdentifier("finished")
                                    RecentsStrip(rows: model.recents, display: display, action: model.showInCollection)
                                        .fixedSize(horizontal: true, vertical: false)
                                }.padding(.horizontal, 24).padding(.bottom, 24)
                                if model.demoInUse { SimulatedIndicator().accessibilityIdentifier("simulated").padding(.horizontal, 24) }
                            } else {
                                ScanningArea(model: model, display: display, focus: focus)
                            }
                        }
                        CaptureSwatchTable(rows: model.rows, currentRowID: model.currentRowID, display: display,
                            selection: Binding(get: { model.selection }, set: { model.selectRow($0) }),
                            scrollTo: model.selection, followsCurrent: model.state.isCapturing,
                            savedRevision: model.savedRevision, scrollRevision: model.scrollRevision, userScrolled: model.scrolled)
                            .modifier(TableFocusRing())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.color("content", scheme))
        .background(CaptureKeys(model: model, focus: focus))
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
        .onChange(of: model.paused) { if !model.paused { visiting = false } }
        .onChange(of: model.state.isCapturing) { visiting = false }
    }

    private func visit(_ row: Int64) { model.showInCollection(row); visiting = true }
}
