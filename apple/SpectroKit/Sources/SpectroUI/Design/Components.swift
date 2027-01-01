import SwiftUI

public struct SampleCounter: View {
    public enum Activity: Sendable { case waiting, scanning, review, saving, failed }
    public let filled: [Bool]
    public var total: Int { filled.count }
    public var accepted: Int { filled.filter { $0 }.count }
    public let activity: Activity
    @Environment(\.colorScheme) private var scheme
    public init(filled: [Bool], activity: Activity = .waiting) {
        precondition((1...5).contains(filled.count))
        self.filled = filled; self.activity = activity
    }
    private var next: Int { filled.firstIndex(of: false) ?? total }
    private var label: String { "sample \(min(next + 1, total)) of \(total)" }
    private func outline(_ index: Int) -> String {
        guard index == next else { return "control-line" }
        switch activity {
        case .waiting, .review, .saving: return "control-line"
        case .scanning: return "leaf"
        case .failed: return "caution"
        }
    }
    public var body: some View {
        HStack(spacing: DesignTokens.spacing["space-1"]!) {
            ForEach(0..<total, id: \.self) { index in
                ZStack(alignment: .leading) {
                    if filled[index] || (index == next && activity == .scanning) {
                        Rectangle().fill(DesignTokens.color("leaf", scheme))
                            .frame(width: filled[index] ? 38 : 19)
                    }
                    if !filled[index] {
                        RoundedRectangle(cornerRadius: DesignTokens.radius["radius-step"]!)
                            .strokeBorder(DesignTokens.color(outline(index), scheme), lineWidth: 2)
                    }
                    if index == next && activity == .failed {
                        Text("×").designText(.init(size: 14, line: 10, weight: 700)).foregroundStyle(DesignTokens.color("caution", scheme)).frame(maxWidth: .infinity)
                    }
                }.frame(width: 38, height: 16).clipShape(RoundedRectangle(cornerRadius: DesignTokens.radius["radius-step"]!))
            }
            Text(label).designText("scan-count").fixedSize()
                .foregroundStyle(DesignTokens.color("ink", scheme)).padding(.leading, 8)
        }.accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(label)
            .accessibilityValue(activity == .review ? "All samples taken" : "\(accepted) accepted; \(activity == .scanning ? "Scanning" : activity == .saving ? "Saving" : activity == .failed ? "Last scan failed; samples kept" : "Waiting for the next scan")")
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}

public struct SimulatedIndicator: View {
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public var body: some View {
        HStack(spacing: 12) {
            Canvas { context, size in
                var path = Path()
                for x in stride(from: -size.height, through: size.width, by: 7 * 2.0.squareRoot()) {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                }
                context.stroke(path, with: .color(DesignTokens.color("leaf", scheme)), lineWidth: 2)
            }.frame(width: 48).clipped().accessibilityHidden(true)
            HStack(spacing: 0) {
                Text("Demo Device").designText(.init(size: 13, line: 18, weight: 600))
                Text(" — readings are generated, not measured").designText("body")
            }.accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityLabel("Demo Device — readings are generated, not measured")
                .foregroundStyle(DesignTokens.color("ink", scheme))
            Spacer(minLength: 0)
        }.frame(height: 32)
            .overlay(Rectangle().strokeBorder(DesignTokens.color("control-line", scheme), lineWidth: 1))
    }
}

public struct SwatchTagShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        return Path { p in
            p.move(to: CGPoint(x: rect.minX + 28, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + 28, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - 34))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + 34))
            p.closeSubpath()
        }
    }
}
public struct SwatchTag: View {
    public let code: String
    public let name: String
    public let filled: [Bool]
    public var total: Int { filled.count }
    public var accepted: Int { filled.filter { $0 }.count }
    public let activity: SampleCounter.Activity
    @Environment(\.colorScheme) private var scheme
    public init(code: String, name: String, filled: [Bool], activity: SampleCounter.Activity = .waiting) {
        self.code = code; self.name = name; self.filled = filled; self.activity = activity
    }
    public var body: some View {
        HStack(spacing: 20) {
            Circle().fill(DesignTokens.color("sage", scheme))
                .overlay(Circle().strokeBorder(DesignTokens.color("action", scheme), lineWidth: 4))
                .frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(code).designText("scan-code").accessibilityIdentifier("current-code")
                Text(name).designText("scan-name").padding(.top, DesignTokens.spacing["space-1"]!)
                SampleCounter(filled: filled, activity: activity).accessibilityIdentifier("counter").padding(.top, DesignTokens.spacing["space-4"]!)
            }
            Spacer(minLength: 0)
        }.padding(EdgeInsets(top: 26, leading: 20, bottom: 24, trailing: 32)).foregroundStyle(DesignTokens.color("ink", scheme))
            .background(DesignTokens.color("tag", scheme), in: SwatchTagShape())
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}

public struct DesignButtonStyle: ButtonStyle {
    public enum Role: Sendable { case primary, standard, caution }
    private let role: Role
    private let large: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    public init(_ role: Role = .standard, large: Bool = false) { self.role = role; self.large = large }

    private var fill: String { role == .primary ? "action" : role == .caution ? "caution" : "content" }
    private var text: String { role == .primary ? "on-action" : role == .caution ? "on-caution" : "ink" }
    private var border: String { role == .standard ? "control-line" : fill }
    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.radius["radius-control"]!)
        configuration.label
            .designText(large ? .init(size: 17, line: 22, weight: 600) : .init(size: 13, line: 18, weight: 500))
            .padding(.horizontal, DesignTokens.spacing[large ? "space-6" : "space-3"]!)
            .padding(.vertical, large ? 13 : 6)
            .foregroundStyle(DesignTokens.color(enabled ? text : "ink-2", scheme))
            .background { if enabled { shape.fill(DesignTokens.color(fill, scheme)) } }
            .overlay {
                shape.strokeBorder(DesignTokens.color(enabled ? border : "control-line", scheme),
                                   style: StrokeStyle(lineWidth: 1, dash: enabled ? [] : [3, 3]))
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(shape)
            .focusEffectDisabled().designFocusRing(focused)
    }
}
public struct DesignFocusRing: ViewModifier {
    public let focused: Bool
    public let onDrawer: Bool
    @Environment(\.colorScheme) private var scheme
    public func body(content: Content) -> some View {
        content.overlay {
            if focused {
                RoundedRectangle(cornerRadius: DesignTokens.radius["radius-control"]! + 4)
                    .strokeBorder(DesignTokens.color(onDrawer ? "on-drawer" : "ink", scheme), lineWidth: 2)
                    .padding(-4).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
public extension View {
    func designFocusRing(_ focused: Bool, onDrawer: Bool = false) -> some View {
        modifier(DesignFocusRing(focused: focused, onDrawer: onDrawer))
    }
}
