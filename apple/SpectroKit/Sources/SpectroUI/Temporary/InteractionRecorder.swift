#if DEBUG
import Foundation
import SpectroCore

@MainActor final class InteractionRecorder {
    static let marker = "spectro_seam_recorder_marker"
    private(set) var entries: [Interaction] = []
    private let model: CaptureModel
    private let version: SeamVersion
    private let now: () -> ContinuousClock.Instant
    private let wait: @Sendable () async throws -> Void
    private let origin: ContinuousClock.Instant
    private let write: (UInt64, [Interaction]) throws -> Void
    var saved: Bool { entries.isEmpty && pending == nil }
    private var pending: (number: UInt64, count: Int)?
    private var requested = false
    private var completions: [(Bool) -> Void] = []
    private var pausing = false
    private var pausePending = false
    private var deadline: Task<Void, Never>?
    var step: Int?
    var session: Int64?

    init(model: CaptureModel, version: SeamVersion,
         now: @escaping () -> ContinuousClock.Instant = { .now },
         wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) },
         write: ((UInt64, [Interaction]) throws -> Void)? = nil) {
        self.model = model; self.version = version; self.now = now; self.wait = wait; origin = now()
        self.write = write ?? { [weak model] number, entries in try model?.recordInteractions(number: number, entries: entries) }
    }

    deinit { deadline?.cancel() }

    func append(kind: String, action: String? = nil, target: Int64? = nil, needed: [String]? = nil,
                press: CaptureActionResult? = nil, time: ContinuousClock.Instant? = nil, surface: String? = nil) {
        let instant = press?.pressedAt ?? time ?? now()
        let duration = origin.duration(to: instant).components
        entries.append(Interaction(sessionId: session,
            elapsedMs: duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000,
            recordedAt: (press?.recordedAt ?? Date()).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)), version: version.rawValue,
            step: (press?.step ?? step).map(Int64.init), kind: kind, action: action,
            input: press?.input, surface: press?.surface ?? surface,
            outcome: press.map { $0.ignored ? "ignored" : $0.rejection == nil ? "accepted" : "rejected" },
            reason: press?.reason, itemId: press == nil ? model.currentRowID : press?.currentRow,
            targetItemId: target, needed: needed, waiting: press?.waiting ?? model.scriptWaiting))
    }

    func flush() {
        requested = true
        attempt()
    }

    func consumed(_ event: EngineEvent) {
        if case let .captureStarted(id, _, _, _, _) = event { session = id }
        if case let .interactionsAnswered(number, refusal) = event {
            answered(number: number, refusal: refusal)
            if refusal != nil { return }
        }
        if !completions.isEmpty || model.paused || model.state == .halted || model.state == .finished { requested = true }
        if pausing {
            switch event {
            case .rowSaved, .saveRefused, .captureStateChanged, .reviewListChanged, .captureStarted:
                pausePending = false
            default: break
            }
            pauseIfNeeded()
        }
        attempt()
    }

    private func pauseIfNeeded() {
        guard pausing, !pausePending, model.state.isCapturing, !model.paused, !model.endFailed else { return }
        pausePending = true
        model.pauseForRecording()
    }

    func answered(number: UInt64, refusal: InteractionReason?) {
        guard let pending, pending.number == number else { return }
        if refusal == nil { entries.removeFirst(pending.count) }
        self.pending = nil
        // A refusal waits for another safe boundary rather than spinning on a broken store.
        requested = refusal == nil && !completions.isEmpty
    }

    private func attempt() {
        guard requested, pending == nil, model.canRecordInteractions else { return }
        guard !entries.isEmpty else { complete(); return }
        // An answer can arrive after the step it ended has already advanced.
        entries = entries.enumerated().sorted {
            ( $0.element.elapsedMs, $0.element.step ?? 0, phase($0.element.kind), $0.offset ) <
            ( $1.element.elapsedMs, $1.element.step ?? 0, phase($1.element.kind), $1.offset )
        }.map(\.element)
        let number = model.reserveCommandNumber()
        pending = (number, entries.count); requested = false
        do { try write(number, entries) }
        catch { pending = nil }
    }

    private func phase(_ kind: String) -> Int {
        switch kind {
        case "run_started": -1
        case "step_started": 0
        case "step_ended": 2
        case "run_finished", "run_abandoned": 3
        default: 1
        }
    }

    func drain(pausing: Bool = false, _ done: @escaping (Bool) -> Void) {
        completions.append(done)
        self.pausing = self.pausing || pausing
        pauseIfNeeded()
        deadline?.cancel()
        deadline = Task { [weak self, wait] in
            do { try await wait() } catch { return }
            self?.complete()
        }
        flush()
    }

    private func complete() {
        deadline?.cancel(); deadline = nil
        let callbacks = completions, saved = saved
        completions = []; pausing = false; pausePending = false
        for done in callbacks { done(saved) }
    }
}

extension CaptureCommand {
    var recordedAction: String {
        switch self {
        case .trigger: "scan"
        case .save: "save"
        case .retake: "retake"
        case .skip: "skip"
        case .flag: "flag"
        case .pause: "pause"
        case .resume: "resume"
        case .end: "end_session"
        case .chooseReview: "choose_review"
        case .reviewNow: "review_now"
        case .leaveReview: "leave_review"
        case .leaveSetAside: "leave_set_aside"
        case .leaveAllSetAside: "leave_all_set_aside"
        }
    }
}
#endif
