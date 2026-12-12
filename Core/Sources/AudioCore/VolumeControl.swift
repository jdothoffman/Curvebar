import AudioToolbox
import CoreAudio

/// The Mac's own volume and mute for one output device: the same controls as the volume keys.
@MainActor
final class VolumeControl {
    /// nil when the device has no volume the Mac can set, as with most displays.
    private(set) var level: Double?
    private(set) var isMuted: Bool?
    var onChange: () -> Void = {}

    private static let volume = AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    private static let mute = AudioObjectPropertySelector(kAudioDevicePropertyMute)
    private static let scope = AudioObjectPropertyScope(kAudioObjectPropertyScopeOutput)

    private let device: AudioObjectID
    private let hasVolume: Bool
    private let hasMute: Bool
    private var listeners: [HALListener] = []
    private var lastSet = ContinuousClock.now - .seconds(1)
    private var settle: Task<Void, Never>?

    init(uid: String) throws {
        device = try HAL.device(uid: uid)
        hasVolume = HAL.isSettable(device, Self.volume, scope: Self.scope)
        hasMute = HAL.isSettable(device, Self.mute, scope: Self.scope)
        read()
        listeners = [(Self.volume, hasVolume), (Self.mute, hasMute)].filter(\.1).map { selector, _ in
            HALListener(device, selector, scope: Self.scope) { [weak self] in self?.deviceChanged() }
        }
    }

    func setLevel(_ newValue: Double) throws {
        guard hasVolume else { return }
        try HAL.set(device, Self.volume, scope: Self.scope, to: Float32(newValue))
        level = newValue
        lastSet = .now
        // Like the volume keys: turning it up ends a mute.
        if isMuted == true, newValue > 0 { try setMuted(false) }
    }

    func setMuted(_ newValue: Bool) throws {
        guard hasMute else { return }
        try HAL.set(device, Self.mute, scope: Self.scope, to: UInt32(newValue ? 1 : 0))
        isMuted = newValue
        lastSet = .now
    }

    /// Bluetooth confirms late and in coarse steps, which would tug at a slider mid-drag. Wait that out.
    private func deviceChanged() {
        settle?.cancel()
        guard ContinuousClock.now - lastSet < .milliseconds(300) else { return refresh() }
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.refresh() }
        }
    }

    private func refresh() {
        read()
        onChange()
    }

    private func read() {
        level = hasVolume
            ? (try? HAL.value(device, Self.volume, scope: Self.scope, default: Float32(0))).map(Double.init) : nil
        isMuted = hasMute
            ? (try? HAL.value(device, Self.mute, scope: Self.scope, default: UInt32(0))).map { $0 != 0 } : nil
    }
}
