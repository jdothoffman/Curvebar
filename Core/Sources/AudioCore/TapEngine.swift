import CoreAudio
import Foundation
import OSLog
import RenderCore

private let log = Logger(subsystem: "app.curvebar", category: "engine")

/// Runs at most one tap session. HAL calls can block, so they stay on this actor's own queue.
actor TapEngine {
    private let queue = DispatchSerialQueue(label: "app.curvebar.engine", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let lock = EngineLock()
    private var session: TapSession?
    private var detector = LostCaptureDetector()

    /// Reserves the EQ for this copy of the app until `stop`. False if another copy has it.
    func claim() -> Bool { lock.acquire() }

    /// Call `claim` first. With `audible` false the original sound keeps playing and ours stays silent until `takeOver`.
    func start(deviceUID: String, settings: EQSettings, audible: Bool) async throws -> Renderer {
        await endSession()
        // Otherwise our always-running stream would keep the Mac from idle sleeping.
        try? HAL.set(HAL.system, kAudioHardwarePropertySleepingIsAllowed, to: UInt32(1))
        let session = try TapSession(deviceUID: deviceUID, settings: settings, audible: audible)
        self.session = session
        detector = LostCaptureDetector()
        return session.chain.renderer
    }

    func stop() async {
        await endSession()
        // Another start may have begun during the fade-out.
        if session == nil { lock.release() }
    }

    private func endSession() async {
        guard let session else { return }
        self.session = nil
        AORendererSetOutputEnabled(session.chain.renderer.pointer, false)
        try? await Task.sleep(for: .milliseconds(30))  // let the fade-out play
        session.invalidate()
    }

    func update(_ settings: EQSettings) {
        session?.chain.apply(settings)
    }

    /// Mutes the original and fades ours in, if the tap is delivering sound. Returns whether it did.
    func takeOver() throws -> Bool {
        guard let session, heardSound() else { return false }
        try session.takeOver()
        return true
    }

    /// Whether the original is muted with nothing arriving to replace it. Ask about once a second.
    func captureIsLost() -> Bool {
        detector.isLost(heardSound: heardSound(), othersArePlaying: HAL.othersArePlaying())
    }

    /// Whether the tap has delivered any sound since this was last asked.
    private func heardSound() -> Bool {
        guard let session else { return false }
        return AORendererTakeSignal(session.chain.renderer.pointer)
    }
}

/// Spots a tap that has gone deaf, which is what losing permission looks like: another app is playing, but only
/// zeros arrive. An app can also play silence, so this is a strong hint and not proof.
struct LostCaptureDetector {
    /// Long enough to sit through a gap between songs or a stream that is still loading.
    static let checksNeeded = 5
    private var silentChecks = 0

    /// Call about once a second.
    mutating func isLost(heardSound: Bool, othersArePlaying: @autoclosure () -> Bool) -> Bool {
        silentChecks = !heardSound && othersArePlaying() ? silentChecks + 1 : 0
        return silentChecks >= Self.checksNeeded
    }
}

/// A process tap on every other app, joined with one output device in a private aggregate device.
final class TapSession {
    static let aggregateUIDPrefix = "app.curvebar.aggregate."

    let chain: EQChain
    private let description: CATapDescription
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?

    init(deviceUID: String, settings: EQSettings, audible: Bool) throws {
        let device = try HAL.device(uid: deviceUID)

        // Excluding ourselves is what prevents feedback, so a missing process object is fatal.
        description = CATapDescription(stereoGlobalTapButExcludeProcesses: [try HAL.currentProcess()])
        description.name = "Curvebar"
        description.isPrivate = true
        // .mutedWhenTapped, not .muted: if our IO ever stops, the original sound comes back.
        description.muteBehavior = audible ? .mutedWhenTapped : .unmuted

        let rate = try HAL.value(device, kAudioDevicePropertyNominalSampleRate, default: Float64(0))
        chain = try EQChain(sampleRate: rate, settings: settings)

        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), "Create system tap")
            try createAggregate(deviceUID: deviceUID)

            let aggregateRate = try HAL.value(aggregate, kAudioDevicePropertyNominalSampleRate, default: Float64(0))
            guard aggregateRate == rate else {
                throw HALError(operation: "Match sample rate", status: kAudioDeviceUnsupportedFormatError)
            }

            let renderer = chain.renderer.pointer
            let stereo = try? HAL.value(
                device, kAudioDevicePropertyPreferredChannelsForStereo,
                scope: kAudioObjectPropertyScopeOutput, default: SIMD2<UInt32>(1, 2))
            AORendererSetOutputChannels(renderer, max(stereo?.x ?? 1, 1) - 1, max(stereo?.y ?? 2, 1) - 1)
            AORendererSetOutputEnabled(renderer, audible)

            try check(
                AudioDeviceCreateIOProcID(aggregate, AORendererIOProc, UnsafeMutableRawPointer(renderer), &ioProc),
                "Create audio callback")
            disableDeviceInputs()
            try check(AudioDeviceStart(aggregate, ioProc), "Start audio")
            log.info("Started at \(rate) Hz, audible: \(audible)")
        } catch {
            invalidate()
            throw error
        }
    }

    deinit { invalidate() }

    func takeOver() throws {
        description.muteBehavior = .mutedWhenTapped
        var address = HAL.address(kAudioTapPropertyDescription)
        var value = Unmanaged.passUnretained(description)
        try check(
            AudioObjectSetPropertyData(
                tap, &address, 0, nil, UInt32(MemoryLayout<Unmanaged<CATapDescription>>.size), &value),
            "Mute original sound")
        AORendererSetOutputEnabled(chain.renderer.pointer, true)
        log.info("Took over playback")
    }

    func invalidate() {
        if let ioProc {
            let renderer = chain.renderer.pointer
            log.info(
                "Stopping after \(AORendererCallbackCount(renderer)) callbacks, \(AORendererMissedCount(renderer)) missed")
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
            self.ioProc = nil
        }
        if aggregate != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregate)
            aggregate = AudioObjectID(kAudioObjectUnknown)
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func createAggregate(deviceUID: String) throws {
        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Curvebar",
            kAudioAggregateDeviceUIDKey: Self.aggregateUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: deviceUID]],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate), "Create output route")
    }

    /// Some outputs also have a microphone. Leave only the tap (the last input stream) switched on, so we
    /// never open the mic or push a headset into its low-quality call mode.
    private func disableDeviceInputs() {
        guard
            let ioProc,
            let streams = try? HAL.ids(aggregate, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput),
            streams.count > 1
        else { return }
        let size = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)! + 4 * streams.count
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let usage = raw.bindMemory(to: AudioHardwareIOProcStreamUsage.self, capacity: 1)
        usage.pointee.mIOProc = unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(streams.count)
        let flags = (raw + MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!)
            .assumingMemoryBound(to: UInt32.self)
        for i in streams.indices { flags[i] = i == streams.count - 1 ? 1 : 0 }
        var address = HAL.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        let status = AudioObjectSetPropertyData(aggregate, &address, 0, nil, UInt32(size), raw)
        if status != noErr { log.error("Could not switch off device inputs: \(status)") }
    }
}
