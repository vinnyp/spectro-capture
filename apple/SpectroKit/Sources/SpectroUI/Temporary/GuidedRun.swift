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
    public private(set) var active = false
    public private(set) var returning = false
    /// Kept between launches, because the six runs need not happen in one sitting.
    public private(set) var finished: Set<Int> { didSet { defaults.set(finished.sorted(), forKey: Self.finishedKey) } }
    static let finishedKey = "SpectroCapture.seamRunsFinished"
    private let defaults: UserDefaults
    public private(set) var message: String?
    public private(set) var number: Int?
    public var instruction: String? { (1...18).contains(step) ? Self.instructions[step - 1] : nil }
    public var canStart: Bool { !active && !returning && model.canSwitchSeamVersion && !model.waitingForAnswer && model.state != .opening }
    private let model: CaptureModel
    private let home: URL
    private let now: () -> ContinuousClock.Instant
    private let date: () -> Date
    @ObservationIgnored private var recorder: InteractionRecorder?
    private var preparing = false
    private var retaken = false
    private var lookupSelection: Int64?
    private var previousSelection: Int64?
    private var ending = false

    public init(model: CaptureModel, home: URL, defaults: UserDefaults,
                now: @escaping () -> ContinuousClock.Instant = { .now }, date: @escaping () -> Date = Date.init) {
        self.model = model; self.home = home; self.defaults = defaults
        finished = Set(defaults.array(forKey: Self.finishedKey) as? [Int] ?? []); self.now = now; self.date = date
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
            self.number = number; self.version = version; active = true; preparing = true
            message = nil; step = 0; ending = false; retaken = false
            let recorder = InteractionRecorder(model: model, version: version, now: now)
            self.recorder = recorder
            model.actionStep = { [weak self] in self?.step }
            model.onAction = { [weak self, weak recorder] press in
                guard let self, let recorder, active, !ending else { return }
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
                if model.state.isCapturing && !model.paused { model.pauseForRecording() }
                recorder.drain(done)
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
        guard active, !ending else { return }
        if preparing {
            switch event {
            case .fileReady:
                let names = ["River mist", "Clay ember", "Orchard shade", "Paper moon", "Copper rain", "Winter reed",
                             "Quiet bay", "Plum lantern", "Ochre cloud", "Moss ribbon", "Dawn stone", "Evening shell"]
                model.createCollection(name: "Practice drawer (developer)", rows: names.enumerated().map {
                    NewItem(code: String(format: "SC-%03d", $0.offset + 1), name: $0.element, alternateCode: nil, alternateName: nil)
                })
            case .collectionLoaded:
                preparing = false
                recorder?.append(kind: "run_started", action: InteractionRecorder.marker)
                beginStep(); model.connectDemo()
            default: break
            }
            return
        }
        advance()
    }

    private func beginStep() {
        step += 1; lookupSelection = nil; previousSelection = model.selection
        recorder?.step = step
        recorder?.append(kind: "step_started", needed: needed(for: step, version: version))
        model.announceGuide("Step \(step) of 18. \(instruction ?? "")")
    }

    private func row(_ code: String) -> CaptureRow? { model.rows.first { $0.code == code } }
    private func advance() {
        guard active, !preparing, !ending, (1...18).contains(step) else { return }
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
        ending = true
        recorder?.append(kind: abandoned ? "run_abandoned" : "run_finished")
        if model.state.isCapturing || model.state == .halted { model.end() }
        recorder?.drain { [weak self] in
            guard let self else { return }
            active = false; returning = true
            if !abandoned, let number { finished.insert(number) }
            message = abandoned ? "Run abandoned" : "Run finished"
        }
    }

    public func goBack() {
        guard returning else { return }
        model.onAction = { _ in }; model.onMove = { _ in }; model.onConsumed = { _ in }
        model.actionStep = { nil }; model.beforeQuit = { $0() }
        recorder = nil; returning = false; message = nil; step = 0
        model.returnFromRun()
    }
}

public struct GuidedRunStrip: View {
    private let run: GuidedRun
    public init(run: GuidedRun) { self.run = run }
    public var body: some View {
        HStack(spacing: 16) {
            if run.active, let instruction = run.instruction {
                Text("Step \(run.step) of 18").designText("label")
                Text(instruction).designText("body")
                Spacer()
                Button("Abandon", action: run.abandon).buttonStyle(DesignButtonStyle())
                    .focusable(false).accessibilityIdentifier("seam-run.abandon")
            } else if let message = run.message {
                Text(message).designText("body")
                if run.returning {
                    Button("Go back to my file", action: run.goBack).buttonStyle(DesignButtonStyle())
                        .focusable(false).accessibilityIdentifier("seam-run.back")
                }
            }
        }.padding(.horizontal, 16).frame(height: 64).accessibilityElement(children: .contain).accessibilityIdentifier("seam-run.guide")
    }
}
#endif
