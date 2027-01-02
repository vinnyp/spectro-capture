import SpectroCore
import SwiftUI

struct SetAsideList: View {
    let rows: [SetAsideRow]
    var scan: ((Int64) -> Void)? = nil
    var leave: ((Int64) -> Void)? = nil
    var leaveAll: (() -> Void)? = nil
    var close: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme

    private func details(_ row: SetAsideRow) -> String {
        "\(TemporaryCopy.cause(row.latestCause)), \(row.attempts) \(row.attempts == 1 ? "attempt" : "attempts"), \(row.samplesKept) \(row.samplesKept == 1 ? "sample" : "samples") kept"
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text(TemporaryCopy.setAsideSwatches).designText("title").accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if let close {
                        Button(TemporaryCopy.leaveReview, action: close)
                            .buttonStyle(DesignButtonStyle()).accessibilityIdentifier("set-aside.close-review")
                    }
                }
                ForEach(rows, id: \.itemId) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(row.code).designText("heading")
                        if let name = row.name { Text(name).designText("body") }
                        HStack {
                            Text(details(row)).designText("body")
                        }.accessibilityElement(children: .ignore).accessibilityLabel(details(row))
                            .accessibilityIdentifier("set-aside.details.\(row.itemId)")
                        if row.settled {
                            Text("Left set aside").designText("label")
                                .accessibilityIdentifier("set-aside.settled.\(row.itemId)")
                        }
                        // A swatch already left set aside can still be scanned again.
                        if scan != nil || leave != nil {
                            HStack(spacing: 12) {
                                if let scan {
                                    Button(Copy.scan) { scan(row.itemId) }
                                        .accessibilityLabel("\(Copy.scan) \(row.code)")
                                        .accessibilityIdentifier("set-aside.scan.\(row.itemId)")
                                }
                                if let leave, !row.settled {
                                    Button("Leave it set aside") { leave(row.itemId) }
                                        .accessibilityLabel("Leave \(row.code) set aside")
                                        .accessibilityIdentifier("set-aside.leave.\(row.itemId)")
                                }
                            }.buttonStyle(DesignButtonStyle())
                        }
                    }.accessibilityElement(children: .contain)
                        .accessibilityLabel(row.code).accessibilityIdentifier("set-aside.row.\(row.itemId)")
                }
                if rows.contains(where: { !$0.settled }), let leaveAll {
                    Button("Leave them all set aside", action: leaveAll)
                        .buttonStyle(DesignButtonStyle()).accessibilityIdentifier("set-aside.leave-all")
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }.background(DesignTokens.color("content", scheme))
            .accessibilityLabel(Copy.reviewSetAside).accessibilityIdentifier("set-aside-list")
    }
}
