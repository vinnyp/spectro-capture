import SwiftUI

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
