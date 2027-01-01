import Testing
import Foundation
import CoreText
import CoreFoundation
import CoreGraphics
import AppKit
import SwiftUI
@testable import SpectroUI

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@Test func approvedTokensMatch() throws {
    let data = try Data(contentsOf: root.appendingPathComponent("docs/design/tokens.json"))
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let color = try #require(json["color"] as? [String: Any])
    let colors = try #require(color["tokens"] as? [[String: Any]])
    #expect(DesignTokens.colors.count == colors.count)
    for token in colors {
        let name = try #require(token["name"] as? String)
        let values = try #require(token["value"] as? [String: String])
        #expect(DesignTokens.colors[name]?.light == values["light"])
        #expect(DesignTokens.colors[name]?.dark == values["dark"])
    }
    for category in ["spacing", "radius"] {
        let group = try #require(json[category] as? [String: Any])
        let tokens = try #require(group["tokens"] as? [[String: String]])
        let actual = category == "spacing" ? DesignTokens.spacing : DesignTokens.radius
        #expect(actual.count == tokens.count)
        for token in tokens {
            let value = try #require(token["value"])
            let name = try #require(token["name"])
            let expected = try #require(Double(value.dropLast(2)))
            #expect(actual[name] == CGFloat(expected))
        }
    }
    let type = try #require(json["type"] as? [String: Any])
    let groups = try #require(type["groups"] as? [[String: Any]])
    var count = 0
    for group in groups {
        for token in try #require(group["styles"] as? [[String: Any]]) {
            count += 1
            let name = try #require(token["name"] as? String)
            let actual = try #require(DesignTokens.type[name])
            #expect(actual.family == (token["family"] as? String ?? group["family"] as? String))
            #expect(actual.fontWeight == token["fontWeight"] as? Double)
            #expect(actual.fontSize == Double(try #require(token["fontSize"] as? String).dropLast(2)))
            #expect(actual.lineHeight == Double(try #require(token["lineHeight"] as? String).dropLast(2)))
            #expect(actual.letterSpacing == Double((token["letterSpacing"] as? String ?? "0em").dropLast(2)))
            #expect(actual.opticalSize == token["opticalSize"] as? Double)
        }
    }
    #expect(count == DesignTokens.type.count)
}

@Test func fontsLoadWithApprovedAxesAndUnmodifiedResources() throws {
    DesignFonts.register()
    let code = DesignFonts.font("scan-code")
    #expect(CTFontCopyFamilyName(code) as String == "Newsreader")
    #expect(CTFontCopyFamilyName(DesignFonts.font("body")) as String == "Instrument Sans")
    let axes = try #require(CTFontCopyVariation(code) as? [NSNumber: NSNumber])
    #expect(axes[NSNumber(value: 0x77676874)]?.doubleValue == 600)
    #expect(axes[NSNumber(value: 0x6f70737a)]?.doubleValue == 16)
    #expect(CTFontGetSize(code) == 96)
    for name in ["Newsreader.ttf", "InstrumentSans.ttf", "OFL-Newsreader.txt", "OFL-InstrumentSans.txt"] {
        let source = try Data(contentsOf: root.appendingPathComponent("docs/design/fonts/\(name)"))
        let copied = try Data(contentsOf: root.appendingPathComponent("apple/SpectroKit/Sources/SpectroUI/Resources/Fonts/\(name)"))
        #expect(source == copied)
    }
}

@MainActor private func raster<V: View>(_ view: V, width: Int, height: Int, gray: Bool = false) throws -> [UInt8] {
    let renderer = ImageRenderer(content: view.frame(width: CGFloat(width), height: CGFloat(height)))
    renderer.scale = 1
    let space = gray ? CGColorSpaceCreateDeviceGray() : try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let channels = gray ? 1 : 4
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: width * channels, space: space,
                                       bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    renderer.render { _, render in render(context) }
    return Array(UnsafeBufferPointer(start: try #require(context.data).assumingMemoryBound(to: UInt8.self), count: width * height * channels))
}

@Test @MainActor func marksMatchCopyAndRemainDistinctInGrayscale() throws {
    let copy = try String(contentsOf: root.appendingPathComponent("docs/product/collection-mode/prd-collection-mode-copy.md"), encoding: .utf8)
    var rasters = Set<[UInt8]>()
    #expect(SpecimenMark.allCases.count == 15)
    for mark in SpecimenMark.allCases {
        if !mark.isRowState {
            let row = try #require(copy.components(separatedBy: "\n").first { line in
                line.lowercased().hasPrefix("| \(mark.rawValue) |")
            })
            let cells = row.split(separator: "|", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
            #expect(mark.label == cells[2])
            #expect(mark.voiceOverName == cells[4])
        }
        let pixels = try raster(MarkIcon(mark).environment(\.colorScheme, .light), width: 16, height: 16, gray: true)
        #expect(pixels.contains { $0 < 200 })
        #expect(rasters.insert(pixels).inserted, "Duplicate grayscale geometry: \(mark)")
    }
}

@Test @MainActor func labChipPixelsAreCorrectAndUniform() throws {
    // Independent CIE Lab inverse, Bradford D50→D65, XYZ→linear sRGB,
    // then IEC sRGB transfer. Matrices: CSS Color 4 sample conversion code,
    // https://www.w3.org/TR/css-color-4/#color-conversion-code
    // No production helper or CoreGraphics conversion computes the oracle.
    func expectedRGB(_ lab: LabD50) -> [Int] {
        let fy = (lab.l+16)/116
        func inverse(_ f: Double) -> Double {
            f > 6.0/29 ? f*f*f : (f-4.0/29)*108.0/841
        }
        let xyz = [0.9642*inverse(fy+lab.a/500), inverse(fy), 0.8249*inverse(fy-lab.b/200)]
        func multiply(_ m: [[Double]], _ v: [Double]) -> [Double] {
            m.map { row in zip(row,v).reduce(0.0) { $0 + $1.0*$1.1 } }
        }
        let d65 = multiply([
            [0.9555766,-0.0230393,0.0631636],
            [-0.0282895,1.0099416,0.0210077],
            [0.0122982,-0.0204830,1.3299098],
        ],xyz)
        let linear = multiply([
            [3.2404542,-1.5371385,-0.4985314],
            [-0.9692660,1.8760108,0.0415560],
            [0.0556434,-0.2040259,1.0572252],
        ],d65)
        return linear.map {
            let encoded = $0 <= 0.0031308 ? 12.92*$0 : 1.055*pow($0,1/2.4)-0.055
            return Int((min(1,max(0,encoded))*255).rounded())
        }
    }
    let neutral = LabD50(l: 50, a: 0, b: 0)
    // The neutral calculation reduces to ((50+16)/116)^3 and encodes as 119.
    #expect(expectedRGB(neutral) == [119,119,119])
    // Chromatic and near-black samples catch lost a/b, sign, white-point,
    // transfer-curve and accidental stored-sRGB/intermediate substitutions.
    for lab in [neutral, LabD50(l: 50,a: 20,b: -30), LabD50(l: 2,a: 0,b: 0)] {
        let expected = expectedRGB(lab)
        let pixels = try raster(ColorChip(value: lab, size: .recent).environment(\.colorScheme, .light), width: 48, height: 48)
        var colors = Set<[UInt8]>()
        for y in 8..<40 {
            for x in 8..<40 {
                let offset = (y*48+x)*4
                colors.insert(Array(pixels[offset..<offset+3]))
            }
        }
        #expect(colors.count == 1)
        let actual = try #require(colors.first)
        for (channel, value) in zip(actual, expected) { #expect(abs(Int(channel)-value) <= 1, "Lab \(lab): rendered \(actual), expected \(expected)") }
    }
}

@Test @MainActor func chipInAWindowKeepsColorsOutsideSRGB() throws {
    let lab = LabD50(l: 55, a: 84, b: 66)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 48, height: 48), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: ColorChip(value: lab, size: .recent))
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.close() }
    let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
    func components(_ color: CGColor) -> [Double]? {
        color.converted(to: p3, intent: .relativeColorimetric, options: nil)?.components?.map { Double($0) }
    }
    let expected = try #require(components(lab.cgColor))
    func fills(_ layer: CALayer) -> [CGColor] {
        (layer.backgroundColor.map { [$0] } ?? []) + ((layer as? CAShapeLayer)?.fillColor.map { [$0] } ?? []) + (layer.sublayers ?? []).flatMap(fills)
    }
    var found: [CGColor] = []
    for _ in 0..<40 where !found.contains(where: { components($0).map { zip($0, expected).allSatisfy { abs($0 - $1) < 0.004 } } ?? false }) {
        host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        found = host.layer.map(fills) ?? []
    }
    // If the color had been limited to sRGB, red would be 234 here and not 239.
    #expect(found.contains { components($0).map { zip($0, expected).allSatisfy { abs($0 - $1) < 0.004 } } ?? false },
            "layer colors: \(found)")
}

@Test func nativeDisplayPrimaries() throws {
    #expect(DisplayGamut(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) == nil)
    #expect(DisplayGamut(colorSpace: nil) == nil)
    // Published chromaticities:
    // https://www.w3.org/TR/css-color-4/#predefined-display-p3
    // https://www.adobe.com/digitalimag/pdfs/AdobeRGB1998.pdf §4.3.1
    // 0.0005 xy allows ICC s15Fixed16 colorant/chad quantization and rounded
    // published primaries; it is far below the D50 adaptation error (~0.02).
    for (name, expected) in [
        (CGColorSpace.displayP3, [0.680,0.320,0.265,0.690,0.150,0.060,0.3127,0.3290]),
        (CGColorSpace.adobeRGB1998, [0.640,0.330,0.210,0.710,0.150,0.060,0.3127,0.3290]),
    ] {
        let gamut = try #require(DisplayGamut(colorSpace: CGColorSpace(name: name)))
        let actual = [gamut.red.x,gamut.red.y,gamut.green.x,gamut.green.y,gamut.blue.x,gamut.blue.y,gamut.white.x,gamut.white.y]
        for (a,e) in zip(actual, expected) { #expect(abs(a-e) < 0.0005) }
    }
}

@MainActor private final class FakeDisplay: DisplayScreen {
    var displayColorSpace: CGColorSpace?
    init(_ name: CFString) { displayColorSpace = CGColorSpace(name: name) }
}
@Test @MainActor func observerFollowsInjectedDisplayAndProfileNotifications() throws {
    let screen = FakeDisplay(CGColorSpace.sRGB)
    let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let observer = DisplayGamutObserver(window: window, screen: { screen })
    #expect(observer.gamut == nil)
    screen.displayColorSpace = CGColorSpace(name: CGColorSpace.displayP3)
    NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
    #expect(observer.gamut != nil)
    let old = observer.revision
    screen.displayColorSpace = CGColorSpace(name: CGColorSpace.adobeRGB1998)
    NotificationCenter.default.post(name: NSWindow.didChangeScreenProfileNotification, object: window)
    #expect(observer.revision == old + 1)
    #expect(abs(try #require(observer.gamut).green.x - 0.21) < 0.0005)
    screen.displayColorSpace = nil
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    #expect(observer.gamut == nil)
}

#if DEBUG
@Test @MainActor func renderPreviewGalleryWhenRequested() throws {
    guard let directory = ProcessInfo.processInfo.environment["GALLERY_DIR"] else { return }
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
        let renderer = ImageRenderer(content: PreviewGallery().environment(\.colorScheme, scheme))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        // Encode explicit sRGB PNGs so viewers without Display P3 profile
        // handling can still compare the approved token colours correctly.
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height,
                                            bitsPerComponent: 8, bytesPerRow: image.width*4,
                                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setRenderingIntent(.relativeColorimetric)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let output = try #require(context.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: output).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("gallery-\(name).png"))
    }
}
#endif

@MainActor @Test func sampleCounterLeavesMiddlePlaceEmptyAndScansItsFirstHalf() throws {
    for theme in [ColorScheme.light, .dark] {
        let waiting = try raster(SampleCounter(filled: [true, false, true])
            .frame(width: 400, height: 24, alignment: .leading).environment(\.colorScheme, theme), width: 400, height: 24)
        let scanning = try raster(SampleCounter(filled: [true, false, true], activity: .scanning)
            .frame(width: 400, height: 24, alignment: .leading).environment(\.colorScheme, theme), width: 400, height: 24)
        func pixel(_ bytes: [UInt8], _ x: Int) -> [UInt8] { Array(bytes[(12 * 400 + x) * 4..<(12 * 400 + x) * 4 + 3]) }
        #expect(pixel(waiting, 19) == pixel(waiting, 103))
        #expect(pixel(waiting, 19) != pixel(waiting, 50))
        #expect(pixel(scanning, 19) == pixel(scanning, 50))
        #expect(pixel(scanning, 19) != pixel(scanning, 70))
    }
}
