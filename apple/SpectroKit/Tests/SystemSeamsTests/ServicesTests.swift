import AppKit
import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import SystemSeams
import SystemSeamsTesting

@Test func renderedCuesAreDistinctSignals() throws {
    let expected: [(Cue, Double, Double, Int)] = [
        (.sampleAccepted, 0.080, 1_200, 1), (.rowSaved, 0.180, 1_800, 2),
        (.pressRejected, 0.150, 420, 3), (.stopped, 0.330, 700, 2),
        (.samplesDiscarded, 0.250, 950, 1),
    ]
    var signatures: [(Double, Double, [Bool])] = []
    for (cue, duration, frequency, pulseCount) in expected {
        let pcm = CuePCM(cue)
        let samples = pcm.samples.map(Double.init)
        let rate = Double(CuePCM.sampleRate)
        #expect(abs(Double(samples.count) / rate - duration) < 1 / rate)
        #expect(Double(samples.count) / rate < 0.4)
        #expect(samples.allSatisfy { abs($0) < Double(Int16.max) })
        let first = try #require(samples.firstIndex { abs($0) > 100 })
        #expect(Double(first) / rate < 0.010)
        // Measure the dominant frequency independently with a narrow DFT sweep.
        let candidates = stride(from: 100.0, through: 2_100.0, by: 10.0)
        let dominant = try #require(candidates.max { power(samples, at: $0, rate: rate) < power(samples, at: $1, rate: rate) })
        #expect(abs(dominant - frequency) <= 10)
        let block = Int(rate * 0.005)
        let envelope = stride(from: 0, to: samples.count, by: block).map { start in
            samples[start..<min(start + block, samples.count)].contains { abs($0) > 500 }
        }
        let starts = envelope.indices.filter { envelope[$0] && ($0 == 0 || !envelope[$0 - 1]) }
        #expect(starts.count == pulseCount)
        #expect(pcm.wav.prefix(4) == Data("RIFF".utf8))
        #expect(pcm.wav.count == 44 + samples.count * 2)
        signatures.append((duration, dominant, envelope))
    }
    for a in signatures.indices {
        for b in signatures.indices where b > a {
            #expect(abs(signatures[a].0 - signatures[b].0) >= 0.02)
            #expect(abs(signatures[a].1 - signatures[b].1) >= 200)
            #expect(signatures[a].2 != signatures[b].2)
        }
    }
}

private func power(_ samples: [Double], at frequency: Double, rate: Double) -> Double {
    var real = 0.0, imaginary = 0.0
    for (index, value) in samples.enumerated() {
        let angle = 2 * Double.pi * frequency * Double(index) / rate
        real += value * cos(angle); imaginary += value * sin(angle)
    }
    return real * real + imaginary * imaginary
}

@MainActor private final class SilentOutput: CueAudioOutput {
    var plays = 0
    var stops = 0
    func play() { plays += 1 }
    func stop() { stops += 1 }
}

@Test @MainActor func playbackUsesOnlyPreloadedOutputsAndPreemptsSuccess() {
    var loaded: [Data] = []
    var outputs: [SilentOutput] = []
    let player = SystemCuePlayer { data in
        loaded.append(data)
        let output = SilentOutput(); outputs.append(output); return output
    }
    #expect(loaded == Cue.allCases.map { CuePCM($0).wav })
    player.play(.sampleAccepted)
    player.play(.stopped)
    #expect(loaded.count == 5)
    #expect(outputs.map(\.plays) == [1, 0, 0, 1, 0])
    #expect(outputs.allSatisfy { $0.stops == 2 })
    let unavailable = SystemCuePlayer { _ in nil }
    for cue in Cue.allCases { unavailable.play(cue) }
}

@Test func machineFactsReadRealVolumeAndRejectMissingPath() throws {
    let facts = SystemMachineFacts()
    let folder = FileManager.default.temporaryDirectory
    let bytes = try #require(facts.freeBytes(at: folder))
    #expect(bytes > 1_000_000)
    #expect(bytes < UInt64.max / 2)
    #expect(facts.freeBytes(at: folder.appendingPathComponent(UUID().uuidString)) == nil)
    #expect(facts.freeBytes(at: URL(string: "https://example.invalid")!) == nil)
    #expect(SystemMachineFacts.outputMuted(device: AudioDeviceID(kAudioObjectUnknown)) == nil)
    #expect(SystemMachineFacts.outputMuted(device: AudioDeviceID.max) == nil)
}

@Test @MainActor func doublesRecordRealTimesAndReplaceSleepCallback() {
    let cues = RecordingCuePlayer(), announcements = RecordingAnnouncer(), sleep = ManualSleep()
    let before = ContinuousClock.now
    cues.play(.rowSaved)
    announcements.announce("Saved", interrupting: false)
    announcements.announce("Stopped", interrupting: true)
    #expect(cues.records.map(\.cue) == [.rowSaved])
    #expect(cues.records[0].time >= before)
    #expect(announcements.records.map(\.text) == ["Saved", "Stopped"])
    #expect(announcements.records.map(\.interrupting) == [false, true])
    #expect(announcements.records[0].time >= before)
    #expect(announcements.records[1].time >= announcements.records[0].time)
    var calls = 0
    sleep.onWillSleep { calls += 100 }
    sleep.onWillSleep { calls += 1 }
    sleep.sendWillSleep()
    #expect(calls == 1)
    let facts = FixedMachineFacts(freeBytes: nil, outputMuted: nil)
    #expect(facts.freeBytes(at: URL(filePath: "/")) == nil)
    #expect(facts.outputMuted() == nil)
    let muted = FixedMachineFacts(freeBytes: 42, outputMuted: true)
    #expect(muted.freeBytes(at: URL(filePath: "/")) == 42)
    #expect(muted.outputMuted() == true)
}

@Test @MainActor func workspaceSleepNotificationIsObservedWithoutRetainingService() {
    var observer: SystemSleepObserver? = SystemSleepObserver()
    weak let weakObserver = observer
    var calls = 0
    observer?.onWillSleep { calls += 1 }
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
    #expect(calls == 1)
    observer = nil
    #expect(weakObserver == nil)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
    #expect(calls == 1)
}

@Test @MainActor func cueWAVsAreAcceptedByTheSystemDecoder() throws {
    for cue in Cue.allCases {
        let pcm = CuePCM(cue)
        let player = try AVAudioPlayer(data: pcm.wav)
        #expect(abs(player.duration - Double(pcm.samples.count) / Double(CuePCM.sampleRate)) < 1 / Double(CuePCM.sampleRate))
    }
}

@Test @MainActor func announcerPostsTextElementAndPriority() {
    var posts = 0
    let announcer = SystemAnnouncer { element, notification, info in
        #expect((element as? NSApplication) === NSApplication.shared)
        #expect(notification == .announcementRequested)
        #expect(info[.announcement] as? String == (posts == 0 ? "Saved" : "Stopped"))
        #expect(info[.priority] as? Int == (posts == 0 ? NSAccessibilityPriorityLevel.low : .high).rawValue)
        posts += 1
    }
    announcer.announce("Saved", interrupting: false)
    announcer.announce("Stopped", interrupting: true)
    #expect(posts == 2)
}
