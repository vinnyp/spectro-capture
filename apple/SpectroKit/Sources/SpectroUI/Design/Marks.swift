import SwiftUI

public enum SpecimenMark: String, CaseIterable, Sendable {
    case cannot_show = "cannot-show"
    case outside_srgb = "outside-srgb"
    case simulated = "simulated"
    case non_spectral = "non-spectral"
    case samples_disagreed = "samples-disagreed"
    case imported = "imported"
    case value_absent = "value-absent"
    case no_value = "no-value"
    case unreadable = "unreadable"
    case re_scan_unanswered = "re-scan-unanswered"
    case never_true = "never-true"
    case awaiting_answer = "awaiting-answer"
    case pending = "pending"
    case captured = "captured"
    case set_aside = "set-aside"
    public var label: String {
        switch self {
        case .cannot_show: "Can't show"
        case .outside_srgb: "Outside sRGB"
        case .simulated: "Simulated"
        case .non_spectral: "No spectral data"
        case .samples_disagreed: "Samples disagreed"
        case .imported: "From Nix Toolkit"
        case .value_absent: "Not in this condition"
        case .no_value: "No current value"
        case .unreadable: "Unreadable"
        case .re_scan_unanswered: "Re-scan unanswered"
        case .never_true: "Never right"
        case .awaiting_answer: "Awaiting answer"
        case .pending: "Pending"
        case .captured: "Captured"
        case .set_aside: "Set aside"
        }
    }
    public var voiceOverName: String {
        switch self {
        case .cannot_show: "can't show on this screen"
        case .outside_srgb: "outside sRGB"
        case .simulated: "simulated reading"
        case .non_spectral: "no spectral data"
        case .samples_disagreed: "samples disagreed"
        case .imported: "imported from Nix Toolkit"
        case .value_absent: "not in this condition"
        case .no_value: "no current value"
        case .unreadable: "unreadable"
        case .re_scan_unanswered: "re-scan unanswered"
        case .never_true: "never right"
        case .awaiting_answer: "awaiting answer"
        case .pending: "pending"
        case .captured: "captured"
        case .set_aside: "set aside"
        }
    }
    public var isRowState: Bool { [.pending, .captured, .set_aside].contains(self) }
}

/// Geometry transcribed from the supplied 16×16 SVG masters, without normalization.
public struct MarkIcon: View {
    public let mark: SpecimenMark
    @Environment(\.colorScheme) private var scheme
    public init(_ mark: SpecimenMark) { self.mark = mark }
    public var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 16, y: size.height / 16)
            let ink = DesignTokens.color(mark.isRowState ? "leaf" : "ink", scheme)
            let cutout = DesignTokens.color("on-leaf", scheme)
            switch mark {
            case .cannot_show:
                var p0 = Path()
                p0.addRect(CGRect(x: 1.75, y: 2.75, width: 12.5, height: 8.5))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
                var p1 = Path()
                p1.move(to: CGPoint(x: 5.5, y: 14.0))
                p1.addLine(to: CGPoint(x: 10.5, y: 14.0))
                p1.move(to: CGPoint(x: 3.5, y: 13.0))
                p1.addLine(to: CGPoint(x: 12.5, y: 1.0))
                context.stroke(p1, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .outside_srgb:
                var p0 = Path()
                p0.move(to: CGPoint(x: 1.25, y: 14.25))
                p0.addLine(to: CGPoint(x: 12.75, y: 14.25))
                p0.addLine(to: CGPoint(x: 7.0, y: 3.75))
                p0.closeSubpath()
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
                var p1 = Path()
                p1.addEllipse(in: CGRect(x: 11.25, y: 1.0, width: 4.0, height: 4.0))
                context.fill(p1, with: .color(ink))
            case .simulated:
                var p0 = Path()
                p0.addRect(CGRect(x: 1.75, y: 1.75, width: 12.5, height: 12.5))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
                var p1 = Path()
                p1.move(to: CGPoint(x: 2.0, y: 8.0))
                p1.addLine(to: CGPoint(x: 8.0, y: 2.0))
                p1.move(to: CGPoint(x: 2.0, y: 14.0))
                p1.addLine(to: CGPoint(x: 14.0, y: 2.0))
                p1.move(to: CGPoint(x: 8.0, y: 14.0))
                p1.addLine(to: CGPoint(x: 14.0, y: 8.0))
                context.stroke(p1, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .non_spectral:
                var p0 = Path()
                p0.move(to: CGPoint(x: 3.0, y: 14.0))
                p0.addLine(to: CGPoint(x: 3.0, y: 8.0))
                p0.move(to: CGPoint(x: 8.0, y: 14.0))
                p0.addLine(to: CGPoint(x: 8.0, y: 3.0))
                p0.move(to: CGPoint(x: 13.0, y: 14.0))
                p0.addLine(to: CGPoint(x: 13.0, y: 10.0))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .samples_disagreed:
                var p0 = Path()
                p0.move(to: CGPoint(x: 2.0, y: 5.75))
                p0.addLine(to: CGPoint(x: 14.0, y: 5.75))
                p0.move(to: CGPoint(x: 2.0, y: 10.25))
                p0.addLine(to: CGPoint(x: 14.0, y: 10.25))
                p0.move(to: CGPoint(x: 10.5, y: 2.0))
                p0.addLine(to: CGPoint(x: 5.5, y: 14.0))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .imported:
                var p0 = Path()
                p0.move(to: CGPoint(x: 8.0, y: 1.5))
                p0.addLine(to: CGPoint(x: 8.0, y: 10.0))
                p0.move(to: CGPoint(x: 4.5, y: 6.75))
                p0.addLine(to: CGPoint(x: 8.0, y: 10.25))
                p0.addLine(to: CGPoint(x: 11.5, y: 6.75))
                p0.move(to: CGPoint(x: 1.75, y: 10.5))
                p0.addLine(to: CGPoint(x: 1.75, y: 14.25))
                p0.addLine(to: CGPoint(x: 14.25, y: 14.25))
                p0.addLine(to: CGPoint(x: 14.25, y: 10.5))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .value_absent:
                var p0 = Path()
                p0.addRect(CGRect(x: 1.75, y: 1.75, width: 12.5, height: 12.5))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: [2.6, 2.4]))
            case .no_value:
                var p0 = Path()
                p0.move(to: CGPoint(x: 3.0, y: 8.0))
                p0.addLine(to: CGPoint(x: 13.0, y: 8.0))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .unreadable:
                var p0 = Path()
                p0.move(to: CGPoint(x: 3.0, y: 3.0))
                p0.addLine(to: CGPoint(x: 13.0, y: 13.0))
                p0.move(to: CGPoint(x: 13.0, y: 3.0))
                p0.addLine(to: CGPoint(x: 3.0, y: 13.0))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .butt, lineJoin: .miter, dash: []))
            case .re_scan_unanswered:
                var p0 = Path()
                p0.addEllipse(in: CGRect(x: 1.75, y: 1.75, width: 12.5, height: 12.5))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
                var p1 = Path()
                p1.move(to: CGPoint(x: 6.0, y: 6.4))
                p1.addCurve(to: CGPoint(x: 10.0, y: 6.4), control1: CGPoint(x: 6.0, y: 4.0), control2: CGPoint(x: 10.0, y: 4.0))
                p1.addCurve(to: CGPoint(x: 8.0, y: 9.4), control1: CGPoint(x: 10.0, y: 7.800000000000001), control2: CGPoint(x: 8.0, y: 7.9))
                context.stroke(p1, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
                var p2 = Path()
                p2.addEllipse(in: CGRect(x: 7.05, y: 10.65, width: 1.9, height: 1.9))
                context.fill(p2, with: .color(ink))
            case .never_true:
                var p0 = Path()
                p0.move(to: CGPoint(x: 8.0, y: 1.5))
                p0.addLine(to: CGPoint(x: 14.5, y: 8.0))
                p0.addLine(to: CGPoint(x: 8.0, y: 14.5))
                p0.addLine(to: CGPoint(x: 1.5, y: 8.0))
                p0.closeSubpath()
                p0.move(to: CGPoint(x: 4.9, y: 11.1))
                p0.addLine(to: CGPoint(x: 11.100000000000001, y: 4.8999999999999995))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .awaiting_answer:
                var p0 = Path()
                p0.move(to: CGPoint(x: 1.75, y: 2.25))
                p0.addLine(to: CGPoint(x: 14.25, y: 2.25))
                p0.addLine(to: CGPoint(x: 14.25, y: 10.75))
                p0.addLine(to: CGPoint(x: 7.5, y: 10.75))
                p0.addLine(to: CGPoint(x: 4.25, y: 14.0))
                p0.addLine(to: CGPoint(x: 4.25, y: 10.75))
                p0.addLine(to: CGPoint(x: 1.75, y: 10.75))
                p0.closeSubpath()
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
                var p1 = Path()
                p1.move(to: CGPoint(x: 5.0, y: 6.5))
                p1.addLine(to: CGPoint(x: 5.01, y: 6.5))
                p1.move(to: CGPoint(x: 8.0, y: 6.5))
                p1.addLine(to: CGPoint(x: 8.01, y: 6.5))
                p1.move(to: CGPoint(x: 11.0, y: 6.5))
                p1.addLine(to: CGPoint(x: 11.01, y: 6.5))
                context.stroke(p1, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .miter, dash: []))
            case .pending:
                var p0 = Path()
                p0.addEllipse(in: CGRect(x: 2.25, y: 2.25, width: 11.5, height: 11.5))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .captured:
                var p0 = Path()
                p0.addEllipse(in: CGRect(x: 1.5, y: 1.5, width: 13.0, height: 13.0))
                context.fill(p0, with: .color(ink))
                var p1 = Path()
                p1.move(to: CGPoint(x: 4.9, y: 8.2))
                p1.addLine(to: CGPoint(x: 7.1, y: 10.4))
                p1.addLine(to: CGPoint(x: 11.1, y: 6.0))
                context.stroke(p1, with: .color(cutout), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
            case .set_aside:
                var p0 = Path()
                p0.addEllipse(in: CGRect(x: 2.25, y: 2.25, width: 11.5, height: 11.5))
                context.stroke(p0, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter, dash: []))
                var p1 = Path()
                p1.move(to: CGPoint(x: 8.0, y: 2.25))
                p1.addArc(center: CGPoint(x: 8, y: 8), radius: 5.75, startAngle: .degrees(-90), endAngle: .degrees(-270), clockwise: true)
                p1.closeSubpath()
                context.fill(p1, with: .color(ink))
            }
        }.frame(width: 16, height: 16).accessibilityLabel(mark.voiceOverName)
    }
}

public struct MarkLabel: View {
    public let mark: SpecimenMark
    @Environment(\.colorScheme) private var scheme
    public init(_ mark: SpecimenMark) { self.mark = mark }
    public var body: some View {
        HStack(spacing: DesignTokens.spacing["space-1"]!) {
            MarkIcon(mark)
            Text(mark.label).designText("label").foregroundStyle(DesignTokens.color("ink", scheme))
        }.accessibilityElement(children: .ignore).accessibilityLabel(mark.voiceOverName)
    }
}
public struct RowStateLabel: View {
    public enum State: Sendable { case pending, captured, setAside }
    public let state: State
    public init(_ state: State) { self.state = state }
    public var body: some View {
        MarkLabel(state == .pending ? .pending : state == .captured ? .captured : .set_aside)
    }
}
