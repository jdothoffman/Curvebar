import AppKit
import Observation
import OSLog

private let log = Logger(subsystem: "app.curvebar", category: "controller")

/// The one object the UI talks to. Follows the system's default output and keeps the engine matched to it.
@MainActor
@Observable
public final class AudioController {
    public enum Status: Equatable {
        case off
        /// EQ is on for the first time. It starts once the user has read why macOS will ask for permission.
        case needsExplanation
        case starting
        /// The tap runs but has only delivered silence: nothing is playing, or permission is missing.
        case waitingForAudio
        case running
        case failed(String)
    }

    private struct Target: Equatable {
        let uid: String
        let sampleRate: Double
    }

    public private(set) var devices: [OutputDevice] = []
    public private(set) var current: OutputDevice?
    public private(set) var status = Status.off
    public private(set) var userPresets: [Preset] = []
    public private(set) var renderer: Renderer?
    /// The Mac's volume for the current device, 0...1. nil if only the device itself can change it.
    public private(set) var volume: Double?
    public private(set) var isMuted: Bool?

    /// The current device's profile. Edits are heard immediately and saved.
    public var profile: DeviceProfile? {
        didSet {
            guard let profile, let current, profile != oldValue, !isLoading else { return }
            store.setProfile(profile, for: current)
            if !isRestoring, let oldValue, !profile.hasSameCurve(as: oldValue) {
                histories[current.uid, default: EditHistory()].record(oldValue, merging: isAdjusting)
            }
            if profile.settings != oldValue?.settings {
                isBypassed = false
                pushSettings()
            }
            if profile.isEnabled != oldValue?.isEnabled {
                isBypassed = false
                reconcile()
            }
        }
    }

    /// Set while a handle or slider is being dragged, so the whole drag is undone in one step.
    public var isAdjusting = false {
        didSet {
            guard !isAdjusting, oldValue, let current, let profile else { return }
            histories[current.uid]?.endMerging(at: profile)
        }
    }

    /// For each device UID, until the app quits.
    private var histories: [String: EditHistory] = [:]

    /// Plays the original sound, as loud as the curve makes it, so the two can be compared. The engine keeps running, so
    /// switching is instant. Not saved. Any edit ends it, since an edit should be heard.
    public var isBypassed = false {
        didSet { if isBypassed != oldValue, !isLoading { pushSettings() } }
    }

    @ObservationIgnored private let monitor = DeviceMonitor()
    @ObservationIgnored private let store: ProfileStore
    @ObservationIgnored private let engine = TapEngine()
    @ObservationIgnored private var volumeControl: VolumeControl?
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private var target: Target?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Set once the tap has delivered sound, which proves permission, so later starts skip the wait. Cleared if
    /// the tap goes deaf.
    @ObservationIgnored private var captureWorks = false

    public init(directory: URL) {
        store = ProfileStore(directory: directory)
        userPresets = store.presets
        monitor.onChange = { [weak self] in self?.devicesChanged() }
        monitor.onServiceRestart = { [weak self] in
            self?.connectVolume()
            self?.reconcile(force: true)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile(force: true) }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.saveNow() }
        }
        devicesChanged()
    }

    public var canUndo: Bool { current.flatMap { histories[$0.uid] }?.undoSteps.isEmpty == false }

    public var canRedo: Bool { current.flatMap { histories[$0.uid] }?.redoSteps.isEmpty == false }

    public func undo() { restore { $0.undo(from: $1) } }

    public func redo() { restore { $0.redo(from: $1) } }

    private func restore(_ step: (inout EditHistory, DeviceProfile) -> DeviceProfile?) {
        guard !isAdjusting, let current, let profile, var history = histories[current.uid],
            var restored = step(&history, profile)
        else { return }
        histories[current.uid] = history
        restored.isEnabled = profile.isEnabled
        isRestoring = true
        self.profile = restored
        isRestoring = false
    }

    public func select(_ device: OutputDevice) {
        do {
            try monitor.select(uid: device.uid)
        } catch {
            log.error("Switching output failed: \(error.localizedDescription)")
            NSSound.beep()
        }
    }

    public func setVolume(_ level: Double) { changeVolume { try $0.setLevel(level) } }

    public func setMuted(_ muted: Bool) { changeVolume { try $0.setMuted(muted) } }

    private func changeVolume(_ change: (VolumeControl) throws -> Void) {
        guard let volumeControl else { return }
        do {
            try change(volumeControl)
        } catch {
            log.error("Volume change failed: \(error.localizedDescription)")
        }
        readVolume()
    }

    private func connectVolume() {
        volumeControl = current.flatMap { try? VolumeControl(uid: $0.uid) }
        volumeControl?.onChange = { [weak self] in self?.readVolume() }
        readVolume()
    }

    private func readVolume() {
        volume = volumeControl?.level
        isMuted = volumeControl?.isMuted
    }

    public func retry() { reconcile(force: true) }

    /// The user has read the explanation. Starting is what makes macOS ask.
    public func continueToPermission() {
        store.setCaptureExplained()
        reconcile()
    }

    public func savePreset(named name: String) {
        guard let profile, !Preset.builtIn.contains(where: { $0.name == name }) else { return }
        store.savePreset(Preset(name: name, bands: profile.bands, gain: profile.gain))
        userPresets = store.presets
        self.profile?.presetName = name
    }

    public func deletePreset(_ preset: Preset) {
        store.deletePreset(named: preset.name)
        userPresets = store.presets
        if profile?.presetName == preset.name { profile?.presetName = nil }
    }

    private func devicesChanged() {
        devices = monitor.devices
        let device = devices.first { $0.uid == monitor.currentUID }
        if device?.uid != current?.uid {
            isAdjusting = false
            isLoading = true
            profile = device.map(store.profile(for:))
            isBypassed = false
            isLoading = false
        }
        current = device
        connectVolume()
        reconcile()
    }

    /// What the engine should play now.
    private var settings: EQSettings? {
        guard let settings = profile?.settings else { return nil }
        return isBypassed ? settings.bypassed(sampleRate: current?.sampleRate ?? 48_000) : settings
    }

    private func pushSettings() {
        Task {
            // Read at send time, so the last update of a fast drag always wins.
            if let settings { await engine.update(settings) }
        }
    }

    /// Starts, stops or moves the engine so it matches the current device and its switch.
    private func reconcile(force: Bool = false) {
        var wanted: Target?
        if let current, current.canProcess, profile?.isEnabled == true {
            wanted = Target(uid: current.uid, sampleRate: current.sampleRate)
        }
        var idle = Status.off
        if wanted != nil, !store.hasExplainedCapture {
            wanted = nil
            idle = .needsExplanation
        }
        guard force || wanted != target else {
            if target == nil { status = idle }
            return
        }
        target = wanted

        let previous = work
        previous?.cancel()
        status = wanted == nil ? idle : .starting
        renderer = nil
        work = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            if let wanted {
                await run(wanted)
            } else {
                await engine.stop()
            }
        }
    }

    private func run(_ target: Target) async {
        // A device that just appeared, Bluetooth above all, can refuse the first attempt.
        for attempt in 1...3 {
            do {
                let renderer = try await engine.start(
                    deviceUID: target.uid, settings: settings ?? EQSettings(), audible: captureWorks)
                guard !Task.isCancelled else { return }
                self.renderer = renderer
                if !captureWorks {
                    status = .waitingForAudio
                    while try await !engine.takeOver() {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    guard !Task.isCancelled else { return }
                    captureWorks = true
                }
                status = .running
                repeat {
                    try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(250))
                } while await !engine.captureIsLost()
                guard !Task.isCancelled else { return }
                // Start again with the original audible, and wait for sound as if for the first time.
                log.error("Other apps are playing but the tap is silent. Giving the original sound back.")
                captureWorks = false
                reconcile(force: true)
                return
            } catch {
                guard !Task.isCancelled else { return }
                log.error("Attempt \(attempt): \(error.localizedDescription)")
                await engine.stop()
                renderer = nil
                status = .failed(error.localizedDescription)
                guard attempt < 3 else { return }
                try? await Task.sleep(for: .milliseconds(500 * attempt))
                guard !Task.isCancelled else { return }
                status = .starting
            }
        }
    }
}
