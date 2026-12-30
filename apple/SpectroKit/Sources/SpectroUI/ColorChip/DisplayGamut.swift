import AppKit
import CoreGraphics
import CoreFoundation
import Foundation
import Observation

public struct DisplayGamut: Sendable, Equatable {
    public struct XY: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }
    public let red: XY
    public let green: XY
    public let blue: XY
    public let white: XY

    /// ICC matrix profiles store colorants adapted to D50. The inverse chad
    /// matrix recovers the display's native colorants and native white.
    public init?(colorSpace: CGColorSpace?) {
        guard let colorSpace, colorSpace.model == .rgb,
              colorSpace.name != CGColorSpace.sRGB,
              let profile = colorSpace.copyICCData() else { return nil }
        let bytes = [UInt8](profile as Data)
        func u32(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= bytes.count else { return nil }
            return bytes[offset..<offset+4].reduce(0) { ($0 << 8) | UInt32($1) }
        }
        func fixed(_ offset: Int) -> Double? { u32(offset).map { Double(Int32(bitPattern: $0)) / 65536 } }
        guard let count = u32(128), count < 4096 else { return nil }
        func tag(_ signature: UInt32) -> Int? {
            for i in 0..<Int(count) {
                let entry = 132 + i * 12
                if u32(entry) == signature, let offset = u32(entry + 4), let size = u32(entry + 8),
                   UInt64(offset) + UInt64(size) <= bytes.count { return Int(offset) }
            }
            return nil
        }
        func xyz(_ signature: UInt32) -> [Double]? {
            guard let offset = tag(signature), u32(offset) == 0x58595a20,
                  let x = fixed(offset+8), let y = fixed(offset+12), let z = fixed(offset+16) else { return nil }
            return [x,y,z]
        }
        guard let r = xyz(0x7258595a), let g = xyz(0x6758595a), let b = xyz(0x6258595a) else { return nil }
        let m: [Double]
        if let chad = tag(0x63686164), u32(chad) == 0x73663332 {
            m = (0..<9).compactMap { fixed(chad+8+$0*4) }
        } else {
            // ICC v2 matrix profiles can provide the native media white in
            // wtpt, while their colorants remain in the D50 PCS. Adobe RGB's
            // built-in profile uses this form. Reconstruct Bradford chad.
            guard bytes[8] == 2, let white = xyz(0x77747074),
                  abs(white[0]-0.9642) + abs(white[2]-0.8249) > 0.001,
                  white.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
            let bradford = [0.8951,0.2664,-0.1614,-0.7502,1.7135,0.0367,0.0389,-0.0685,1.0296]
            let inverseBradford = [0.9869929,-0.1470543,0.1599627,0.4323053,0.5183603,0.0492912,-0.0085287,0.0400428,0.9684867]
            func cone(_ v: [Double]) -> [Double] {
                (0..<3).map { row in (0..<3).reduce(0.0) { $0 + bradford[row*3+$1]*v[$1] } }
            }
            let source = cone(white), target = cone([0.9642,1,0.8249])
            guard source.allSatisfy({ abs($0)>1e-10 }) else { return nil }
            m = (0..<9).map { index in
                let row = index/3, column = index%3
                return (0..<3).reduce(0.0) { $0 + inverseBradford[row*3+$1] * target[$1]/source[$1] * bradford[$1*3+column] }
            }
        }
        guard m.count == 9 else { return nil }
        let a=m[0], c=m[1], d=m[2], e=m[3], f=m[4], g0=m[5], h=m[6], i=m[7], j=m[8]
        let determinant = a*(f*j-g0*i)-c*(e*j-g0*h)+d*(e*i-f*h)
        guard determinant.isFinite, abs(determinant)>1e-10 else { return nil }
        let inverse = [f*j-g0*i, d*i-c*j, c*g0-d*f, g0*h-e*j, a*j-d*h, d*e-a*g0, e*i-f*h, c*h-a*i, a*f-c*e].map { $0/determinant }
        func native(_ v: [Double]) -> XY? {
            let result = (0..<3).map { row in (0..<3).reduce(0.0) { $0 + inverse[row*3+$1]*v[$1] } }
            let sum = result.reduce(0,+)
            guard sum.isFinite, sum > 0 else { return nil }
            let x = result[0]/sum, y = result[1]/sum
            // ICC fixed-point quantization can put a spectral primary just past z=0.
            if x + y > 1, x + y <= 1.0001 {
                let normalizedX = x / (x + y)
                return XY(x: normalizedX, y: 1 - normalizedX)
            }
            return XY(x: x, y: y)
        }
        guard let red = native(r), let green = native(g), let blue = native(b),
              let white = native([0.9642,1,0.8249]) else { return nil }
        // Profiles equivalent to sRGB also use the core's sRGB fallback.
        let actual = [red.x, red.y, green.x, green.y, blue.x, blue.y, white.x, white.y]
        let srgb = [0.64, 0.33, 0.30, 0.60, 0.15, 0.06, 0.3127, 0.3290]
        if zip(actual, srgb).allSatisfy({ abs($0 - $1) < 0.0001 }) { return nil }
        self.red=red; self.green=green; self.blue=blue; self.white=white
    }
}

@MainActor public protocol DisplayScreen {
    var displayColorSpace: CGColorSpace? { get }
}
extension NSScreen: DisplayScreen {
    public var displayColorSpace: CGColorSpace? { colorSpace?.cgColorSpace }
}

/// Own one observer per window. Its provider is injected for headless tests.
@MainActor @Observable public final class DisplayGamutObserver: NSObject {
    public private(set) var gamut: DisplayGamut?
    public private(set) var revision: UInt64 = 0
    @ObservationIgnored private let screen: @MainActor () -> (any DisplayScreen)?
    @ObservationIgnored private weak var window: NSWindow?
    public init(window: NSWindow? = nil, screen: (@MainActor () -> (any DisplayScreen)?)? = nil) {
        self.window = window
        self.screen = screen ?? { [weak window] in window?.screen }
        super.init()
        let center = NotificationCenter.default
        if let window {
            center.addObserver(self, selector: #selector(refresh), name: NSWindow.didChangeScreenNotification, object: window)
            center.addObserver(self, selector: #selector(refresh), name: NSWindow.didChangeScreenProfileNotification, object: window)
        }
        center.addObserver(self, selector: #selector(refresh), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
    }
    @objc public func refresh() {
        gamut = DisplayGamut(colorSpace: screen()?.displayColorSpace)
        revision &+= 1
    }
    deinit { NotificationCenter.default.removeObserver(self) }
}
