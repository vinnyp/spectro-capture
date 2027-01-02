import Foundation
import SpectroCore

// Slice 6 and slice 10 replace this wording with the complete recovery flows.
public enum TemporaryCopy {
    public static let lockout = "Wait a moment before pressing again."
    public static let showCollection = "Show the collection"
    public static let backToScanning = "Back to scanning"
    public static let setAsideSwatches = "Set-aside swatches"
    public static let leaveReview = "Leave the set-aside swatches"
    public static let answerFirst = "Answer the question on screen first."
    public static let unavailable = "That action isn't available here."
    public static let captureFocusRequired = "Choose the scanning area to use capture shortcuts."
    public static let resumed = "Scanning resumed."
    public static let review = "Review the set-aside swatches."
    public static let ended = "Session ended"
    public static let skip = "Skip"
    public static let flag = "Flag"
    public static let pause = "Pause"
    public static func cause(_ cause: SetAsideCause) -> String {
        switch cause {
        case .skippedMidSet: "Skipped mid-set"
        case .flaggedDamaged: "Flagged as missing or damaged"
        case .flaggedAfterCapture: "Flagged after capture"
        }
    }
    public static func endedSummary(captured: Int64, setAside: Int, pending: Int, elapsed: String) -> String {
        "\(captured) scanned, \(setAside) set aside, \(pending) waiting. Time scanning: \(elapsed). What you've saved stays saved."
    }
    public static func leaveOne(_ code: String) -> CaptureNotice {
        CaptureNotice(id: "Capture.E27", headline: "Leave \(code) set aside?",
            body: "It stays in your collection, marked, with everything already kept on it. The app won't send you back to it and it won't hold up finishing — you can scan it again whenever you like, from your collection or from the set-aside swatches.", actions: ["Leave it set aside", "Try again"])
    }
    public static func leaveAll(_ count: Int, dropped: UInt8, code: String?) -> CaptureNotice {
        var body = count == 1 ? "It stays in your collection and in this list, marked, with everything already kept on it." : "They stay in your collection and in this list, marked, with everything already kept on them."
        if dropped > 0, let code {
            body += dropped == 1
                ? " The 1 sample you'd just taken on \(code) is let go; it goes back to its first sample."
                : " The \(dropped) samples you'd just taken on \(code) are let go; it goes back to its first sample."
        }
        body += " That settles everything still outstanding — there's nothing here waiting on you any more — and where that was the last thing waiting in the session you're capturing in, it finishes it. If that finishes a run you'd left part-way, you'll see its summary on your collection."
        return CaptureNotice(id: "Capture.E39", headline: count == 1 ? "Leave the remaining 1 swatch set aside?" : "Leave the remaining \(count) swatches set aside?", body: body, actions: ["Leave them all set aside", "Go back"])
    }
    public static let fatal = "SpectroCapture must be reopened before you can continue."
    public static let opening = "Opening your file"
    public static let saving = "Saving"
    public static let waiting = "Waiting for the next scan"
    public static let scanning = "Scanning"
    public static let authorizationBlocked = "Authorization is blocking capture. Check again before starting."
    public static let mutedAudio = "Sound output is muted. Turn up the volume to hear capture cues."
    public static let batteryLow = "The device's battery is getting low."
    public static let storageLow = "Disk space is getting low on the drive holding your collection."
    public static func rejected(_ reason: Rejection) -> String {
        switch reason {
        case .paused: "The trigger is off while you're paused. Resume to scan."
        case .scanInFlight: "Wait for this scan to finish."
        case .saving: "Wait for this swatch to save."
        case .setWaiting: "Check the samples, then save and continue."
        case .nothingToSave: "Take every sample before saving."
        default: "That can't be done right now."
        }
    }
    public static let stopped = "Capture paused."
    // Names VoiceOver reads for areas that have no visible title.
    public static let captureArea = "Current swatch"
    public static let swatchTable = "Swatches"
    public static let colorColumn = "Colour"
    public static let noCollection = "This file has no collections yet"
    public static let quitting = "Quitting"
    public static let quitWaiting = "Waiting for the save before quitting."
    public static let disconnected = "The device disconnected. Reopen SpectroCapture to continue."
    public static let notResponding = "The device isn't responding. Reopen SpectroCapture to continue."
    public static let fileMoved = "Your file was moved or is no longer available. Put it back and reopen SpectroCapture. No replacement was created."
    public static let fileChanged = "Your file changed while it was open. Reopen SpectroCapture before continuing."
    public static let invalidMeasurement = "The reading could not be used. Reopen SpectroCapture to continue."
    public static let deviceFailed = "The device reported a problem. Reopen SpectroCapture to continue."
    public static let notSaved = "The last reading was not saved."
    public static let unknown = "SpectroCapture cannot tell whether the last reading was saved."
    public static let inTheMovedFile = "The last reading was saved in the moved file."
    public static func samplesReady(_ accepted: UInt8, _ needed: UInt8) -> String {
        "Sample \(accepted) of \(needed). Check the samples, then save and continue."
    }
    public static func sampleRemoved(_ place: UInt8) -> String { "Sample \(place) removed. Scan it again." }
    public static func sample(_ accepted: UInt8, _ needed: UInt8) -> String { "Sample \(accepted) of \(needed)." }
    public static func saved(_ code: String, next: String?) -> String {
        next.map { "\(code) saved. Next, \($0)." } ?? "\(code) saved."
    }
    public static func file(_ reason: FileReason) -> String {
        switch reason {
        case .missing, .placeGone: fileMoved
        case .notOurs: "This file isn't a SpectroCapture file. Choose a different file."
        case .damaged: "SpectroCapture could not read this file. Choose a different file."
        case .noPermission: "SpectroCapture isn't allowed to open this file. Check its permissions and try again."
        case .noRoom: "There isn't enough disk space to open this file. Free some space and try again."
        case .lockUnavailable: "SpectroCapture could not secure ownership of this file. Try again."
        case .logFromAnotherFile: "This file has a log from another file. SpectroCapture has refused to open it."
        case .nameTaken: "There's already a file with that name. Open it or choose a different file."
        case .busy: "A file operation is already in progress. Wait and try again."
        case .other: "SpectroCapture could not open this file. Try again or choose a different file."
        case .secondCopyRunning: Copy.dfE10.body
        case .newerFormat: "This version cannot open that file. Your file hasn't been touched."
        }
    }
    public static func save(_ cause: SaveCause, outcome: SaveOutcome) -> String {
        let fact: String
        switch outcome {
        case .notSaved: fact = notSaved
        case .unknown: fact = unknown
        case .inTheMovedFile: fact = inTheMovedFile
        }
        let reason: String
        switch cause {
        case .locked: reason = "Another app is using your file."
        case .noRoom: reason = "The disk is full."
        case .noPermission: reason = "SpectroCapture isn't allowed to write to your file."
        case .io: reason = "The file could not be written."
        case .fileMoved: reason = "Your file was moved or is no longer available. Put it back."
        case .other: reason = "The save failed for an unknown reason."
        }
        return reason + " " + fact + " Reopen SpectroCapture before continuing."
    }
    public static func collection(_ reason: CollectionReason) -> String {
        switch reason {
        case .needsReopen: fatal
        case .noFile: "Open your file before choosing a collection."
        case .duplicateName: Copy.captureE1.headline
        case .duplicateCode: "Two swatches have the same code. Use different codes."
        case .invalid: "The collection could not be created with those details."
        case .notFound: "That collection could not be found."
        case .busy: "A collection operation is already in progress."
        case .fileMoved: fileMoved
        case .other: "The collection operation failed."
        }
    }
    public static func capture(_ reason: CaptureReason) -> String {
        switch reason {
        case .needsReopen: fatal
        case .noFile: "Open your file before starting capture."
        case .notConnected: Copy.deviceE35.body
        case .serialUnknown: "The device hasn't reported its serial number."
        case .alreadyStarted: "A capture session is already running."
        case .preflightBlocked: "A readiness check is blocking capture."
        case .nothingToCapture: Copy.emptyHeadline
        case .sessionDeviceDiffers: "This session belongs to a different device."
        case .activeSessionElsewhere: "Another collection has a capture session."
        case .quitting: quitWaiting
        case .fileMoved: fileMoved
        case .locked: "Another app is using your file."
        case .noRoom: Copy.deviceE20.headline
        case .noPermission: "SpectroCapture isn't allowed to write to your file."
        case .store: "Capture could not start because the file operation failed."
        case .nonSpectralUnsupported: "This build cannot capture readings without spectral data."
        case .rawPayloadUnsupported: "This build cannot keep that instrument's archived data."
        case .invalidMeasurement: invalidMeasurement
        }
    }
}
