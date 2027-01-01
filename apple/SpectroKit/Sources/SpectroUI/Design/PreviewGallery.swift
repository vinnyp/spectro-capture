#if DEBUG
import SwiftUI

/// Invented swatches only. This gallery is never part of a release build.
public struct PreviewGallery: View {
    @Environment(\.colorScheme) private var scheme
    public init() {}
    private func surface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(DesignTokens.color("content", scheme))
    }
    private func group(_ title: String, _ marks: [SpecimenMark]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).designText("label").foregroundStyle(DesignTokens.color("ink-2", scheme))
            ForEach(marks, id: \.self) { MarkLabel($0) }
        }
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            surface {
                HStack(spacing: 12) {
                    Button("Start capture session") {}.buttonStyle(DesignButtonStyle(.primary))
                    Button("Pause") {}.buttonStyle(DesignButtonStyle())
                    Button("Skip") {}.buttonStyle(DesignButtonStyle()).designFocusRing(true)
                    Button("Delete swatch") {}.buttonStyle(DesignButtonStyle(.caution))
                    Button("Export collection") {}.buttonStyle(DesignButtonStyle()).disabled(true)
                }
            }
            surface {
                HStack(alignment: .top, spacing: 24) {
                    ColorChip(value: .init(l: 43.5, a: -15.5, b: -19.2))
                    ColorChip(value: .init(l: 42.1, a: 43, b: 34), size: .recent)
                    ColorChip(value: .init(l: 65.2, a: -10.3, b: 28.5), size: .row)
                    ColorChip(value: nil, size: .row)
                    ColorChip(value: .init(l: 65, a: 75, b: 90), marks: [.outside_srgb], size: .recent)
                }
            }
            HStack(alignment: .center, spacing: 32) {
                SwatchTag(code: "B-014", name: "Harbor Slate", filled: [true, false, false]).frame(width: 640)
                Spacer(minLength: 0)
                Button("Scan") {}.buttonStyle(DesignButtonStyle(.primary, large: true))
            }.padding(32).background(DesignTokens.color("sage", scheme))
            surface {
                HStack(alignment: .top, spacing: 40) {
                    VStack(alignment: .leading, spacing: 24) {
                        group("Colour beyond a limit", [.cannot_show, .outside_srgb])
                        group("Waiting on you", [.re_scan_unanswered])
                    }
                    VStack(alignment: .leading, spacing: 24) {
                        group("Where the reading came from", [.simulated, .non_spectral, .samples_disagreed, .imported])
                        group("Earlier readings", [.never_true, .awaiting_answer])
                    }
                    group("No colour to show", [.value_absent, .no_value, .unreadable])
                }
            }
            surface {
                HStack(spacing: 24) {
                    RowStateLabel(.pending); RowStateLabel(.captured); RowStateLabel(.setAside)
                }
            }
            surface {
                VStack(alignment: .leading, spacing: 16) {
                    SampleCounter(filled: [true, false, false])
                    SampleCounter(filled: [true, false, false], activity: .scanning)
                    SampleCounter(filled: [true, false, false], activity: .failed)
                    SampleCounter(filled: [true, true, true, true, true])
                }
            }
            surface { SimulatedIndicator() }
        }.padding(8).frame(width: 980)
            .background(DesignTokens.color("line", scheme))
            .foregroundStyle(DesignTokens.color("ink", scheme))
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}
#Preview("Light") { PreviewGallery().environment(\.colorScheme, .light) }
#Preview("Dark") { PreviewGallery().environment(\.colorScheme, .dark) }
#endif
