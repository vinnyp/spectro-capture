import SwiftUI

struct CaptureWorkspace: View {
    let model: CaptureModel
    let display: DisplayGamut?
    @State private var focus = CaptureFocus()
    @FocusState private var tableFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            CaptureCollectionSidebar(model: model)
            VStack(spacing: 0) {
                CaptureCollectionHeader(model: model)
                ScanningArea(model: model, display: display, focus: focus)
                if !model.recents.isEmpty && model.state != .finished {
                    RecentsStrip(rows: model.recents, display: display) { row in
                        model.showInCollection(row); focus.focusCapture()
                    }
                }
                collectionBody
            }.background(DesignTokens.color("content", scheme))
        }.background(CaptureKeys(model: model, focus: focus))
    }
    @ViewBuilder private var collectionBody: some View {
        if model.place == .review && model.state.isCapturing {
            SetAsideList(rows: model.reviewRows,
                scan: model.canDecide ? { model.chooseReview($0) } : nil,
                leave: model.canDecide ? { model.offerLeaveSetAside($0) } : nil,
                leaveAll: model.canDecide ? { model.offerLeaveAllSetAside() } : nil)
        } else {
            CaptureSwatchTable(rows: model.rows, currentRowID: model.currentRowID, display: display,
                selection: Binding(get: { model.selection }, set: { model.selectRow($0) }),
                scrollTo: model.selection, followsCurrent: true, savedRevision: model.savedRevision, scrollRevision: model.scrollRevision)
                .focused($tableFocused).focusEffectDisabled().designFocusRing(tableFocused)
        }
    }

}

struct CaptureCollectionHeader: View {
    let model: CaptureModel
    var body: some View {
        HStack {
            Text(model.collection?.name ?? "SpectroCapture").designText("title")
            Spacer()
            Menu {
                Button(Copy.demoName, action: model.connectDemo).accessibilityIdentifier("device.demo")
                Text(Copy.demoHelper)
            } label: { Text(deviceTitle) }
                .fixedSize().accessibilityLabel(deviceTitle).accessibilityIdentifier("device.menu")
                .disabled(model.state != .ready && model.state != .blocked)
        }.padding(24)
    }
    private var deviceTitle: String { model.demoInUse ? "Demo Device" : Copy.deviceE35.actions }
}
