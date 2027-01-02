import SwiftUI

struct CaptureCollectionSidebar: View {
    let model: CaptureModel
    var showsCaptureIndicator = false
    @Environment(\.colorScheme) private var scheme
    @FocusState private var sidebarFocused: Bool
    var body: some View { sidebar }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Collections").designText("label").padding(.horizontal, 16).padding(.top, 24)
            List(model.collections, id: \.id) { collection in
                VStack(alignment: .leading, spacing: 4) {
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
                    if showsCaptureIndicator && model.state.isCapturing && model.collection?.id == collection.id {
                        Text(model.paused ? Copy.paused : TemporaryCopy.scanning).designText("label")
                            .accessibilityIdentifier("mode.sidebar")
                    }
                }.listRowBackground(DesignTokens.color("drawer", scheme))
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

}
