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
    func saveRow(row: Int64) throws
    func retakeSample(row: Int64, index: UInt8) throws
    func trigger(row: Int64) throws
    func loadCollection(id: Int64) throws
    func createCollection(name: String, rows: [NewItem]) throws
    func systemWillSleep() throws
    func prepareToQuit() throws
}
extension CaptureEngine: CaptureEngineCalling {}

@MainActor @Observable public final class CaptureModel {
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
    public var scanAvailable: Bool { if case .capturing = state { true } else { false } }
    public var shortcuts: [CaptureShortcut] {
        scanAvailable ? [CaptureShortcut(key: "Return", requiresCaptureFocus: true)] : []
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
        let headline = Copy.fill(Copy.captureE24.headline, ["captured": String(captured), "elapsed": elapsed])
        let body = Copy.completionBody(chainCaptured: chainCaptured, elapsedMs: elapsedMs,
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
    public func closeFinished() { if state == .finished { state = .ready } }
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
        guard canStart, let collection, let path else { return }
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
    public func press() {
        guard scanAvailable else { return }
        if let lockoutUntil, now() < lockoutUntil {
            cues.play(.pressRejected); return
        }
        guard let row = currentRowID else { return }
        invoke { try engine.trigger(row: row) }
    }
    public func saveAndContinue() {
        guard scanAvailable, let row = currentRowID else { return }
        invoke { try engine.saveRow(row: row) }
    }
    public func retake(_ place: Int) {
        guard scanAvailable, let row = currentRowID, let index = UInt8(exactly: place) else { return }
        invoke { try engine.retakeSample(row: row, index: index) }
    }
    public func primaryAction() {
        if state == .capturing(.review) { saveAndContinue() } else { press() }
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
        switch event {
        case let .fileReady(file, summaries):
            path = URL(fileURLWithPath: file); collections = summaries
            defaults.set(file, forKey: Self.rememberedPathKey)
            collection = nil; rows = []; rowByID = [:]; currentRowID = nil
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
            collection = value; rows = loaded.map(CaptureRow.init)
            rowByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            resumeAvailable = resume; needed = value.samplesPerRow; resetSamples()
            currentRowID = value.rememberedItemId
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
            waitingForAnswer = false
            currentRowID = row; needed = count; resetSamples()
            if state != .quitting { state = .capturing(.waiting); notice = nil }
            haltNotice = nil; resumeAvailable = false
        case let .captureRefused(reason):
            waitingForAnswer = false
            if reason == .needsReopen { consume(.fatal) }
            else if reason != .preflightBlocked { notice = message("capture.\(reason)", TemporaryCopy.capture(reason)) }
        case .triggerAccepted:
            if scanAvailable { state = .capturing(.scanning) }
        case let .triggerRejected(reason):
            cues.play(.pressRejected); announce(TemporaryCopy.rejected(reason))
        case let .sampleAccepted(row, index, color, count, total):
            guard row == currentRowID, index > 0, Int(index) <= samples.count else { break }
            samples[Int(index) - 1] = color
            accepted = count; needed = total
            cues.play(.sampleAccepted)
            announce(count == total ? TemporaryCopy.samplesReady(count, total) : TemporaryCopy.sample(count, total))
            if scanAvailable { state = .capturing(count == total ? .review : .waiting) }
        case let .sampleRetaken(row, index, count, total):
            guard row == currentRowID, index > 0, Int(index) <= samples.count else { break }
            samples[Int(index) - 1] = nil
            accepted = count; needed = total
            announce(TemporaryCopy.sampleRemoved(index))
            if scanAvailable { state = .capturing(.waiting) }
        case let .samplesDiscarded(row, reason):
            if reason == .sleep, accepted > 0 {
                announce(Copy.samplesLetGo(accepted, code: rowByID[row]?.code ?? String(row)))
            }
            resetSamples()
            if scanAvailable { state = .capturing(.waiting) }
        case .savingRow:
            if scanAvailable { state = .capturing(.saving) }
        case let .rowSaved(id, color, spread, next):
            lockoutUntil = now() + Self.lockoutWindow
            let row = rowByID[id]
            let wasCaptured = row?.state == .captured
            row?.saved(color: color, spread: spread)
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
            resetSamples()
            let failure = message("save.\(cause).\(outcome)", TemporaryCopy.save(cause, outcome: outcome))
            haltNotice = failure; notice = failure
            if state != .quitting { state = .halted }
            cues.play(.stopped); announce(failure.headline, interrupting: true)
        // SaveRefused has just said why, with its own sound.
        case .halted(.save) where haltNotice != nil:
            waitingForAnswer = false
            if state != .quitting { state = .halted }
        case let .halted(cause):
            resetSamples()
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
            captured = count; elapsedMs = elapsed; chainCaptured = chain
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
             .commandRejected, .measurement, .staleResult: break
        }
    }
}
