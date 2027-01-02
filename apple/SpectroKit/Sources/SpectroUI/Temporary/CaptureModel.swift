import Foundation
import Observation
import SpectroCore
import SystemSeams

@MainActor public protocol CaptureEngineCalling {
    func createFile(path: String, lock: String) throws
    func openFile(path: String, lock: String) throws
    func connect(device: String, initiator: Initiator) throws
    func disconnect() throws
    func startCapture(collection: Int64, facts: ShellFacts) throws
    func command(number: UInt64, command: CaptureCommand) throws
    func loadCollection(id: Int64) throws
    func createCollection(name: String, rows: [NewItem]) throws
    func systemWillSleep() throws
    func prepareToQuit() throws
    func recordInteractions(number: UInt64, entries: [Interaction]) throws
}
extension CaptureEngine: CaptureEngineCalling {}
extension CaptureEngineCalling {
    public func recordInteractions(number: UInt64, entries: [Interaction]) throws { throw EngineError.Fatal }
}

@MainActor @Observable public final class CaptureModel {
    public private(set) var place: CapturePlace = .queue
    public private(set) var paused = false
    public private(set) var reviewRows: [SetAsideRow] = []
    public private(set) var recents: [CaptureRow] = []
    public private(set) var selection: Int64?
    public private(set) var shortcutNotice: String?
    public private(set) var savedRevision = 0
    public private(set) var scrollRevision = 0
    public private(set) var confirmation: CaptureNotice?
    public private(set) var discardNotice: CaptureNotice?
    public var onMove: @MainActor (CaptureMove) -> Void = { _ in }
    public var onConsumed: @MainActor (EngineEvent) -> Void = { _ in }
    public var actionStep: @MainActor () -> Int? = { nil }
    public var beforeQuit: @MainActor (@escaping @MainActor () -> Void) -> Void = { $0() }
    private(set) var endFailed = false
    var suppressEndFailure = false
    public var canRecordInteractions: Bool {
        // Between swatches a write could hold up the next save, and the core refuses it.
        !waitingForAnswer && pendingCommands.isEmpty && (!state.isCapturing || paused || endFailed)
    }
    func reserveCommandNumber() -> UInt64 {
        let number = nextCommand; nextCommand += 1; return number
    }
    public func recordInteractions(number: UInt64, entries: [Interaction]) throws {
        try engine.recordInteractions(number: number, entries: entries)
    }
    public var actionSurface: @MainActor () -> String = { "capture" }
    @ObservationIgnored private var input = "pointer"
    @ObservationIgnored private var inputSurface: String?
    public var scriptWaiting: Bool {
        state != .capturing(.scanning) && state != .capturing(.saving) &&
            (lockoutUntil.map { now() >= $0 } ?? true)
    }
    public var onAction: @MainActor (CaptureActionResult) -> Void = { _ in }
    @ObservationIgnored private var nextCommand: UInt64 = 1
    @ObservationIgnored private var silentCommands: Set<UInt64> = []
    @ObservationIgnored private var pendingCommands: [UInt64: CaptureActionResult] = [:]
    @ObservationIgnored private var confirmationCommand: CaptureCommand?
    private var endedEarly = false
    private var pausedDropped: UInt8 = 0
    public private(set) var state: CaptureState = .choosingPlace
    public private(set) var device: CaptureDeviceState = .none
    public private(set) var demoInUse = false
    public private(set) var path: URL?
    public let suggestedPath: URL
    public private(set) var collections: [CollectionSummary] = []
    public private(set) var collection: Collection?
    public private(set) var rows: [CaptureRow] = []
    public private(set) var resumeAvailable = false
    public private(set) var currentRowID: Int64?
    public private(set) var samples: [RowColor?] = [nil]
    public private(set) var accepted: UInt8 = 0
    public private(set) var needed: UInt8 = 1
    public private(set) var preflight: PreflightReport?
    public private(set) var notice: CaptureNotice?
    public private(set) var captured: Int64 = 0
    public private(set) var elapsedMs: Int64 = 0
    public private(set) var chainCaptured: Int64 = 0
    /// A start or a load has been asked for and not answered; another would cross it.
    public private(set) var waitingForAnswer = false
    public private(set) var quitWaitsForSave = false
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let engine: any CaptureEngineCalling
    @ObservationIgnored private let facts: any MachineFacts
    @ObservationIgnored private let cues: any CuePlaying
    @ObservationIgnored private let announcements: any Announcing
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let support: URL
    @ObservationIgnored private var rowByID: [Int64: CaptureRow] = [:]
    @ObservationIgnored private var createdFolder: URL?
    @ObservationIgnored private var creating = false
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var quitCompletion: (@MainActor (Bool) -> Void)?
    @ObservationIgnored private var haltNotice: CaptureNotice?
    private static let lockoutWindow: Duration = .milliseconds(500)
    @ObservationIgnored private var lockoutUntil: ContinuousClock.Instant?
    #if DEBUG
    @ObservationIgnored private var runFile = false
    @ObservationIgnored private var ownerPath: String?
    func announceGuide(_ text: String) { announce(text) }
    public func createRunFile(in folder: URL) {
        guard canSwitchSeamVersion else { return }
        ownerPath = defaults.string(forKey: Self.rememberedPathKey)
        runFile = true
        state = .choosingPlace
        choosePlace(folder)
    }
    public func returnFromRun() {
        guard runFile else { return }
        runFile = false
        state = .ready; waitingForAnswer = false
        if let ownerPath { openOther(URL(fileURLWithPath: ownerPath)) }
        else { path = nil; collection = nil; rows = []; state = .choosingPlace }
    }
    #endif
    public static let rememberedPathKey = "SpectroCapture.collectionFile"

    public init(engine: any CaptureEngineCalling, events: AsyncStream<EngineEvent>? = nil,
                facts: any MachineFacts, cues: any CuePlaying, announcements: any Announcing,
                home: URL, support: URL, defaults: UserDefaults, fileManager: FileManager = .default,
                sleep: (any SleepObserving)? = nil, now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
        self.engine = engine; self.facts = facts; self.cues = cues; self.announcements = announcements
        self.defaults = defaults; self.fileManager = fileManager; self.support = support
        suggestedPath = home.appendingPathComponent("SpectroCapture/SpectroCapture.sqlite")
        if let events {
            eventTask = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { break }
                    self?.consume(event)
                }
            }
        }
        sleep?.onWillSleep { [weak self] in self?.willSleep() }
        if let saved = defaults.string(forKey: Self.rememberedPathKey) { openOther(URL(fileURLWithPath: saved)) }
    }
    public convenience init(stream: EngineStream, facts: any MachineFacts, cues: any CuePlaying,
                            announcements: any Announcing, home: URL, support: URL,
                            defaults: UserDefaults, sleep: (any SleepObserving)? = nil, now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.init(engine: stream.engine, events: stream.events, facts: facts, cues: cues,
                  announcements: announcements, home: home, support: support, defaults: defaults, sleep: sleep, now: now)
    }
    deinit { eventTask?.cancel() }

    public var currentRow: CaptureRow? { currentRowID.flatMap { rowByID[$0] } }
    public var scanAvailable: Bool { state.isCapturing && !paused && currentRowID != nil }
    public var canPause: Bool { state.isCapturing && !paused && state != .capturing(.saving) }
    public var canResume: Bool { state.isCapturing && paused }
    public var canMove: Bool { scanAvailable && state != .capturing(.scanning) && state != .capturing(.saving) }
    public var canReview: Bool { state.isCapturing && state != .capturing(.saving) && !reviewRows.isEmpty }
    public var canDecide: Bool { place == .review && state.isCapturing && !paused && state != .capturing(.scanning) && state != .capturing(.saving) }
    public var canEnd: Bool { state.isCapturing && state != .capturing(.saving) }
    public var shortcuts: [CaptureShortcut] {
        var keys: [String] = []
        if scanAvailable { keys.append("Return") }
        if canMove { keys += ["Command-Right Arrow", "Command-Delete"] }
        if canPause || canResume { keys.append("Command-Period") }
        if canMove {
            keys += samples.indices.filter { samples[$0] != nil }.map { "Command-\($0 + 1)" }
        }
        if canEnd { keys.append("Shift-Command-E") }
        return keys.map { CaptureShortcut(key: $0, requiresCaptureFocus: true) }
    }
    public func onSurface(_ surface: String, _ action: () -> Void) {
        let previous = inputSurface; inputSurface = surface
        defer { inputSurface = previous }
        action()
    }
    public func performShortcut(_ key: String, captureFocused: Bool) {
        let previousInput = input, previousSurface = inputSurface
        input = "key"; inputSurface = captureFocused ? "capture" : "collection"
        defer { input = previousInput; inputSurface = previousSurface }
        let action: CaptureCommand
        switch key {
        case "Return": action = state == .capturing(.review) ? .save(row: currentRowID ?? 0) : .trigger(row: currentRowID ?? 0)
        case "Command-Right Arrow": action = .skip(row: currentRowID ?? 0)
        case "Command-Delete": action = .flag
        case "Command-Period": action = paused ? .resume : .pause
        case "Shift-Command-E": action = .end
        default:
            guard key.hasPrefix("Command-"), let index = UInt8(key.dropFirst(8)), (1...5).contains(index) else { return }
            action = .retake(row: currentRowID ?? 0, index: index)
        }
        // Outside a session these are ordinary keys.
        guard state.isCapturing else { return }
        guard captureFocused else {
            shortcutNotice = TemporaryCopy.captureFocusRequired
            report(action, ignored: true, reason: TemporaryCopy.captureFocusRequired)
            return
        }
        if rejectQuestion(action) { return }
        if key == "Return", paused { send(.trigger(row: currentRowID ?? 0)); return }
        guard shortcuts.contains(where: { $0.key == key }) else {
            report(action, ignored: true, reason: TemporaryCopy.unavailable)
            return
        }
        if key == "Shift-Command-E" { offerEnd() }
        else if key == "Return" { primaryAction() }
        else { send(action) }
    }
    public var canSwitchSeamVersion: Bool {
        switch state {
        case .capturing, .halted, .quitting, .fatal: false
        default: true
        }
    }
    public var canStart: Bool { state == .ready && device == .connected && collection != nil && !waitingForAnswer }
    public var canChooseCollection: Bool { state == .ready && !waitingForAnswer }
    public var readinessNotices: [CaptureNotice] {
        guard let preflight else { return [] }
        var result: [CaptureNotice] = []
        for (id, check, copy, low) in [("Device.E19", preflight.battery, Copy.deviceE19, TemporaryCopy.batteryLow),
                                      ("Device.E20", preflight.storage, Copy.deviceE20, TemporaryCopy.storageLow)] {
            if check == .block {
                result.append(CaptureNotice(id: id, headline: copy.headline, body: copy.body, actions: [Copy.checkAgain]))
            } else if check == .warn { result.append(message(id + ".low", low)) }
        }
        if preflight.calibration == .block || preflight.calibration == .unknown || preflight.calibration == .warn {
            let copy = preflight.calibration == .block ? Copy.calibrationDue : Copy.calibrationUnknown
            result.append(CaptureNotice(id: "Device.E21", headline: copy.headline, body: copy.body, actions: []))
        }
        if preflight.authorization == .block || preflight.authorization == .warn {
            result.append(message("authorization", TemporaryCopy.authorizationBlocked, actions: [Copy.checkAgain]))
        }
        if preflight.mutedAudio { result.append(message("audio.muted", TemporaryCopy.mutedAudio)) }
        return result
    }
    public var startDisabledReason: String? { device == .none ? Copy.deviceE35.headline : nil }
    public var resumeNotice: CaptureNotice? {
        guard resumeAvailable, let collection else { return nil }
        let pending = rows.filter { $0.state == .pending }
        let setAside = rows.filter { $0.state == .setAside }.count
        let next = collection.rememberedItemId.flatMap { rowByID[$0] } ?? pending.first
        let body = Copy.resumeBody(captured: captured, setAside: setAside, pending: pending.count, code: next?.code)
        return CaptureNotice(id: "Capture.E25", headline: Copy.captureE25.headline,
            body: body, actions: [Copy.resume])
    }
    public var finishedNotice: CaptureNotice? {
        guard state == .finished else { return nil }
        let elapsed = Duration.milliseconds(elapsedMs).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
        let headline = endedEarly ? TemporaryCopy.ended : Copy.completionHeadline(captured: captured, elapsed: elapsed)
        let body = endedEarly ? TemporaryCopy.endedSummary(captured: captured, setAside: rows.filter { $0.state == .setAside }.count, pending: rows.filter { $0.state == .pending }.count, elapsed: elapsed) : Copy.completionBody(chainCaptured: chainCaptured, elapsedMs: elapsedMs,
            setAside: rows.filter { $0.state == .setAside }.count)
        return CaptureNotice(id: "Capture.E24", headline: headline, body: body, actions: [Copy.done])
    }
    /// What the open file has to offer when there is nothing left to scan in it.
    public var nothingToScan: String? {
        guard state == .ready else { return nil }
        guard let collection else { return TemporaryCopy.noCollection }
        guard !rows.isEmpty else { return Copy.emptyHeadline }
        return rows.contains { $0.state != .captured } ? nil : Copy.finishedHeadline(collection.name)
    }
    public var locationNotice: CaptureNotice {
        CaptureNotice(id: "DF.E13", headline: Copy.dfE13.headline,
            body: Copy.fill(Copy.dfE13.body, ["path": suggestedPath.path]),
            actions: [Copy.usePath(suggestedPath.path), Copy.chooseFolder])
    }
    private var lockPath: String { support.appendingPathComponent("ownership.lock").path }
    private func invoke(_ command: () throws -> Void) {
        guard state != .fatal else { return }
        do { try command() } catch { consume(.fatal) }
    }
    public func choosePlace(_ folder: URL? = nil) {
        guard state == .choosingPlace || isFileRefusal else { return }
        path = folder.map { $0.appendingPathComponent("SpectroCapture.sqlite") } ?? suggestedPath
        creating = true; state = .opening; notice = nil
        do {
            if folder == nil {
                let parent = suggestedPath.deletingLastPathComponent()
                if !fileManager.fileExists(atPath: parent.path) {
                    try fileManager.createDirectory(at: parent, withIntermediateDirectories: false)
                    createdFolder = parent
                }
            }
            try fileManager.createDirectory(at: support, withIntermediateDirectories: true)
        } catch {
            let error = error as NSError
            let reason: FileReason = error.code == NSFileWriteOutOfSpaceError ? .noRoom :
                error.code == NSFileWriteNoPermissionError ? .noPermission :
                error.code == NSFileNoSuchFileError ? .placeGone : .other
            consume(.createRefused(reason: reason)); return
        }
        invoke { try engine.createFile(path: path!.path, lock: lockPath) }
    }
    private var isFileRefusal: Bool {
        switch state { case .refused, .creationRefused: true; default: false }
    }
    public func openOther(_ url: URL) {
        guard state == .choosingPlace || isFileRefusal || state == .ready else { return }
        endFailed = false
        path = url; creating = false; state = .opening; notice = nil
        do { try fileManager.createDirectory(at: support, withIntermediateDirectories: true) }
        catch { consume(.fileRefused(path: url.path, reason: .lockUnavailable)); return }
        invoke { try engine.openFile(path: url.path, lock: lockPath) }
    }
    public func tryAgain() {
        guard isFileRefusal, let path else { return }
        if creating {
            choosePlace(path == suggestedPath ? nil : path.deletingLastPathComponent())
        } else { openOther(path) }
    }
    public func closeFinished() {
        let available = state == .finished
        onSurface("collection") { reportControl("done", ignored: !available) }
        guard available else { return }
        state = .ready; recents = []; endedEarly = false
        // Read it again, so what's left is offered from where the next session starts.
        if let collection { loadCollection(collection.id) }
    }
    /// Developer only: goes back to the place choice. The file itself is left alone.
    public func chooseAnotherPlace() {
        guard state == .ready || isFileRefusal else { return }
        defaults.removeObject(forKey: Self.rememberedPathKey)
        state = .choosingPlace; notice = nil
    }
    public func connectDemo() {
        guard state == .ready || state == .blocked else { return }
        if state == .ready { notice = nil }
        demoInUse = true
        invoke { try engine.connect(device: "demo", initiator: .user) }
    }
    public func disconnect() { invoke { try engine.disconnect() } }
    public func start() {
        guard canStart, let collection, let path else { reportControl("start", ignored: true); return }
        reportControl("start")
        notice = nil; waitingForAnswer = true
        invoke { try engine.startCapture(collection: collection.id,
            facts: ShellFacts(freeBytes: facts.freeBytes(at: path), outputMuted: facts.outputMuted())) }
    }
    public func checkAgain() {
        guard state == .blocked, device == .connected, !waitingForAnswer, let collection, let path else { return }
        waitingForAnswer = true
        invoke { try engine.startCapture(collection: collection.id,
            facts: ShellFacts(freeBytes: facts.freeBytes(at: path), outputMuted: facts.outputMuted())) }
    }
    private func result(_ action: CaptureCommand?, ignored: Bool = false, reason: String? = nil,
                        rejection: Rejection? = nil, row: Int64? = nil) -> CaptureActionResult {
        var value = CaptureActionResult(action: action, ignored: ignored, reason: reason,
            currentRow: row ?? currentRowID, rejection: rejection)
        value.input = input; value.pressedAt = now(); value.recordedAt = Date()
        value.waiting = scriptWaiting; value.surface = inputSurface ?? actionSurface(); value.step = actionStep()
        return value
    }
    private func report(_ action: CaptureCommand, ignored: Bool = false, reason: String? = nil, rejection: Rejection? = nil, row: Int64? = nil) {
        onAction(result(action, ignored: ignored, reason: reason, rejection: rejection, row: row))
    }
    private func reportControl(_ name: String, ignored: Bool = false) {
        var value = result(nil, ignored: ignored, reason: ignored ? TemporaryCopy.unavailable : nil)
        value.control = name
        onAction(value)
    }
    private var silentRejection: Rejection?
    func endForRecording() -> UInt64 { cancelConfirmation(); return send(.end, reporting: false) }
    func pauseForRecording() { send(.pause, reporting: false) }
    @discardableResult private func send(_ command: CaptureCommand, reporting: Bool = true) -> UInt64 {
        let number = reserveCommandNumber()
        pendingCommands[number] = result(command)
        if !reporting { silentCommands.insert(number) }
        invoke { try engine.command(number: number, command: command) }
        return number
    }
    /// A question on screen hides the swatch, so nothing scans or moves on behind it.
    private func rejectQuestion(_ action: CaptureCommand) -> Bool {
        guard confirmation != nil else { return false }
        cues.play(.pressRejected); announce(TemporaryCopy.answerFirst)
        report(action, ignored: true, reason: TemporaryCopy.answerFirst)
        return true
    }
    private func rejectLockout(_ action: CaptureCommand) -> Bool {
        guard let lockoutUntil, now() < lockoutUntil else { return false }
        cues.play(.pressRejected); announce(TemporaryCopy.lockout)
        report(action, ignored: true, reason: TemporaryCopy.lockout)
        return true
    }
    public func press() {
        let action = CaptureCommand.trigger(row: currentRowID ?? 0)
        guard state.isCapturing, let row = currentRowID else { report(action, ignored: true, reason: TemporaryCopy.unavailable); return }
        if rejectQuestion(action) { return }
        if !paused && rejectLockout(action) { return }
        send(.trigger(row: row))
    }
    public func saveAndContinue() {
        let action = CaptureCommand.save(row: currentRowID ?? 0)
        guard scanAvailable, let row = currentRowID else { report(action, ignored: true, reason: TemporaryCopy.unavailable); return }
        if rejectQuestion(action) || rejectLockout(action) { return }
        send(.save(row: row))
    }
    public func retake(_ place: Int) {
        let action = CaptureCommand.retake(row: currentRowID ?? 0, index: UInt8(exactly: place) ?? 0)
        guard scanAvailable, currentRowID != nil, (1...5).contains(place) else {
            report(action, ignored: true, reason: TemporaryCopy.unavailable); return
        }
        if rejectQuestion(action) { return }
        send(action)
    }
    public func primaryAction() {
        if state == .capturing(.review) { saveAndContinue() } else { press() }
    }
    public func pause() { send(.pause) }
    public func resume() { send(.resume) }
    public func skip() {
        let action = CaptureCommand.skip(row: currentRowID ?? 0)
        guard currentRowID != nil else { report(action, ignored: true, reason: TemporaryCopy.unavailable); return }
        send(action)
    }
    public func flag() { send(.flag) }
    public func chooseReview(_ row: Int64) { cancelConfirmation(); send(.chooseReview(row: row)) }
    public func reviewNow() { cancelConfirmation(); send(.reviewNow) }
    public func leaveReview() { send(.leaveReview) }
    public func end() { cancelConfirmation(); send(.end) }
    public func captureFocusChanged(_ focused: Bool) { if focused { shortcutNotice = nil } }
    public func move(_ action: String, target: Int64? = nil, surface: String? = nil) {
        onMove(CaptureMove(action: action, target: target, time: now(), surface: surface ?? actionSurface()))
    }
    public func scrolled() {
        move("scroll", surface: "collection")
    }
    func clearSelection() { selection = nil }
    public func selectRow(_ row: Int64?) {
        let value = row.flatMap { rowByID[$0]?.id }
        guard value != selection else { return }
        selection = value; move("selection", target: value, surface: "collection")
    }
    public func showInCollection(_ row: Int64) {
        guard rowByID[row] != nil else { return }
        selection = row; scrollRevision += 1
        move("recents", target: row, surface: state.isCapturing ? "capture" : "collection")
    }
    public func offerEnd() {
        guard canEnd else { report(.end, ignored: true, reason: TemporaryCopy.unavailable); return }
        confirmationCommand = .end
        let count = rows.filter { $0.state == .setAside }.count
        confirmation = CaptureNotice(id: "Capture.E23", headline: Copy.endHeadline,
            body: Copy.endBody(dropped: accepted, code: currentRow?.code, deferred: count, next: (currentRow?.state == .pending ? currentRow?.code : nil) ?? rows.first { $0.state == .pending }?.code),
            actions: [Copy.endSession] + (count > 0 ? [Copy.reviewSetAside] : []) + [Copy.keepScanning])
        report(.end)
    }
    public func offerLeaveSetAside(_ row: Int64) {
        let action = CaptureCommand.leaveSetAside(row: row)
        guard canDecide, let value = reviewRows.first(where: { $0.itemId == row && !$0.settled }) else {
            report(action, ignored: true, reason: TemporaryCopy.unavailable); return
        }
        confirmationCommand = action
        confirmation = TemporaryCopy.leaveOne(value.code)
        report(action)
    }
    public func offerLeaveAllSetAside() {
        let count = reviewRows.filter { !$0.settled }.count
        guard canDecide, count > 0 else {
            report(.leaveAllSetAside, ignored: true, reason: TemporaryCopy.unavailable); return
        }
        confirmationCommand = .leaveAllSetAside
        confirmation = TemporaryCopy.leaveAll(count, dropped: accepted, code: currentRow?.code)
        report(.leaveAllSetAside)
    }
    public func confirm() {
        guard let command = confirmationCommand else { reportControl("confirm", ignored: true); return }
        cancelConfirmation(); send(command)
    }
    /// "Try again" on the offer to leave one swatch: goes back to scanning that swatch.
    public func tryLeftSwatchAgain() {
        guard case let .leaveSetAside(row)? = confirmationCommand else { reportControl("try_again", ignored: true); return }
        if row == currentRowID { reportControl("try_again"); cancelConfirmation() } else { chooseReview(row) }
    }
    public func keepScanning() { reportControl("keep_scanning"); cancelConfirmation() }
    public func cancelConfirmation() { confirmation = nil; confirmationCommand = nil }
    public var pausedNotice: CaptureNotice? {
        guard paused else { return nil }
        return CaptureNotice(id: "Capture.E22", headline: Copy.paused,
            body: Copy.pausedBody(captured: captured, deferred: reviewRows.count, pending: rows.filter { $0.state == .pending }.count, code: currentRow?.code, dropped: pausedDropped), actions: [Copy.resumeScanning])
    }
    private func resetSamples() { accepted = 0; samples = Array(repeating: nil, count: Int(needed)) }
    public func loadCollection(_ id: Int64) {
        guard canChooseCollection else { return }
        waitingForAnswer = true
        invoke { try engine.loadCollection(id: id) }
    }
    public func createCollection(name: String, rows: [NewItem]) {
        guard canChooseCollection else { return }
        waitingForAnswer = true
        invoke { try engine.createCollection(name: name, rows: rows) }
    }
    public func willSleep() { invoke { try engine.systemWillSleep() } }
    public func requestQuit(_ completion: @escaping @MainActor (Bool) -> Void) {
        beforeQuit { [weak self] in self?.quitAfterRecording(completion) }
    }
    private func quitAfterRecording(_ completion: @escaping @MainActor (Bool) -> Void) {
        guard state != .quitting else { completion(false); return }
        guard state != .fatal else { completion(true); return }
        quitWaitsForSave = state == .capturing(.saving)
        quitCompletion = completion; state = .quitting
        invoke { try engine.prepareToQuit() }
    }
    private func announce(_ text: String, interrupting: Bool = false) {
        announcements.announce(text, interrupting: interrupting)
    }
    private func message(_ id: String, _ text: String, actions: [String] = []) -> CaptureNotice {
        CaptureNotice(id: id, headline: text, body: "", actions: actions)
    }
    /// Readings on screen stay simulated after the Demo Device goes, so its sign stays too.
    private func deviceGone() {
        device = .none
        switch state { case .capturing, .halted, .finished, .quitting: break; default: demoInUse = false }
    }
    private func cleanupFolder() {
        guard let folder = createdFolder else { return }
        if let contents = try? fileManager.contentsOfDirectory(atPath: folder.path), contents.isEmpty {
            try? fileManager.removeItem(at: folder)
        }
        createdFolder = nil
    }

    /// Ordered event reduction, deliberately synchronous for engine-free tests.
    public func consume(_ event: EngineEvent) {
        guard state != .fatal else { return }
        defer { onConsumed(event) }
        switch event {
        case let .commandAnswered(number, rejection):
            guard let pending = pendingCommands.removeValue(forKey: number) else { break }
            if pending.action == .end, rejection == .needsReopen { endFailed = true }
            if rejection == nil { shortcutNotice = nil }
            let answer = CaptureActionResult(action: pending.action, ignored: false,
                reason: rejection.map(TemporaryCopy.rejected), currentRow: pending.currentRow, rejection: rejection,
                input: pending.input, pressedAt: pending.pressedAt, recordedAt: pending.recordedAt,
                waiting: pending.waiting && rejection != .saving && rejection != .scanInFlight, surface: pending.surface, step: pending.step)
            if silentCommands.remove(number) == nil { silentRejection = nil; onAction(answer) }
            else { silentRejection = rejection }
        case let .captureStateChanged(value, row, isPaused):
            let previousPlace = place, wasPaused = paused, previousRow = currentRowID
            place = value; currentRowID = row; paused = isPaused
            if state.isCapturing {
                if row != previousRow || row == nil { resetSamples() }
                if isPaused || row == nil || (state == .capturing(.saving) && row != previousRow) {
                    state = .capturing(!isPaused && accepted == needed ? .review : .waiting)
                }
                if row != previousRow || previousPlace != value || wasPaused != isPaused { notice = nil }
                if wasPaused && !isPaused { pausedDropped = 0 }
                if isPaused && !wasPaused { announce(Copy.paused) }
                else if !isPaused && wasPaused { announce(TemporaryCopy.resumed) }
                else if value == .review && previousPlace != .review { announce(TemporaryCopy.review) }
            }
        case let .reviewListChanged(values):
            reviewRows = values
            for value in values { rowByID[value.itemId]?.setAside(settled: value.settled) }
            recents.removeAll { recent in values.contains { $0.itemId == recent.id } }
            captured = Int64(rows.filter { $0.state == .captured }.count)
        case let .flagUnchanged(row, reason):
            guard let code = rowByID[row]?.code else { break }
            let copy = Copy.flagUnchanged(code, reason: reason)
            notice = CaptureNotice(id: "Capture.E20", headline: copy.headline, body: copy.body, actions: [])
            announce(copy.headline)
        case let .sessionSummary(_, count, elapsed, chain):
            selection = nil; currentRowID = nil; shortcutNotice = nil
            captured = count; elapsedMs = elapsed; chainCaptured = chain; endedEarly = true
            paused = false; resetSamples(); cancelConfirmation()
            if state != .quitting { state = .finished; notice = nil }
            announce(TemporaryCopy.ended)

        case let .fileReady(file, summaries):
            endFailed = false
            path = URL(fileURLWithPath: file); collections = summaries
            #if DEBUG
            if !runFile { defaults.set(file, forKey: Self.rememberedPathKey) }
            #else
            defaults.set(file, forKey: Self.rememberedPathKey)
            #endif
            collection = nil; rows = []; rowByID = [:]; currentRowID = nil
            reviewRows = []; recents = []; selection = nil; discardNotice = nil; cancelConfirmation()
            resumeAvailable = false; captured = 0; resetSamples()
            createdFolder = nil; creating = false; preflight = nil; waitingForAnswer = false
            if state != .quitting {
                state = .ready; notice = nil
                // Show the unfinished collection first, so its resume offer is in view.
                if let first = summaries.first(where: \.resumeAvailable) ?? summaries.first {
                    waitingForAnswer = true
                    invoke { try engine.loadCollection(id: first.id) }
                }
            }
        case let .fileRefused(file, reason):
            path = URL(fileURLWithPath: file); waitingForAnswer = false
            guard state != .quitting else { break }
            state = .refused(reason)
            // Check for updates and read-only opening arrive in slice 10.
            if reason == .secondCopyRunning {
                notice = CaptureNotice(id: "DF.E10", headline: Copy.dfE10.headline, body: Copy.dfE10.body,
                    actions: [Copy.tryAgain, Copy.openDifferentFile])
            } else if reason == .newerFormat {
                notice = CaptureNotice(id: "DF.E1", headline: Copy.dfE1.headline,
                    body: TemporaryCopy.file(reason), actions: [Copy.openDifferentFile])
            } else { notice = message("file.\(reason)", TemporaryCopy.file(reason), 
                actions: [Copy.tryAgain, Copy.openDifferentFile] + (reason == .missing || reason == .placeGone ? [Copy.chooseFolder] : [])) }
        case let .createRefused(reason):
            cleanupFolder()
            guard state != .quitting else { break }
            state = .creationRefused(reason)
            notice = CaptureNotice(id: "DF.E37", headline: Copy.dfE37.headline,
                body: Copy.creation(reason, path: path?.path ?? suggestedPath.path),
                actions: [Copy.chooseFolder, Copy.tryAgain] + (reason == .nameTaken ? [Copy.openThatFile] : []))
        case let .collectionCreated(id):
            if state != .quitting { invoke { try engine.loadCollection(id: id) } }
        case let .collectionLoaded(value, loaded, resume):
            waitingForAnswer = false
            let sameCollection = collection?.id == value.id
            collection = value; rows = loaded.map(CaptureRow.init)
            rowByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            if !sameCollection { selection = nil }
            resumeAvailable = resume; needed = value.samplesPerRow; resetSamples()
            currentRowID = value.rememberedItemId
            reviewRows = []; recents = []; discardNotice = nil
            captured = Int64(loaded.filter { $0.state == .captured }.count)
            // One made since the file was opened isn't in the list the file gave.
            if !collections.contains(where: { $0.id == value.id }) {
                collections.append(CollectionSummary(id: value.id, name: value.name, total: Int64(loaded.count),
                    captured: captured, resumeAvailable: resume))
            }
            if state != .quitting { state = .ready; notice = nil }
        case let .collectionRefused(reason):
            waitingForAnswer = false
            if reason == .needsReopen { consume(.fatal) }
            else { notice = message("collection.\(reason)", TemporaryCopy.collection(reason)) }
        case .connecting: device = .connecting
        case .connected: device = .connected
        case .disconnected: deviceGone()
        case .connectionFailed:
            deviceGone()
            notice = message("connection.failed", TemporaryCopy.deviceFailed)
        case let .preflightReport(report):
            preflight = report
            if state != .quitting, [report.battery, report.calibration, report.authorization, report.storage].contains(.block) {
                state = .blocked
                let id = report.storage == .block ? "Device.E20" : report.battery == .block ? "Device.E19" :
                    report.calibration == .block ? "Device.E21" : "authorization"
                notice = readinessNotices.first { $0.id == id }
            } else if state == .blocked { state = .ready; notice = nil }
        case let .captureStarted(_, _, _, row, count):
            endFailed = false
            waitingForAnswer = false
            currentRowID = row; needed = count; resetSamples()
            recents = []; endedEarly = false; paused = false; place = .queue; pausedDropped = 0; lockoutUntil = nil; cancelConfirmation()
            if state != .quitting { state = .capturing(.waiting); notice = nil }
            haltNotice = nil; resumeAvailable = false
        case let .captureRefused(reason):
            waitingForAnswer = false
            if reason == .needsReopen { consume(.fatal) }
            else if reason != .preflightBlocked { notice = message("capture.\(reason)", TemporaryCopy.capture(reason)) }
        case .triggerAccepted:
            discardNotice = nil; notice = nil; pausedDropped = 0; shortcutNotice = nil
            if scanAvailable { state = .capturing(.scanning) }
        case let .commandRejected(reason) where silentRejection == reason:
            silentRejection = nil
        case let .triggerRejected(reason), let .commandRejected(reason):
            if reason == .endNotSaved { endFailed = true; if suppressEndFailure { break } }
            cues.play(.pressRejected); announce(TemporaryCopy.rejected(reason))
        case let .sampleAccepted(row, index, color, count, total):
            guard row == currentRowID, index > 0, Int(index) <= samples.count else { break }
            samples[Int(index) - 1] = color
            accepted = count; needed = total
            if count == total { lockoutUntil = now() + Self.lockoutWindow }
            cues.play(.sampleAccepted)
            announce(count == total ? TemporaryCopy.samplesReady(count, total) : TemporaryCopy.sample(count, total))
            if scanAvailable { state = .capturing(count == total ? .review : .waiting) }
        case let .sampleRetaken(row, index, count, total):
            guard row == currentRowID, index > 0, Int(index) <= samples.count else { break }
            samples[Int(index) - 1] = nil
            lockoutUntil = nil
            accepted = count; needed = total
            announce(TemporaryCopy.sampleRemoved(index))
            if scanAvailable { state = .capturing(.waiting) }
        case let .samplesDiscarded(row, count, reason):
            if count > 0, let code = rowByID[row]?.code {
                let copy = Copy.discarded(count, code: code, setAside: place == .review || rowByID[row]?.state == .setAside)
                discardNotice = CaptureNotice(id: "Capture.E42", headline: copy.headline, body: copy.body, actions: [])
                cues.play(.samplesDiscarded); announce(copy.headline)
                if reason == .paused { pausedDropped = count }
            }
            resetSamples()
            if state.isCapturing { state = .capturing(.waiting) }
        case .savingRow:
            if scanAvailable { state = .capturing(.saving) }
        case let .rowSaved(id, color, spread, next):
            savedRevision += 1; shortcutNotice = nil
            lockoutUntil = now() + Self.lockoutWindow
            let row = rowByID[id]
            let wasCaptured = row?.state == .captured
            row?.saved(color: color, spread: spread)
            if let row { recents.removeAll { $0.id == id }; recents.insert(row, at: 0); recents = Array(recents.prefix(5)) }
            if !wasCaptured { captured += 1 }
            // After a stop, the stop is the news: its sound isn't cut off and no next swatch is called.
            if state != .halted { cues.play(.rowSaved) }
            announce(TemporaryCopy.saved(row?.code ?? String(id),
                next: scanAvailable ? next.flatMap { rowByID[$0]?.code } : nil))
            if scanAvailable {
                currentRowID = next; resetSamples()
                state = .capturing(.waiting)
            }
        case let .saveRefused(_, cause, outcome):
            resetSamples(); cancelConfirmation()
            let failure = message("save.\(cause).\(outcome)", TemporaryCopy.save(cause, outcome: outcome))
            haltNotice = failure; notice = failure
            if state != .quitting { state = .halted }
            cues.play(.stopped); announce(failure.headline, interrupting: true)
        // SaveRefused has just said why, with its own sound.
        case .halted(.save) where haltNotice != nil:
            waitingForAnswer = false
            if state != .quitting { state = .halted }
        case let .halted(cause):
            resetSamples(); cancelConfirmation()
            waitingForAnswer = false
            let text: String
            switch cause {
            case .disconnected: text = TemporaryCopy.disconnected
            case .deviceNotResponding: text = TemporaryCopy.notResponding
            case .fileMoved: text = TemporaryCopy.fileMoved
            case .fileChanged: text = TemporaryCopy.fileChanged
            case .invalidMeasurement: text = TemporaryCopy.invalidMeasurement
            case .device: text = TemporaryCopy.deviceFailed
            case .save: text = TemporaryCopy.stopped
            }
            haltNotice = message("halt.\(cause)", text); notice = haltNotice
            if state != .quitting { state = .halted }
            cues.play(.stopped); announce(text, interrupting: true)
        case let .captureComplete(_, count, elapsed, chain):
            selection = nil; currentRowID = nil; shortcutNotice = nil
            captured = count; elapsedMs = elapsed; chainCaptured = chain; endedEarly = false
            paused = false; cancelConfirmation()
            if state != .quitting { state = .finished; notice = nil }
        case .quitCancelled:
            state = .halted; notice = haltNotice ?? message("halt.quitCancelled", TemporaryCopy.stopped)
            let completion = quitCompletion; quitCompletion = nil; completion?(false)
        case .readyToQuit:
            let completion = quitCompletion; quitCompletion = nil; completion?(true)
        case .fatal:
            if creating { cleanupFolder() }
            state = .fatal; notice = message("fatal", TemporaryCopy.fatal)
            let completion = quitCompletion; quitCompletion = nil; completion?(true)
            announce(TemporaryCopy.fatal, interrupting: true)
        case .shutdown, .connectSuperseded, .releaseFailed, .sessionStarted, .sessionEnded,
             .measurement, .staleResult, .interactionsAnswered: break
        }
    }
}
