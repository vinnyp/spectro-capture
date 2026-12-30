import CoreText
import CoreFoundation
import Foundation

/// Call register() during launch, before constructing the first window.
/// Swift's static initialization guarantees one registration per process.
public enum DesignFonts {
    private static let registration: Void = {
        for name in ["Newsreader", "InstrumentSans"] {
            let url = Bundle.module.url(forResource: name, withExtension: "ttf", subdirectory: "Resources/Fonts")!
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()
    public static func register() { _ = registration }

    public static func font(_ name: String) -> CTFont {
        let style = DesignTokens.type[name]!
        return font(style)
    }

    static func font(_ style: DesignTokens.TypeStyle) -> CTFont {
        register()
        let family = style.family == "serif" ? "Newsreader" : "Instrument Sans"
        // OpenType axis tags: wght and opsz. Explicit opsz prevents the 96pt
        // scan code selecting Newsreader's thin display cut.
        var variations: [Int: Double] = [0x77676874: style.fontWeight]
        if let optical = style.opticalSize { variations[0x6f70737a] = optical }
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: variations,
        ] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, style.fontSize, nil)
    }
}
