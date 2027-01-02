import Foundation

// Short single-frequency pulses, with ramps to avoid clicks. These are signals, not music.
// Nothing sits below 400 Hz, where laptop speakers fade out.
struct CuePCM {
    static let sampleRate = 44_100
    let samples: [Int16]

    init(_ cue: Cue) {
        let frequency: Double
        let pulses: [(Double, Double)]
        let duration: Double
        switch cue {
        case .sampleAccepted: (frequency, pulses, duration) = (1_200, [(0, 0.065)], 0.080)
        case .rowSaved: (frequency, pulses, duration) = (1_800, [(0, 0.060), (0.100, 0.060)], 0.180)
        case .pressRejected: (frequency, pulses, duration) = (420, [(0, 0.025), (0.055, 0.025), (0.110, 0.025)], 0.150)
        case .samplesDiscarded: (frequency, pulses, duration) = (950, [(0, 0.230)], 0.250)
        case .stopped: (frequency, pulses, duration) = (700, [(0, 0.160), (0.220, 0.080)], 0.330)
        }
        samples = (0..<Int(duration * Double(Self.sampleRate))).map { frame in
            let time = Double(frame) / Double(Self.sampleRate)
            guard let pulse = pulses.first(where: { time >= $0.0 && time < $0.0 + $0.1 }) else { return 0 }
            let elapsed = time - pulse.0
            let ramp = min(1, elapsed / 0.003, (pulse.1 - elapsed) / 0.003)
            return Int16(0.45 * Double(Int16.max) * ramp * sin(2 * .pi * frequency * elapsed))
        }
    }

    var wav: Data {
        var result = Data()
        func ascii(_ value: String) { result.append(contentsOf: value.utf8) }
        func integer<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { result.append(contentsOf: $0) }
        }
        ascii("RIFF"); integer(UInt32(36 + samples.count * 2)); ascii("WAVEfmt ")
        integer(UInt32(16)); integer(UInt16(1)); integer(UInt16(1))
        integer(UInt32(Self.sampleRate)); integer(UInt32(Self.sampleRate * 2))
        integer(UInt16(2)); integer(UInt16(16)); ascii("data"); integer(UInt32(samples.count * 2))
        for sample in samples { integer(sample) }
        return result
    }
}
