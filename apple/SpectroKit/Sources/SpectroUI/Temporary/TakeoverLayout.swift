import SwiftUI

struct TakeoverLayout: View {
    let model: CaptureModel
    let display: DisplayGamut?
    var body: some View { CaptureWorkspace(model: model, display: display) }
}
