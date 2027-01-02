#if DEBUG
import Foundation
import Observation
import SpectroCore
import SwiftUI

@MainActor @Observable public final class GuidedRun {
    public static let instructions = [
        "Start scanning",
        "Scan SC-001 and save it",
        "Scan SC-002 and save it",
        "That last one was wrong: flag it",
        "Take one sample of SC-003, then skip it",
        "Skip SC-004 without scanning it",
        "Scan SC-005, re-take sample 2, then save it",
        "Look up SC-001 in the collection",
        "Carry on: scan SC-006 and save it",
        "SC-007 is damaged: take one sample, then flag it",
        "Take one sample of SC-008, then pause",
        "Find the swatch you last saved in the collection",
        "Carry on: scan SC-008 and save it",
        "Stop here, and go to the set-aside swatches",
        "Scan SC-002 again and save it",
        "Leave SC-003 set aside",
        "Leave the set-aside swatches",
        "Find the swatch you last saved in the collection",
    ]
    public static let versions: [SeamVersion] = [.takeover, .liveCollection, .liveCollection, .takeover, .takeover, .liveCollection]
    public private(set) var step = 0
    public private(set) var version: SeamVersion = .takeover
    private enum Phase {
        case idle, preparing, running
        case ending(abandoned: Bool, pending: Bool)
        case saving(abandoned: Bool), returned(abandoned: Bool), stalled(abandoned: Bool)
    }
    private var phase: Phase = .idle
    public var active: Bool {
        switch phase { case .idle, .returned: false; default: true }
    }
    public var returning: Bool { if case .returned = phase { true } else { false } }
    private var preparing: Bool { if case .preparing = phase { true } else { false } }
    private var ending: Bool {
        switch phase { case .ending, .saving: true; default: false }
    }
    /// Kept between launches, because the six runs need not happen in one sitting.
    public private(set) var finished: Set<Int> { didSet { defaults.set(finished.sorted(), forKey: Self.finishedKey) } }
    static let finishedKey = "SpectroCapture.seamRunsFinished"
    private let defaults: UserDefaults
    public private(set) var message: String?
    public private(set) var number: Int?
    public var instruction: String? {
        if let message, active { return message }
        if stranded { return "This run cannot be finished. Abandon it and start it again." }
        if preparing { return "Preparing the run…" }
        return (1...18).contains(step) ? Self.instructions[step - 1] : nil
    }
    public private(set) var saveFailed = false
    public var canStart: Bool { !active && !returning && !ending && model.canSwitchSeamVersion && !model.waitingForAnswer && model.state != .opening }
    private let model: CaptureModel
    private let home: URL
    private let now: () -> ContinuousClock.Instant
    private let date: () -> Date
    @ObservationIgnored private var recorder: InteractionRecorder?
    private var retaken = false
    private var lookupSelection: Int64?
    private var previousSelection: Int64?
    private var stranded = false
    private let wait: @Sendable () async throws -> Void
    private let recorderWait: @Sendable () async throws -> Void
    @ObservationIgnored private var endingDeadline: Task<Void, Never>?

    public init(model: CaptureModel, home: URL, defaults: UserDefaults,
                now: @escaping () -> ContinuousClock.Instant = { .now }, date: @escaping () -> Date = Date.init,
                wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(5)) },
                recorderWait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }) {
        self.model = model; self.home = home; self.defaults = defaults
        self.wait = wait; self.recorderWait = recorderWait
        finished = Set(defaults.array(forKey: Self.finishedKey) as? [Int] ?? []); self.now = now; self.date = date
    }

    deinit { endingDeadline?.cancel() }

    public func layoutVersion(fallback: SeamVersion) -> SeamVersion {
        active || returning || ending ? version : fallback
    }

    public func start(_ number: Int) {
        guard canStart, (1...6).contains(number) else { return }
        let version = Self.versions[number - 1]
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let parent = home.appendingPathComponent("SpectroCapture/Seam runs", isDirectory: true)
        let base = formatter.string(from: date()) + " run \(number) version \(version == .takeover ? "A" : "B")"
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            var folder = parent.appendingPathComponent(base, isDirectory: true)
            var suffix = 2
            while FileManager.default.fileExists(atPath: folder.path) {
                folder = parent.appendingPathComponent(base + " (\(suffix))", isDirectory: true); suffix += 1
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            self.number = number; self.version = version; phase = .preparing
            message = nil; step = 0; retaken = false
            stranded = false; saveFailed = false
            let recorder = InteractionRecorder(model: model, version: version, now: now, wait: recorderWait)
            self.recorder = recorder
            model.actionStep = { [weak self] in self?.step }
            model.onAction = { [weak self, weak recorder] press in
                guard let self, let recorder, active else { return }
                if ending { return }
                recorder.append(kind: "press", action: press.action?.recordedAction ?? press.control, press: press)
                if case .retake? = press.action, !press.ignored, press.rejection == nil, step == 7 { retaken = true }
            }
            model.onMove = { [weak self, weak recorder] move in
                guard let self, let recorder, active, !ending else { return }
                recorder.append(kind: "move", action: move.action, target: move.target, time: move.time, surface: move.surface)
                if move.action == "selection" || move.action == "recents" {
                    // Choosing a recent scan is a fresh lookup even when that swatch was already selected.
                    if move.action == "recents" || model.selection != previousSelection { lookupSelection = model.selection }
                    previousSelection = model.selection
                }
                advance()
            }
            model.onConsumed = { [weak self] event in self?.consumed(event) }
            model.beforeQuit = { [weak self, weak recorder] done in
                guard let self, let recorder, active else { done(); return }
                recorder.drain(pausing: !ending) { _ in done() }
            }
            model.createRunFile(in: folder)
        } catch { message = error.localizedDescription }
    }

    func needed(for step: Int, version: SeamVersion) -> [String] {
        var result: [String]
        switch step {
        case 2, 3, 9, 13, 15: result = ["scan", "save"]
        case 4: result = ["flag"]
        case 5: result = ["scan", "skip"]
        case 6: result = ["skip"]
        case 7: result = ["scan", "retake", "save"]
        case 8: result = version == .takeover ? ["pause"] : []
        case 10: result = ["scan", "flag"]
        case 11: result = ["scan", "pause"]
        case 14: result = ["end_session"]
        default: result = []
        }
        if model.paused { result.append("resume") }
        return result
    }

    private func consumed(_ event: EngineEvent) {
        recorder?.consumed(event)
        guard active else { return }
        if case let .stalled(abandoned) = phase, model.state == .halted || model.state == .fatal {
            phase = .ending(abandoned: abandoned, pending: true)
            saveRun(); return
        }
        if ending {
            guard case let .ending(abandoned, _) = phase else { return }
            switch event {
            case let .commandAnswered(_, rejection):
                if let rejection, rejection != .saving, model.state == .halted || model.state == .fatal { saveRun() }
            case .rowSaved, .saveRefused, .captureStateChanged, .reviewListChanged, .captureStarted:
                phase = .ending(abandoned: abandoned, pending: false)
                continueEnding()
            default:
                continueEnding()
            }
            return
        }
        if preparing {
            switch event {
            case .fileReady:
                let names = ["River mist", "Clay ember", "Orchard shade", "Paper moon", "Copper rain", "Winter reed",
                             "Quiet bay", "Plum lantern", "Ochre cloud", "Moss ribbon", "Dawn stone", "Evening shell"]
                model.createCollection(name: "Practice drawer (developer)", rows: names.enumerated().map {
                    NewItem(code: String(format: "SC-%03d", $0.offset + 1), name: $0.element, alternateCode: nil, alternateName: nil)
                })
            case .collectionLoaded:
                phase = .running
                recorder?.append(kind: "run_started", action: InteractionRecorder.marker)
                beginStep(); if model.device == .none { model.connectDemo() }
            default: break
            }
            return
        }
        advance()
    }

    private func beginStep() {
        step += 1; lookupSelection = nil
        if [8, 12, 18].contains(step) { model.clearSelection() }
        previousSelection = model.selection
        recorder?.step = step
        recorder?.append(kind: "step_started", needed: needed(for: step, version: version))
        model.announceGuide("Step \(step) of 18. \(instruction ?? "")")
    }

    private func row(_ code: String) -> CaptureRow? { model.rows.first { $0.code == code } }
    private func advance() {
        guard active, !preparing, !ending, (1...18).contains(step) else { return }
        // Recomputed each time: the next swatch can be reported before the last one's new state.
        stranded = (step == 4 && row("SC-002")?.state == .captured && row("SC-003")?.state == .setAside) ||
            (step == 14 && model.state == .finished && model.place != .review) ||
            (step == 7 && !retaken && row("SC-005")?.state == .captured) ||
            (step == 5 && row("SC-003")?.state == .pending && model.currentRow?.code != "SC-003")
        if stranded { return }
        let done: Bool
        switch step {
        case 1: done = model.state.isCapturing && model.currentRow?.code == "SC-001"
        case 2: done = row("SC-001")?.state == .captured
        case 3: done = row("SC-002")?.state == .captured
        case 4: done = row("SC-002")?.state == .setAside
        case 5: done = row("SC-003")?.state == .setAside
        case 6: done = model.currentRow?.code == "SC-005"
        case 7: done = retaken && row("SC-005")?.state == .captured
        case 8: done = lookupSelection != nil && lookupSelection == row("SC-001")?.id
        case 9: done = row("SC-006")?.state == .captured
        case 10: done = row("SC-007")?.state == .setAside
        case 11: done = model.paused
        case 12: done = lookupSelection != nil && lookupSelection == row("SC-006")?.id
        case 13: done = row("SC-008")?.state == .captured
        case 14: done = model.place == .review
        case 15: done = row("SC-002")?.state == .captured
        case 16: done = row("SC-003")?.settled == true
        case 17: done = model.state == .finished
        case 18: done = lookupSelection != nil && lookupSelection == row("SC-002")?.id
        default: done = false
        }
        guard done else { return }
        recorder?.append(kind: "step_ended")
        if step == 18 { finish(abandoned: false) } else { beginStep() }
    }

    public func abandon() {
        guard active, !ending else { return }
        finish(abandoned: true)
    }

    private func finish(abandoned: Bool) {
        let outcome: Bool
        if case let .stalled(previous) = phase { outcome = previous }
        else {
            outcome = abandoned
            recorder?.append(kind: abandoned ? "run_abandoned" : "run_finished")
        }
        phase = .ending(abandoned: outcome, pending: false); message = "Ending the run…"
        endingDeadline?.cancel()
        endingDeadline = Task { [weak self, wait] in
            do { try await wait() } catch { return }
            guard let self, case let .ending(abandoned, _) = phase else { return }
            if model.state == .halted || model.state == .fatal { saveRun() }
            else {
                phase = .stalled(abandoned: abandoned)
                message = "The session could not be ended. Try Abandon again."
            }
        }
        continueEnding()
    }

    private func continueEnding() {
        guard case let .ending(abandoned, pending) = phase else { return }
        if model.state.isCapturing || model.state == .halted {
            if !pending {
                phase = .ending(abandoned: abandoned, pending: true)
                model.endForRecording()
            }
            return
        }
        guard !model.waitingForAnswer, model.state != .opening else { return }
        saveRun()
    }

    public func saveRun() {
        let abandoned: Bool
        switch phase {
        case let .ending(value, _), let .returned(value): abandoned = value
        default: return
        }
        endingDeadline?.cancel(); endingDeadline = nil
        phase = .saving(abandoned: abandoned); saveFailed = false
        message = "Saving the run…"
        recorder?.drain { [weak self] saved in
            guard let self else { return }
            // A start requested before Abandon may deliver after the first drain.
            if model.state.isCapturing || model.waitingForAnswer {
                phase = .ending(abandoned: abandoned, pending: false)
                continueEnding(); return
            }
            phase = .returned(abandoned: abandoned); saveFailed = !saved
            if saved, !abandoned, let number { finished.insert(number) }
            message = saved ? (abandoned ? "Run abandoned" : "Run finished") :
                "Run not saved. Try saving again, or repeat this run."
        }
    }

    public func goBack() {
        guard returning else { return }
        model.onAction = { _ in }; model.onMove = { _ in }; model.onConsumed = { _ in }
        model.actionStep = { nil }; model.beforeQuit = { $0() }
        recorder = nil; phase = .idle; message = nil; step = 0
        model.returnFromRun()
    }
}

public struct GuidedRunStrip: View {
    private let run: GuidedRun
    public init(run: GuidedRun) { self.run = run }
    public var body: some View {
        HStack(spacing: 16) {
            if run.active, let instruction = run.instruction {
                if run.step > 0 { Text("Step \(run.step) of 18").designText("label") }
                Text(instruction).designText("body")
                Spacer()
                Button("Abandon", action: run.abandon).buttonStyle(DesignButtonStyle())
                    .focusable(false).accessibilityIdentifier("seam-run.abandon")
            } else if let message = run.message {
                Text(message).designText("body")
                if run.saveFailed {
                    Button("Try saving again", action: run.saveRun).buttonStyle(DesignButtonStyle())
                        .focusable(false).accessibilityIdentifier("seam-run.save-again")
                }
                if run.returning {
                    Button("Go back to my file", action: run.goBack).buttonStyle(DesignButtonStyle())
                        .focusable(false).accessibilityIdentifier("seam-run.back")
                }
            }
        }.padding(.horizontal, 16).frame(height: 64).accessibilityElement(children: .contain).accessibilityIdentifier("seam-run.guide")
    }
}
#endif
