import SwiftUI
import CoreText
import Foundation

/// Approved design values. Dictionary keys preserve the published token names.
public enum DesignTokens {
    public struct ThemeColor: Sendable, Equatable {
        public let light: String
        public let dark: String
        public func color(_ scheme: ColorScheme) -> Color {
            let hex = scheme == .dark ? dark : light
            let value = UInt32(hex.dropFirst(), radix: 16)!
            return Color(.sRGB, red: Double((value >> 16) & 255)/255,
                         green: Double((value >> 8) & 255)/255, blue: Double(value & 255)/255, opacity: 1)
        }
    }
    public struct TypeStyle: Sendable, Equatable {
        public let family: String
        public let fontSize: Double
        public let lineHeight: Double
        public let fontWeight: Double
        public let letterSpacing: Double
        public let opticalSize: Double?
        init(family: String, fontSize: Double, lineHeight: Double, fontWeight: Double, letterSpacing: Double, opticalSize: Double?) {
            self.family = family; self.fontSize = fontSize; self.lineHeight = lineHeight
            self.fontWeight = fontWeight; self.letterSpacing = letterSpacing; self.opticalSize = opticalSize
        }
        /// Interface text inside a component, in the approved component sheet's sizes.
        init(size: Double, line: Double, weight: Double) {
            self.init(family: "sans", fontSize: size, lineHeight: line, fontWeight: weight, letterSpacing: 0, opticalSize: nil)
        }
    }
    public static let colors: [String: ThemeColor] = [
        "drawer": .init(light: "#123d2e", dark: "#0c261c"),
        "on-drawer": .init(light: "#eef4ea", dark: "#dfe9d8"),
        "sage": .init(light: "#dfe9d8", dark: "#162e23"),
        "tag": .init(light: "#ffffff", dark: "#3b4d43"),
        "content": .init(light: "#ffffff", dark: "#171717"),
        "surround": .init(light: "#ededed", dark: "#303030"),
        "selection": .init(light: "#e0e0e0", dark: "#3e3e3e"),
        "line": .init(light: "#e2e2e2", dark: "#333333"),
        "control-line": .init(light: "#66756c", dark: "#a3b0a8"),
        "ink": .init(light: "#14261e", dark: "#eaf1e6"),
        "ink-2": .init(light: "#46554d", dark: "#bac5bd"),
        "leaf": .init(light: "#1d6b4e", dark: "#86cfab"),
        "on-leaf": .init(light: "#ffffff", dark: "#10241b"),
        "action": .init(light: "#c23a26", dark: "#ff917b"),
        "on-action": .init(light: "#ffffff", dark: "#2b0e07"),
        "caution": .init(light: "#7d4a00", dark: "#f3bd5a"),
        "on-caution": .init(light: "#ffffff", dark: "#2a1c00"),
        "caution-wash": .init(light: "#fbeccb", dark: "#392b10"),
    ]
    public static let type: [String: TypeStyle] = [
        "scan-code": .init(family: "serif", fontSize: 96, lineHeight: 92, fontWeight: 600, letterSpacing: -0.02, opticalSize: 16),
        "scan-name": .init(family: "serif", fontSize: 28, lineHeight: 34, fontWeight: 400, letterSpacing: 0, opticalSize: nil),
        "scan-count": .init(family: "sans", fontSize: 18, lineHeight: 24, fontWeight: 600, letterSpacing: 0, opticalSize: nil),
        "title": .init(family: "serif", fontSize: 26, lineHeight: 30, fontWeight: 500, letterSpacing: 0, opticalSize: nil),
        "heading": .init(family: "serif", fontSize: 17, lineHeight: 22, fontWeight: 600, letterSpacing: 0, opticalSize: nil),
        "body": .init(family: "sans", fontSize: 13, lineHeight: 18, fontWeight: 400, letterSpacing: 0, opticalSize: nil),
        "label": .init(family: "sans", fontSize: 12, lineHeight: 16, fontWeight: 500, letterSpacing: 0, opticalSize: nil),
    ]
    public static let spacing: [String: CGFloat] = [
        "space-1": 4,
        "space-2": 8,
        "space-3": 12,
        "space-4": 16,
        "space-6": 24,
        "space-8": 32,
        "row": 28,
        "chip-sample": 64,
        "chip-row": 20,
        "chip-recent": 40,
        "chip-detail": 120,
    ]
    public static let radius: [String: CGFloat] = [
        "radius-chip": 1,
        "radius-step": 3,
        "radius-control": 6,
        "radius-panel": 10,
    ]
    public static func color(_ name: String, _ scheme: ColorScheme) -> Color { colors[name]!.color(scheme) }
}

public struct DesignText: ViewModifier {
    let style: DesignTokens.TypeStyle
    public func body(content: Content) -> some View {
        let font = DesignFonts.font(style)
        let naturalHeight = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        content.font(Font(font)).tracking(style.letterSpacing * style.fontSize)
            .lineSpacing(style.lineHeight - naturalHeight)
            .padding(.vertical, (style.lineHeight - naturalHeight) / 2)
            .monospacedDigit()
    }
}
public extension View {
    func designText(_ name: String) -> some View { modifier(DesignText(style: DesignTokens.type[name]!)) }
    internal func designText(_ style: DesignTokens.TypeStyle) -> some View { modifier(DesignText(style: style)) }
}
