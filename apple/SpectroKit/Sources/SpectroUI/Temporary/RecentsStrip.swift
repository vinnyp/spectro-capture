import SwiftUI

struct RecentsStrip: View {
    let rows: [CaptureRow]
    let display: DisplayGamut?
    var action: ((Int64) -> Void)? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 16) {
            ForEach(Array(rows.prefix(5))) { row in
                if let action {
                    Button { action(row.id) } label: { entry(row) }.buttonStyle(.plain)
                        .accessibilityLabel(row.code).accessibilityIdentifier("recent.\(row.id)")
                } else {
                    entry(row).accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.code).accessibilityIdentifier("recent.\(row.id)")
                        .accessibilityAddTraits(.isStaticText)
                }
            }
        }
        .padding(12)
        .background(DesignTokens.color("surround", scheme))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent scans").accessibilityIdentifier("recents")
    }
    private func entry(_ row: CaptureRow) -> some View {
        VStack(spacing: 4) {
            ColorChip(value: row.lab, marks: row.marks(display: display), size: .recent)
            Text(row.code).designText("label")
        }
    }
}
