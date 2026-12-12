import CoreAudio
import Foundation

/// Output devices and the system default, kept current by HAL notifications.
@MainActor
final class DeviceMonitor {
    private(set) var devices: [OutputDevice] = []
    private(set) var currentUID: String?
    var onChange: () -> Void = {}
    var onServiceRestart: () -> Void = {}

    private var systemListeners: [HALListener] = []
    private var rateListeners: [AudioObjectID: HALListener] = [:]
    private var pendingRefresh: Task<Void, Never>?

    init() {
        listen()
        refresh()
    }

    /// Makes a device the system default. The app follows the default, so this is also how it switches.
    func select(uid: String) throws {
        let id = try HAL.device(uid: uid)
        try HAL.set(HAL.system, kAudioHardwarePropertyDefaultOutputDevice, to: id)
    }

    private func listen() {
        systemListeners = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].map {
            HALListener(HAL.system, $0) { [weak self] in self?.scheduleRefresh() }
        }
        systemListeners.append(
            HALListener(HAL.system, kAudioHardwarePropertyServiceRestarted) { [weak self] in
                guard let self else { return }
                // coreaudiod forgot every listener and object ID.
                rateListeners = [:]
                listen()
                refresh()
                onServiceRestart()
            })
    }

    /// Plugging in a device fires several notifications in a row; settle before acting.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func refresh() {
        let found = ((try? HAL.ids(HAL.system, kAudioHardwarePropertyDevices)) ?? []).compactMap { id in
            Self.describe(id).map { (id, $0) }
        }
        let newDevices = found.map(\.1).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let defaultID = try? HAL.value(
            HAL.system, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(kAudioObjectUnknown))
        let newUID = found.first { $0.0 == defaultID }?.1.uid

        let ids = Set(found.map(\.0))
        rateListeners = rateListeners.filter { ids.contains($0.key) }
        for id in ids where rateListeners[id] == nil {
            rateListeners[id] = HALListener(id, kAudioDevicePropertyNominalSampleRate) { [weak self] in
                self?.scheduleRefresh()
            }
        }

        guard newDevices != devices || newUID != currentUID else { return }
        devices = newDevices
        currentUID = newUID
        onChange()
    }

    private static func describe(_ id: AudioObjectID) -> OutputDevice? {
        guard
            let streams = try? HAL.ids(id, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput),
            !streams.isEmpty,
            (try? HAL.value(id, kAudioDevicePropertyIsHidden, default: UInt32(0))) != 1,
            (try? HAL.value(
                id, kAudioDevicePropertyDeviceCanBeDefaultDevice,
                scope: kAudioObjectPropertyScopeOutput, default: UInt32(0))) == 1,
            let uid = HAL.string(id, kAudioDevicePropertyDeviceUID),
            !uid.hasPrefix(TapSession.aggregateUIDPrefix)
        else { return nil }
        return OutputDevice(
            uid: uid,
            name: HAL.string(id, kAudioObjectPropertyName) ?? "Unknown device",
            modelUID: HAL.string(id, kAudioDevicePropertyModelUID),
            transport: .init((try? HAL.value(id, kAudioDevicePropertyTransportType, default: UInt32(0))) ?? 0),
            sampleRate: (try? HAL.value(id, kAudioDevicePropertyNominalSampleRate, default: Float64(0))) ?? 0)
    }
}
