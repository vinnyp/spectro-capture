import Foundation
import Observation
import SpectroCore

public enum CaptureState: Equatable, Sendable {
    case choosingPlace, opening, refused(FileReason), creationRefused(FileReason)
    case ready, blocked, capturing(Activity), halted, finished, quitting, fatal
    public var isCapturing: Bool { if case .capturing = self { true } else { false } }
    public enum Activity: Equatable, Sendable { case waiting, scanning, review, saving }
}

public enum CaptureDeviceState: Equatable, Sendable { case none, connecting, connected }

public struct CaptureShortcut: Equatable, Sendable {
    public let key: String
    public let requiresCaptureFocus: Bool
}

public struct CaptureNotice: Equatable, Sendable {
    public let id: String
    public let headline: String
    public let body: String
    public let actions: [String]
}

@MainActor @Observable public final class CaptureRow: Identifiable {
    public let id: Int64
    public let code: String
    public let name: String?
    public private(set) var settled: Bool
    public private(set) var state: ItemState
    public private(set) var color: RowColor?
    public private(set) var spread: Double?
    // Slice 1 acquires only Demo Device values; loaded files share that restriction.
    public var simulated: Bool { color != nil }
    init(_ row: LoadedRow) {
        id = row.id; code = row.code; name = row.name; state = row.state; color = row.color; settled = row.settled
    }
    func saved(color: RowColor, spread: Double?) {
        self.color = color; self.spread = spread; state = .captured; settled = false
    }
    func setAside(settled: Bool) { state = .setAside; color = nil; spread = nil; self.settled = settled }
    public var lab: LabD50? { color.map { LabD50(l: $0.l, a: $0.a, b: $0.b) } }
    public func marks(display: DisplayGamut?) -> Set<SpecimenMark> {
        colorMarks(color, simulated: simulated, display: display)
    }
}

public func colorMarks(_ color: RowColor?, simulated: Bool, display: DisplayGamut?) -> Set<SpecimenMark> {
    guard let color else { return [.no_value] }
    var marks: Set<SpecimenMark> = simulated ? [.simulated] : []
    if color.outsideSrgb { marks.insert(.outside_srgb) }
    let gamut = display.map {
        SpectroCore.DisplayGamut(redX: $0.red.x, redY: $0.red.y, greenX: $0.green.x,
            greenY: $0.green.y, blueX: $0.blue.x, blueY: $0.blue.y,
            whiteX: $0.white.x, whiteY: $0.white.y)
    }
    if (try? cannotShow(xyz: color.xyz, display: gamut)) != false { marks.insert(.cannot_show) }
    return marks
}

public struct CaptureActionResult: Sendable {
    public let action: CaptureCommand?
    public let ignored: Bool
    public let reason: String?
    public let currentRow: Int64?
    public let rejection: Rejection?
    public var control: String?
    public var input = "pointer"
    public var pressedAt = ContinuousClock.now
    public var recordedAt = Date()
    public var waiting = true
    public var surface = "capture"
    public var step: Int?
}

public struct CaptureMove: Sendable {
    public let action: String
    public let target: Int64?
    public let time: ContinuousClock.Instant
    public let surface: String
}
