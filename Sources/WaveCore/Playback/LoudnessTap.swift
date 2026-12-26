import Accelerate
import CoreAudio
import Foundation

/// Reports how loud one app is, ten times a second. The sound itself is measured and dropped straight away.
///
/// macOS asks the person before the first use. If they say no, it hands over silence instead of an error.
public final class LoudnessTap: @unchecked Sendable {
    // Starting can wait for the person's answer, so it never happens on the main thread. Everything below belongs to `control`.
    private let control = DispatchQueue(label: "local.wave.loudness"), sound = DispatchQueue(label: "local.wave.loudness.sound", qos: .utility)
    private var tap = AudioObjectID(0), device = AudioObjectID(0), proc: AudioDeviceIOProcID?
    public init() {}

    public func start(app: String, _ heard: @escaping @Sendable (_ power: Double, _ at: Date) -> Void) {
        control.async { [self] in close(); if !open(app, heard) { close() } }
    }
    public func stop() { control.async { [self] in close() } }

    private func open(_ app: String, _ heard: @escaping @Sendable (Double, Date) -> Void) -> Bool {
        let players = Self.processes(of: app)
        guard !players.isEmpty else { return false }
        let what = CATapDescription(monoMixdownOfProcesses: players)
        what.name = "Wave waveform"; what.isPrivate = true; what.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(what, &tap) == noErr else { return false }
        var format = AudioStreamBasicDescription(), n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size), a = Self.address(kAudioTapPropertyFormat)
        guard AudioObjectGetPropertyData(tap, &a, 0, nil, &n, &format) == noErr, format.mSampleRate > 0, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else { return false }
        let holder: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Wave waveform", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: what.uuid.uuidString, kAudioSubTapDriftCompensationKey: false]],
        ]
        guard AudioHardwareCreateAggregateDevice(holder as CFDictionary, &device) == noErr else { return false }
        let count = Count(window: format.mSampleRate / 10)
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, device, sound, { _, input, _, _, _ in
            if let power = count.add(input) { heard(power, .now) }
        }) == noErr else { return false }
        return AudioDeviceStart(device, proc) == noErr
    }
    private func close() {
        if device != 0 {
            if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
        proc = nil; device = 0; tap = 0
    }
    /// Used only on the sound queue.
    private final class Count: @unchecked Sendable {
        private let window: Double
        private var sum = 0.0, frames = 0.0
        init(window: Double) { self.window = window }
        func add(_ input: UnsafePointer<AudioBufferList>) -> Double? {
            for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let d = b.mData else { continue }
                let n = Int(b.mDataByteSize) / MemoryLayout<Float>.size
                guard n > 0 else { continue }
                var mean: Float = 0
                vDSP_measqv(d.assumingMemoryBound(to: Float.self), 1, &mean, vDSP_Length(n))
                sum += Double(mean) * Double(n); frames += Double(n) / Double(max(1, b.mNumberChannels)); channels = Double(max(1, b.mNumberChannels))
            }
            guard frames >= window else { return nil }
            defer { sum = 0; frames = 0 }
            return sum / (frames * channels)
        }
        private var channels = 1.0
    }

    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain) }
    /// Tidal plays through a helper, whose name starts with the app's own.
    private static func processes(of app: String) -> [AudioObjectID] {
        var a = address(kAudioHardwarePropertyProcessObjectList), n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &all) == noErr else { return [] }
        return all.filter { id in
            var a = address(kAudioProcessPropertyBundleID), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard withUnsafeMutablePointer(to: &v, { AudioObjectGetPropertyData(id, &a, 0, nil, &n, $0) }) == noErr, let name = v?.takeRetainedValue() as String? else { return false }
            return name == app || name.hasPrefix(app + ".")
        }
    }
}
