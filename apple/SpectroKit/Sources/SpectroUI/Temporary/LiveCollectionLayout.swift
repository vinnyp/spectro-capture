import SwiftUI

struct LiveCollectionLayout: View {
    let model: CaptureModel
    let display: DisplayGamut?
    var body: some View { CaptureWorkspace(model: model, display: display) }
}
