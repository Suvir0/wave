import CoreAudio
import Foundation
import Observation

public struct Speaker: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case builtIn, airPlay, bluetooth, display, other }
    /// Stays the same between connections, unlike the system's own number.
    public var id: String
    public var name: String, kind: Kind
    var device: AudioObjectID
}

/// The Mac's sound outputs. Tidal follows the one the Mac uses, so changing it here moves the music.
@MainActor @Observable
public final class Speakers {
    public private(set) var all: [Speaker] = []
    public private(set) var current: Speaker?
    /// How far behind the current speaker says it plays, in seconds.
    public private(set) var delay: TimeInterval = 0
    @ObservationIgnored public var onChange: () -> Void = {}
    @ObservationIgnored private var watched: AudioObjectID = 0
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var again: Task<Void, Never>?
    private nonisolated static let system = AudioObjectID(kAudioObjectSystemObject)
    private nonisolated static let output = kAudioObjectPropertyScopeOutput

    public init() {}

    public func start() {
        guard !isStarted else { return }; isStarted = true
        let tell: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } }
        listener = tell
        for s in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] { var a = Self.address(s); AudioObjectAddPropertyListenerBlock(Self.system, &a, .main, tell) }
        refresh()
    }
    public func use(_ s: Speaker) {
        var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice), id = s.device
        guard AudioObjectSetPropertyData(Self.system, &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id) == noErr else { return refresh() }
        refresh()
    }
    /// Speakers settle on their delay shortly after they connect or start, so it's read again a little later.
    private func changed() {
        refresh(); again?.cancel()
        again = Task { [weak self] in for wait in [1.0, 3.0] { try? await Task.sleep(for: .seconds(wait)); if Task.isCancelled { return }; self?.refresh() } }
    }
    public func refresh() {
        let found = Self.ids(Self.system, kAudioHardwarePropertyDevices).compactMap(Self.speaker)
        let id = Self.number(Self.system, kAudioHardwarePropertyDefaultOutputDevice)
        let now = found.first { $0.device == id } ?? Self.speaker(id)
        watch(id)
        let late = now?.kind == .airPlay ? Self.delay(id) : 0
        let same = now == current && abs(late - delay) < 0.005
        if found != all { all = found }
        guard !same else { return }
        current = now; delay = late; onChange()
    }
    private func watch(_ id: AudioObjectID) {
        guard id != watched, let listener else { return }
        let wanted = [Self.address(kAudioDevicePropertyLatency, Self.output), Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere), Self.address(kAudioDevicePropertyNominalSampleRate)]
        for var a in wanted {
            if watched != 0 { AudioObjectRemovePropertyListenerBlock(watched, &a, .main, listener) }
            if id != 0 { AudioObjectAddPropertyListenerBlock(id, &a, .main, listener) }
        }
        watched = id
    }

    // MARK: Asking the system
    private nonisolated static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain) }
    private static func read<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ start: T) -> T {
        var a = address(s, scope), v = start, n = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == noErr ? v : start
    }
    private static func number(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32 { read(o, s, scope, 0) }
    private static func text(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
        var a = address(s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard withUnsafeMutablePointer(to: &v, { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) }) == noErr else { return nil }
        return v?.takeRetainedValue() as String?
    }
    private static func ids(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(s, scope), n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var v = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : []
    }
    private static func speaker(_ id: AudioObjectID) -> Speaker? {
        guard id != 0, !ids(id, kAudioDevicePropertyStreams, output).isEmpty, number(id, kAudioDevicePropertyIsHidden) == 0, let uid = text(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let kind: Speaker.Kind = switch number(id, kAudioDevicePropertyTransportType) {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeAirPlay: .airPlay
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: .display
        default: .other
        }
        return Speaker(id: uid, name: text(id, kAudioObjectPropertyName) ?? "Speaker", kind: kind, device: id)
    }
    private static func delay(_ id: AudioObjectID) -> TimeInterval {
        let stream = ids(id, kAudioDevicePropertyStreams, output).first.map { number($0, kAudioStreamPropertyLatency) } ?? 0
        let frames = [kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset, kAudioDevicePropertyBufferFrameSize].map { number(id, $0, output) } + [stream]
        return seconds(frames: frames, rate: read(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0.0))
    }
    /// Nonsense from a driver counts as no delay.
    nonisolated static func seconds(frames: [UInt32], rate: Double) -> TimeInterval {
        guard rate > 0 else { return 0 }
        let s = Double(frames.reduce(UInt64(0)) { $0 + UInt64($1) }) / rate
        return s < 10 ? s : 0
    }
}
