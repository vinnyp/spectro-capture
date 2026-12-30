import AVFoundation
import Foundation

@MainActor protocol CueAudioOutput: AnyObject {
    func play()
    func stop()
}

@MainActor private final class AudioOutput: CueAudioOutput {
    private let player: AVAudioPlayer
    init?(data: Data) {
        guard let player = try? AVAudioPlayer(data: data), player.prepareToPlay() else { return nil }
        self.player = player
    }
    func play() { player.currentTime = 0; player.play() }
    func stop() {
        guard player.isPlaying else { return }
        player.stop()
        // Stopping drops the preloaded buffers, and the next cue must not wait for them.
        player.prepareToPlay()
    }
}

@MainActor public final class SystemCuePlayer: CuePlaying {
    private let outputs: [(Cue, any CueAudioOutput)]

    public convenience init() { self.init(makeOutput: { AudioOutput(data: $0) }) }

    // The factory lets tests exercise preloading and playback without opening an audio device.
    init(makeOutput: (Data) -> (any CueAudioOutput)?) {
        outputs = Cue.allCases.compactMap { cue in
            makeOutput(CuePCM(cue).wav).map { (cue, $0) }
        }
    }

    public func play(_ cue: Cue) {
        // A failure must cut off success already sounding; never queue stale confirmations.
        for (_, output) in outputs { output.stop() }
        outputs.first { $0.0 == cue }?.1.play()
    }
}
