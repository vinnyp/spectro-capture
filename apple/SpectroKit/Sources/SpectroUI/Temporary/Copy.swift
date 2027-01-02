import Foundation
import SpectroCore

public enum Copy {
    public struct Entry: Sendable {
        public let headline: String
        public let body: String
        public let actions: String
    }
    // data-foundation E13
    public static let dfE13 = Entry(
        headline: "Choose where SpectroCapture keeps your colours",
        body: "Everything you scan goes into one file that belongs to you — you can move it, copy it, back it up, and open it in other tools. We suggest ⟨path⟩. A folder that syncs can damage your file while SpectroCapture has it open, so quit before it syncs. And that file goes wherever you put it, so if that folder syncs, a complete copy of your colours goes wherever it syncs to.",
        actions: "Use ⟨path⟩; Choose a different folder")
    // data-foundation E37
    public static let dfE37 = Entry(
        headline: "SpectroCapture can't keep your file there",
        body: "No room: There isn't room at ⟨path⟩. Permission: SpectroCapture isn't allowed to write to ⟨path⟩. Gone: ⟨path⟩ isn't there any more. Name taken: There's already a file with that name at ⟨path⟩, and SpectroCapture hasn't touched it. If it's your collection, open it instead. Other: The file couldn't be created at ⟨path⟩. All variants append: Nothing was created. Choose another place to keep your colours.",
        actions: "Choose a different folder; Try again; (name taken) Open that file")
    // data-foundation E1
    public static let dfE1 = Entry(
        headline: "This file was made by a newer version of SpectroCapture",
        body: "You can look at it, but you can't change it until you update. Your file hasn't been touched. It was written by version ⟨version⟩ and this is version ⟨version⟩.",
        actions: "Check for updates; OK")
    // data-foundation E10
    public static let dfE10 = Entry(
        headline: "Another copy of SpectroCapture has this file",
        body: "Two copies writing to one file would damage it. Close the other one and try again, or open a different file here.",
        actions: "Try again; Open a different file")
    // capture-mode E1
    public static let captureE1 = Entry(
        headline: "You already have a collection called that",
        body: "Collection names have to be different from each other. Capitals and extra spaces don't count as a difference, so \"Copic Sketch\" and \"copic sketch\" are the same name.",
        actions: "Change the name")
    // capture-mode E2
    public static let captureE2 = Entry(
        headline: "Empty: \"There's nothing to scan in this collection yet\" · Finished: \"You're done with ⟨collection⟩\"",
        body: "Empty: \"Import your swatch list from a spreadsheet, or add one swatch at a time.\" · Finished: \"Every swatch here is scanned or set aside for good. Bring in more from a spreadsheet, add one at a time, or scan one again if something needs correcting. ⟨deferred⟩ swatches are set aside — you can look back over them whenever you like.\"",
        actions: "Empty: Import a file; Add a swatch ‹P1› · Finished: Import a file; Add a swatch ‹P1›; Re-scan a swatch ‹P1›; Review the set-aside swatches — only while any swatch is set aside")
    // capture-mode E15
    public static let captureE15 = Entry(
        headline: "Light got in — try again",
        body: "Press the instrument flat against the swatch and scan again. Your samples so far are safe.",
        actions: "Scan again")
    // capture-mode E16
    public static let captureE16 = Entry(
        headline: "The instrument is too hot or too cold",
        body: "Give it a moment to settle, then scan again. Your samples so far are safe.",
        actions: "Scan again")
    // capture-mode E24
    public static let captureE24 = Entry(
        headline: "That's the lot — ⟨captured⟩ swatches in ⟨elapsed⟩",
        body: "That's ⟨rate⟩ an hour. ⟨deferred⟩ swatches are set aside for good — still there, still marked, and you can scan any of them again whenever you like. Everything else is in your collection. *(Not copy: everything after the first sentence shows only when at least one swatch is set aside (F82); the headline’s ⟨captured⟩ deliberately counts the collection’s captured rows; ⟨elapsed⟩ is the chain’s time, and ⟨rate⟩ divides only that chain’s captured rows by that time (R7.15/F66/F69), not the headline count. Placement follows F20/OQ 8.)*",
        actions: "Done")
    // capture-mode E25
    public static let captureE25 = Entry(
        headline: "Pick up where you left off",
        body: "⟨captured⟩ scanned, ⟨deferred⟩ set aside, ⟨pending⟩ to go. Everything the app confirmed is safe. Then, where the session opens at a row: \"You'll start again at ⟨code⟩.\" · Where it opens into the set-aside list: \"You'll start again in the swatches you set aside.\"",
        actions: "Resume capture; End that session")
    // capture-mode E35
    public static let captureE35 = Entry(
        headline: "Demo Device — readings are generated, not measured",
        body: "Everything works as it does with a real instrument, apart from a short list of hardware-only differences, and every reading is permanently marked as simulated.",
        actions: "None (always visible)")
    // capture-mode E42
    public static func samplesLetGo(_ count: UInt8, code: String) -> String {
        "\(count) \(count == 1 ? "sample" : "samples") on \(code) let go"
    }
    // capture-mode E45
    public static let captureE45 = Entry(
        headline: "The reading drifted — try again",
        body: "The instrument reported drift for this reading. Your samples so far are safe; scan this swatch again.",
        actions: "Scan again")
    // device-management E19
    public static let deviceE19 = Entry(
        headline: "Battery too low to start",
        body: "Charge the device or connect power, then check again.",
        actions: "Check again")
    // device-management E20
    public static let deviceE20 = Entry(
        headline: "Not enough disk space to record scans",
        body: "There isn't enough free space to save scans safely. Free some space on the drive holding your collection, then check again.",
        actions: "Check again")
    // device-management E21
    public static let deviceE21 = Entry(
        headline: "Due: \"Calibration needed before you start\"; unknown advisory: \"Calibration status unavailable\"",
        body: "Due: \"Your device is due for calibration to keep measurements accurate. Run the guided calibration with the tile, then start your session.\" Unknown advisory: \"The device hasn’t reported its calibration status. You can calibrate now, or start scanning if the other readiness checks pass.\"",
        actions: "Calibrate now")
    // device-management E35
    public static let deviceE35 = Entry(
        headline: "Choose a device to start",
        body: "Pick your instrument, or the Demo Device to try the app without one.",
        actions: "Choose a device")
    // Capture §12; Device R6.1 (these labels live in the PRDs).
    public static let start = "Start capture session"
    public static let scan = "Scan"
    public static let saveAndContinue = "Save and continue"
    public static let retake = "Re-take"
    public static func retakeSample(_ place: Int) -> String { "Re-take sample \(place)" }
    public static let demoName = "Demo Device (simulated — no instrument)"
    public static let demoHelper = "For trying the app and for contributors. Readings are generated, not measured."
    public static let resume = "Resume capture"
    public static let chooseFolder = "Choose a different folder"
    public static let tryAgain = "Try again"
    public static let openThatFile = "Open that file"

    public static func creation(_ reason: FileReason, path: String) -> String {
        let first: String
        switch reason {
        case .noRoom: first = "There isn't room at \(path)."
        case .noPermission: first = "SpectroCapture isn't allowed to write to \(path)."
        case .missing, .placeGone: first = "\(path) isn't there any more."
        case .nameTaken: first = "There's already a file with that name at \(path), and SpectroCapture hasn't touched it. If it's your collection, open it instead."
        default: first = "The file couldn't be created at \(path)."
        }
        return first + " Nothing was created. Choose another place to keep your colours."
    }
    // Device E21 (variant markers are metadata, never displayed).
    public static let calibrationDue = Entry(
        headline: "Calibration needed before you start",
        body: "Your device is due for calibration to keep measurements accurate. Run the guided calibration with the tile, then start your session.",
        actions: "Calibrate now")
    public static let calibrationUnknown = Entry(
        headline: "Calibration status unavailable",
        body: "The device hasn’t reported its calibration status. You can calibrate now, or start scanning if the other readiness checks pass.",
        actions: "Calibrate now")
    // Capture E2, empty variant.
    public static let emptyHeadline = "There's nothing to scan in this collection yet"
    // Capture E2, finished variant.
    public static func finishedHeadline(_ collection: String) -> String { "You're done with \(collection)" }
    // DF E10; Device E19/E20; Capture E24.
    public static let openDifferentFile = "Open a different file"
    public static let checkAgain = "Check again"
    public static let done = "Done"
    // DF E13
    public static func usePath(_ path: String) -> String { "Use \(path)" }
    // Capture E25; zero-count clauses are omitted (the copy's Placeholders rule).
    public static func resumeBody(captured: Int64, setAside: Int, pending: Int, code: String?) -> String {
        var counts: [String] = []
        if captured > 0 { counts.append("\(captured) scanned") }
        if setAside > 0 { counts.append("\(setAside) set aside") }
        if pending > 0 { counts.append("\(pending) to go") }
        var body = counts.isEmpty ? "" : counts.joined(separator: ", ") + ". "
        body += "Everything the app confirmed is safe."
        if let code { body += " You'll start again at \(code)." }
        return body
    }
    // Capture E24; collection count and chain rate deliberately differ.
    public static func completionBody(chainCaptured: Int64, elapsedMs: Int64, setAside: Int) -> String {
        let rate = elapsedMs > 0 ? Int64((Double(chainCaptured) * 3_600_000 / Double(elapsedMs)).rounded()) : 0
        var sentences = rate > 0 ? ["That's \(rate) an hour."] : []
        if setAside > 0 {
            sentences.append((setAside == 1
                ? "1 swatch is set aside for good — still there, still marked, and you can scan it again whenever you like."
                : "\(setAside) swatches are set aside for good — still there, still marked, and you can scan any of them again whenever you like.")
                + " Everything else is in your collection.")
        }
        return sentences.joined(separator: " ")
    }
    public static let paused = "Paused"
    public static let resumeScanning = "Resume"
    public static let endHeadline = "Stop here for now?"
    public static let endSession = "End session"
    public static let reviewSetAside = "Review the set-aside swatches"
    public static let keepScanning = "Keep scanning"
    public static func completionHeadline(captured: Int64, elapsed: String) -> String {
        let template = captured == 1 ? captureE24.headline.replacingOccurrences(of: "swatches", with: "swatch") : captureE24.headline
        return fill(template, ["captured": String(captured), "elapsed": elapsed])
    }
    public static func flagUnchanged(_ code: String, reason: FlagUnchangedReason) -> Entry {
        switch reason {
        case .alreadySetAside: Entry(headline: "\(code) is already set aside", body: "The swatch you just left is waiting for you at the end. There's nothing here to flag.", actions: "")
        case .stillWaiting: Entry(headline: "\(code) is still waiting in the queue", body: "You'll come back to it when the queue comes round. There's nothing here to flag.", actions: "")
        }
    }
    public static func discarded(_ count: UInt8, code: String, setAside: Bool) -> Entry {
        Entry(headline: samplesLetGo(count, code: code), body: setAside
            ? "\(code) hadn't been saved. It goes back to its first sample and is back in the set-aside swatches."
            : "\(code) hadn't been saved. It goes back to its first sample and is still waiting in the queue.", actions: "")
    }
    private static func tallies(captured: Int64, deferred: Int, pending: Int) -> String {
        var parts: [String] = []
        if captured > 0 { parts.append("\(captured) scanned") }
        if deferred > 0 { parts.append("\(deferred) set aside") }
        if pending > 0 { parts.append("\(pending) to go") }
        return parts.isEmpty ? "" : parts.joined(separator: ", ") + ". "
    }
    public static func pausedBody(captured: Int64, deferred: Int, pending: Int, code: String?, dropped: UInt8) -> String {
        var body = tallies(captured: captured, deferred: deferred, pending: pending) + "The trigger is off while you're paused."
        if let code { body += " Resuming starts \(code) again from its first sample." }
        if dropped > 0 { body += dropped == 1 ? " The 1 sample you'd taken on it was let go." : " The \(dropped) samples you'd taken on it were let go." }
        return body
    }
    public static func endBody(dropped: UInt8, code: String?, deferred: Int, next: String?) -> String {
        var body = "What you've saved stays saved. Anything set aside stays set aside, and anything you haven't reached stays waiting. A swatch you haven't saved yet starts over next time."
        if dropped > 0, let code {
            body += dropped == 1
                ? " The 1 sample you'd taken on \(code) will be let go when you stop, or if you go to the set-aside swatches now."
                : " The \(dropped) samples you'd taken on \(code) will be let go when you stop, or if you go to the set-aside swatches now."
        }
        if deferred > 0 {
            body += deferred == 1 ? " 1 swatch is set aside — deal with it now, another day, or just look back over it whenever you like." : " \(deferred) swatches are set aside — deal with them now, another day, or just look back over them whenever you like."
        }
        body += next.map { " Your next session picks up at \($0)." } ?? " Your next session opens straight into the swatches you set aside."
        return body
    }
    public static func fill(_ text: String, _ values: [String: String]) -> String {
        values.reduce(text) { $0.replacingOccurrences(of: "⟨\($1.key)⟩", with: $1.value) }
    }
}
