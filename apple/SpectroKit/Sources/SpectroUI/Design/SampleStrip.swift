import SwiftUI
import SpectroCore

public struct SampleStrip: View {
    public let samples: [RowColor?]
    public let simulated: Bool
    public let display: DisplayGamut?
    public let disabled: Bool
    public let retake: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    public init(samples: [RowColor?], simulated: Bool, display: DisplayGamut?, disabled: Bool,
                retake: @escaping (Int) -> Void) {
        self.samples = samples; self.simulated = simulated; self.display = display
        self.disabled = disabled; self.retake = retake
    }
    public var body: some View {
        HStack(spacing: 8) {
            ForEach(samples.indices, id: \.self) { index in
                let color = samples[index]
                let marks = colorMarks(color, simulated: simulated, display: display)
                HStack(spacing: 4) {
                    ColorChip(value: color.map { LabD50(l: $0.l, a: $0.a, b: $0.b) }, size: .sample)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sample \(index + 1)").designText("label").fixedSize().accessibilityHidden(true)
                        HStack(spacing: 4) {
                            if color != nil {
                                ForEach(SpecimenMark.allCases.filter { marks.contains($0) }, id: \.self) { MarkIcon($0) }
                            }
                        }.frame(height: 16)
                        ZStack {
                            Text(Copy.retake).designText(.init(size: 13, line: 18, weight: 500))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .hidden().accessibilityHidden(true)
                            if color != nil {
                                Button(Copy.retake) { retake(index + 1) }
                                    .buttonStyle(DesignButtonStyle()).disabled(disabled)
                                    .accessibilityLabel(Copy.retakeSample(index + 1))
                                    .accessibilityIdentifier("retake.\(index + 1)")
                            }
                        }
                    }.fixedSize(horizontal: true, vertical: false)
                }.frame(maxWidth: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Sample \(index + 1)")
                    .accessibilityIdentifier("sample.\(index + 1)")
            }
        }.padding(8).foregroundStyle(DesignTokens.color("ink", scheme))
            .background(DesignTokens.color("surround", scheme))
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}
