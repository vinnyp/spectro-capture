import SwiftUI
import CoreGraphics

public struct LabD50: Sendable, Equatable {
    public let l: Double
    public let a: Double
    public let b: Double
    public init(l: Double, a: Double, b: Double) { self.l = l; self.a = a; self.b = b }
    public var cgColor: CGColor {
        // ICC D50 PCS white, no sRGB intermediate or cached display encoding.
        // Symmetric ranges are intentional: CoreGraphics centers its generated
        // Lab profile on the range midpoint. An asymmetric -128...127 range
        // shifts neutral a=b=0 and produces a visible near-black tint.
        let space = CGColorSpace(labWhitePoint: [0.9642, 1, 0.8249], blackPoint: nil,
                                 range: [-128, 128, -128, 128])!
        return CGColor(colorSpace: space, components: [l, a, b, 1])!
    }
}

public struct ColorChip: View {
    public enum Size: Sendable {
        case detail, recent, row, sample
        var dimensions: CGSize {
            switch self {
            case .detail: CGSize(width: DesignTokens.spacing["chip-detail"]!, height: DesignTokens.spacing["chip-detail"]!)
            case .recent: CGSize(width: DesignTokens.spacing["chip-recent"]!, height: DesignTokens.spacing["chip-recent"]!)
            case .sample: CGSize(width: 40, height: DesignTokens.spacing["chip-sample"]!)
            case .row: CGSize(width: 40, height: DesignTokens.spacing["chip-row"]!)
            }
        }
        var mat: CGFloat {
            switch self {
            case .detail: DesignTokens.spacing["space-2"]!
            case .recent, .sample: DesignTokens.spacing["space-1"]!
            case .row: 2
            }
        }
    }
    public let value: LabD50?
    public let marks: Set<SpecimenMark>
    public let size: Size
    @Environment(\.colorScheme) private var scheme
    public init(value: LabD50?, marks: Set<SpecimenMark> = [], size: Size = .detail) {
        self.value = value; self.marks = marks; self.size = size
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: DesignTokens.radius["radius-chip"]!) }
    public var body: some View {
        // A table row has room for the shapes alone; everywhere else a mark has its label.
        let layout = size == .row
            ? AnyLayout(HStackLayout(spacing: DesignTokens.spacing["space-1"]!))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: DesignTokens.spacing["space-1"]!))
        layout {
            if let value {
                // A filled shape, not a Canvas: in a window its layer keeps colors outside sRGB.
                shape.fill(Color(cgColor: value.cgColor))
                    .frame(minWidth: size == .sample ? 40 : size.dimensions.width,
                           maxWidth: size == .sample ? 120 : size.dimensions.width)
                    .frame(height: size.dimensions.height)
                    .padding(size.mat)
                    .background(DesignTokens.color("surround", scheme), in: shape)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Measured colour")
            } else {
                shape.strokeBorder(DesignTokens.color("control-line", scheme), lineWidth: 1)
                    .overlay { Rectangle().fill(DesignTokens.color("control-line", scheme)).frame(width: 12, height: 2) }
                    .frame(minWidth: size == .sample ? 40 : size.dimensions.width,
                           maxWidth: size == .sample ? 120 : size.dimensions.width)
                    .frame(height: size.dimensions.height)
                    .padding(size.mat)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(SpecimenMark.no_value.voiceOverName)
            }
            ForEach(SpecimenMark.allCases.filter { marks.contains($0) }, id: \.self) { mark in
                if size == .row || size == .sample { MarkIcon(mark) } else { MarkLabel(mark) }
            }
        }.transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}
