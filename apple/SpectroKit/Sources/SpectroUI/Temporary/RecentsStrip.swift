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
                        .accessibilityLabel(spoken(row)).accessibilityIdentifier("recent.\(row.id)")
                } else {
                    entry(row).accessibilityElement(children: .ignore)
                        .accessibilityLabel(spoken(row)).accessibilityIdentifier("recent.\(row.id)")
                        .accessibilityAddTraits(.isStaticText)
                }
            }
        }
        .padding(8)
        .background(DesignTokens.color("surround", scheme))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent scans").accessibilityIdentifier("recents")
    }
    private func spoken(_ row: CaptureRow) -> String {
        ([row.code] + SpecimenMark.allCases.filter { row.marks(display: display).contains($0) }.map(\.voiceOverName)).joined(separator: ", ")
    }
    private func entry(_ row: CaptureRow) -> some View {
        VStack(spacing: 4) {
            ColorChip(value: row.lab, marks: row.marks(display: display), size: .recent)
            Text(row.code).designText("label")
        }
    }
}
