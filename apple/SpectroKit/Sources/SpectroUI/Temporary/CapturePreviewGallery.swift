#if DEBUG
import Foundation
import SpectroCore
import SwiftUI
import SystemSeams

enum CapturePreviewScenario: String, CaseIterable {
    case place, opening, ready, connecting, connected, resume, waiting, scanning, review, retaken, reviewFive, saving, halted, finished, quitting, fatal
    case batteryBlocked, storageBlocked, calibrationBlocked, warnings, muted
    case missing, notOurs, newerFormat, damaged, noPermission, noRoom, secondCopyRunning
    case lockUnavailable, logFromAnotherFile, nameTaken, placeGone, busy, other
    case createNoRoom, createNoPermission, createGone, createNameTaken, createOther

    @MainActor func model() -> CaptureModel {
        let suite = "CapturePreview.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = CaptureModel(engine: PreviewEngine(), facts: PreviewFacts(), cues: PreviewFeedback(),
            announcements: PreviewFeedback(), home: URL(fileURLWithPath: "/Users/cataloger"),
            support: FileManager.default.temporaryDirectory, defaults: defaults)
        if self == .place { return model }
        if self == .opening { model.openOther(URL(fileURLWithPath: "/tmp/synthetic.sqlite")); return model }
        let reasons: [Self: FileReason] = [.missing: .missing, .notOurs: .notOurs, .newerFormat: .newerFormat,
            .damaged: .damaged, .noPermission: .noPermission, .noRoom: .noRoom, .secondCopyRunning: .secondCopyRunning,
            .lockUnavailable: .lockUnavailable, .logFromAnotherFile: .logFromAnotherFile, .nameTaken: .nameTaken,
            .placeGone: .placeGone, .busy: .busy, .other: .other]
        if let reason = reasons[self] { model.consume(.fileRefused(path: "/tmp/synthetic.sqlite", reason: reason)); return model }
        let creation: [Self: FileReason] = [.createNoRoom: .noRoom, .createNoPermission: .noPermission,
            .createGone: .placeGone, .createNameTaken: .nameTaken, .createOther: .other]
        if let reason = creation[self] { model.consume(.createRefused(reason: reason)); return model }
        model.consume(.fileReady(path: "/tmp/synthetic.sqlite", collections: [
            CollectionSummary(id: 1, name: "Studio samples", total: 12, captured: 2, resumeAvailable: self == .resume)]))
        let color = RowColor(l: 43.5, a: -15.5, b: -19.2, c: 24.7, h: 231.1, xyz: [12, 14, 24], outsideSrgb: false)
        let collection = SpectroCore.Collection(id: 1, name: "Studio samples", samplesPerRow: self == .reviewFive ? 5 : 3,
            scanMode: "M0", illuminant: "D50", observer: "2", rememberedItemId: 3)
        let vivid = RowColor(l: 55, a: 84, b: 66, c: 106.8, h: 38.2, xyz: [60, 30, 5], outsideSrgb: true)
        let finished = self == .finished
        let rows: [LoadedRow] = (1...12).map { index in
            let code = "B-" + String(format: "%03d", index)
            let name = index == 3 ? "Harbor Slate" : "Synthetic swatch \(index)"
            let state: ItemState = finished || index < 3 ? .captured : index == 12 ? .setAside : .pending
            let value = state == .captured ? (index == 2 ? vivid : color) : nil
            return LoadedRow(id: Int64(index), position: Int64(index), code: code, name: name, state: state, color: value)
        }
        model.consume(.collectionLoaded(collection: collection, rows: rows, resumeAvailable: self == .resume))
        if self == .ready || self == .resume { return model }
        model.connectDemo()
        if self == .connecting {
            model.consume(.connecting(connection: 1, operation: 1))
            return model
        }
        model.consume(.connected(connection: 1, state: DeviceState(identity: DeviceIdentity(kind: .simulated,
            model: "Demo Device", serial: "DEMO-0001", firmware: nil), batteryPercent: 100, calibration: .notDue, modes: [.m0])))
        if self == .connected { return model }
        if [.batteryBlocked, .storageBlocked, .calibrationBlocked, .warnings, .muted].contains(self) {
            model.consume(.preflightReport(report: PreflightReport(battery: self == .batteryBlocked ? .block : self == .warnings ? .warn : .pass,
                calibration: self == .calibrationBlocked ? .block : self == .warnings ? .unknown : .pass,
                authorization: .notApplicableSimulated, storage: self == .storageBlocked ? .block : .pass, mutedAudio: self == .muted)))
            return model
        }
        model.consume(.captureStarted(session: 1, collection: 1, resumed: false, currentRow: 3, samplesNeeded: self == .reviewFive ? 5 : 3))
        model.consume(.sampleAccepted(row: 3, index: 1, color: color, accepted: 1, needed: self == .reviewFive ? 5 : 3))
        if [.review, .retaken, .reviewFive].contains(self) {
            let colors = [color, vivid, RowColor(l: 70, a: -20, b: 40, c: 44.7, h: 116.6,
                xyz: [35, 40, 20], outsideSrgb: false), vivid, color]
            let count: UInt8 = self == .reviewFive ? 5 : 3
            for index: UInt8 in 2...count {
                model.consume(.sampleAccepted(row: 3, index: index, color: colors[Int(index) - 1], accepted: index, needed: count))
            }
            if self == .retaken { model.consume(.sampleRetaken(row: 3, index: 2, accepted: 2, needed: 3)) }
        }
        switch self {
        case .scanning: model.consume(.triggerAccepted(connection: 1, operation: 1))
        case .saving: model.consume(.savingRow(row: 3))
        case .halted: model.consume(.halted(cause: .disconnected))
        case .finished: model.consume(.captureComplete(collection: 1, captured: 12, elapsedMs: 72000, chainCaptured: 10))
        case .quitting: model.requestQuit { _ in }
        case .fatal: model.consume(.fatal)
        default: break
        }
        return model
    }
}

@MainActor private final class PreviewEngine: CaptureEngineCalling {
    func createFile(path: String, lock: String) throws {}
    func openFile(path: String, lock: String) throws {}
    func connect(device: String, initiator: Initiator) throws {}
    func disconnect() throws {}
    func startCapture(collection: Int64, facts: ShellFacts) throws {}
    func saveRow(row: Int64) throws {}
    func retakeSample(row: Int64, index: UInt8) throws {}
    func trigger(row: Int64) throws {}
    func loadCollection(id: Int64) throws {}
    func createCollection(name: String, rows: [NewItem]) throws {}
    func systemWillSleep() throws {}
    func prepareToQuit() throws {}
}
private struct PreviewFacts: MachineFacts {
    func freeBytes(at url: URL) -> UInt64? { 2_000_000_000 }
    func outputMuted() -> Bool? { false }
}
@MainActor private struct PreviewFeedback: CuePlaying, Announcing {
    func play(_ cue: Cue) {}
    func announce(_ text: String, interrupting: Bool) {}
}

struct CapturePreviewGallery: View {
    let scenario: CapturePreviewScenario
    @State private var model: CaptureModel
    init(_ scenario: CapturePreviewScenario) {
        self.scenario = scenario
        _model = State(initialValue: scenario.model())
    }
    var body: some View { CaptureRootView(model: model).frame(width: 1100, height: 760) }
}
private struct CaptureGalleryBrowser: View {
    @State private var scenario = CapturePreviewScenario.waiting
    var body: some View {
        VStack {
            Picker("Screen state", selection: $scenario) {
                ForEach(CapturePreviewScenario.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }.padding()
            CapturePreviewGallery(scenario).id(scenario)
        }
    }
}
#Preview("Capture light") { CaptureGalleryBrowser().environment(\.colorScheme, .light) }
#Preview("Capture dark") { CaptureGalleryBrowser().environment(\.colorScheme, .dark) }
#endif
