import CoreAudio
import Foundation

public struct SystemMachineFacts: MachineFacts {
    public init() {}

    public func freeBytes(at url: URL) -> UInt64? {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path),
              let values = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
              let bytes = values[.systemFreeSize] as? NSNumber else { return nil }
        return bytes.uint64Value
    }

    public func outputMuted() -> Bool? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return Self.outputMuted(device: device)
    }

    static func outputMuted(device: AudioDeviceID) -> Bool? {
        guard device != kAudioObjectUnknown else { return nil }
        func read<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement, into value: inout T) -> Bool {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
            var size = UInt32(MemoryLayout<T>.size)
            return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
        }
        var mute: UInt32 = 0
        let hasMute = read(kAudioDevicePropertyMute, kAudioObjectPropertyElementMain, into: &mute)
        if hasMute && mute != 0 { return true }
        var volume: Float32 = 0
        if read(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain, into: &volume) {
            return volume == 0
        }
        // Devices may expose only per-channel levels. All channels must be readable.
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
              Int(size) >= MemoryLayout<AudioBufferList>.size else { return nil }
        let storage = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, storage) == noErr else { return nil }
        let buffers = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to: AudioBufferList.self))
        let channels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard channels > 0 else { return nil }
        var allZero = true
        for channel in 1...channels {
            var channelMute: UInt32 = 0
            if read(kAudioDevicePropertyMute, UInt32(channel), into: &channelMute), channelMute != 0 { continue }
            guard read(kAudioDevicePropertyVolumeScalar, UInt32(channel), into: &volume) else { return nil }
            allZero = allZero && volume == 0
        }
        return allZero
    }
}
