import SwiftUI

// Stand-in for the view worker; replace this entire file with their CaptureRootView.
public struct CaptureRootView: View {
    private let model: CaptureModel
    @FocusState private var captureFocus: Bool
    public init(model: CaptureModel) { self.model = model; DesignFonts.register() }
    public var body: some View {
        VStack(alignment: .leading) {
            if model.state == .choosingPlace {
                Text(model.locationNotice.headline).accessibilityIdentifier("notice")
                Text(model.locationNotice.body)
                Button(model.locationNotice.actions[0]) { model.choosePlace() }.accessibilityIdentifier("place.use")
                Button(Copy.chooseFolder) {}.accessibilityIdentifier("place.other")
            } else {
                Menu("Device") {
                    Button("Demo Device") { model.connectDemo() }.accessibilityIdentifier("device.demo")
                }.accessibilityIdentifier("device.menu")
                if model.demoInUse { Text("Demo Device — readings are generated, not measured").accessibilityIdentifier("simulated") }
                if let notice = model.notice {
                    Text(notice.headline).accessibilityIdentifier("notice")
                    Text(notice.body)
                    Button(Copy.tryAgain) { model.tryAgain() }.accessibilityIdentifier("file.retry")
                    Button(Copy.openDifferentFile) {}.accessibilityIdentifier("file.other")
                    Button(Copy.openThatFile) { if let path = model.path { model.openOther(path) } }.accessibilityIdentifier("file.openThat")
                }
                if model.collection == nil { Text("There's nothing to scan in this collection yet") }
                if let resume = model.resumeNotice {
                    Text(resume.headline)
                    Button(Copy.resume) { model.start() }.accessibilityIdentifier("resume").disabled(!model.canStart)
                } else {
                    Button(Copy.start) { model.start() }.accessibilityIdentifier("start").disabled(!model.canStart)
                }
                Button(Copy.checkAgain) { model.checkAgain() }.accessibilityIdentifier("check-again")
                VStack {
                    Text(model.currentRow?.code ?? "").accessibilityIdentifier("current-code").accessibilityValue(model.currentRow?.code ?? "")
                    Text("\(min(model.accepted + 1, model.needed)) of \(model.needed)").accessibilityIdentifier("counter")
                    Button("Scan") { model.press() }.accessibilityIdentifier("scan").disabled(!model.scanAvailable)
                }.focusable().focused($captureFocus).accessibilityIdentifier("capture-area")
                    .onKeyPress(.return) { guard captureFocus, model.scanAvailable else { return .ignored }; model.press(); return .handled }
                if let finished = model.finishedNotice { Text(finished.headline).accessibilityIdentifier("finished") }
                List(model.collections, id: \.id) { item in Text(item.name) }.accessibilityIdentifier("collections")
                List(model.rows) { row in
                    Text(row.code).accessibilityIdentifier("row.\(row.code)")
                        .accessibilityValue("\(row.state)" + (row.color.map { " L* \($0.l) C* \($0.c) h° \($0.h)" } ?? ""))
                }.accessibilityIdentifier("swatch-table")
            }
        }.padding().frame(minWidth: 1000, minHeight: 680)
    }
}
