import AVFAudio
import AudioToolbox
import RenderCore

/// Owns the C renderer. The audio thread uses `pointer`, so this must outlive the IOProc.
public final class Renderer: @unchecked Sendable {
    let pointer: OpaquePointer

    init(maxFrames: UInt32) throws {
        guard let pointer = AORendererCreate(maxFrames) else {
            throw HALError(operation: "Allocate renderer", status: kAudio_MemFullError)
        }
        self.pointer = pointer
    }

    deinit { AORendererDestroy(pointer) }
}

/// AVAudioUnitEQ into Apple's peak limiter, hosted in an AVAudioEngine that the C renderer pulls from
/// in realtime manual rendering mode.
final class EQChain {
    static let maxFrames: UInt32 = 4096

    let renderer: Renderer
    private let sampleRate: Double
    private let engine = AVAudioEngine()
    private let eq = AVAudioUnitEQ(numberOfBands: EQSettings.maxBands + 2)
    private let limiter = AVAudioUnitEffect(
        audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))

    init(sampleRate: Double, settings: EQSettings) throws {
        self.sampleRate = sampleRate
        renderer = try Renderer(maxFrames: Self.maxFrames)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw HALError(operation: "Create format", status: kAudio_ParamError)
        }
        // Must come before touching inputNode, or the engine opens the microphone.
        try engine.enableManualRenderingMode(.realtime, format: format, maximumFrameCount: Self.maxFrames)
        guard AORendererSetInput(renderer.pointer, engine, format) else {
            throw HALError(operation: "Connect EQ input", status: kAudio_ParamError)
        }
        engine.attach(eq)
        engine.attach(limiter)
        engine.connect(engine.inputNode, to: eq, format: format)
        engine.connect(eq, to: limiter, format: format)
        engine.connect(limiter, to: engine.outputNode, format: format)
        apply(settings)
        engine.prepare()
        try engine.start()
        AORendererAttachEngine(renderer.pointer, engine)
    }

    func apply(_ settings: EQSettings) {
        let gains = settings.channelGains
        AORendererSetGains(renderer.pointer, gains.left, gains.right)

        let bands = Array(settings.bands.prefix(EQSettings.maxBands))
        let idle = Array(repeating: EQBand(.peak, 1_000), count: EQSettings.maxBands - bands.count)
        for (slot, band) in (bands + idle + settings.loudnessBands).enumerated() {
            // The unit glides to new values, but bypassing one band makes them all click. So none ever is: a band that
            // is off becomes a peak or shelf at 0 dB, which changes nothing.
            let kind = band.isOn || band.kind.hasGain ? band.kind : .peak
            set(kAUNBandEQParam_FilterType, slot, Float(kind.audioUnitType))
            set(kAUNBandEQParam_Frequency, slot, Float(min(band.frequency, sampleRate * 0.49)))
            set(kAUNBandEQParam_Gain, slot, band.isOn ? Float(band.gain) : 0)
            set(kAUNBandEQParam_Bandwidth, slot, Float(band.bandwidth))
            set(kAUNBandEQParam_BypassBand, slot, 0)
        }
    }

    /// Goes straight to the audio unit. AVAudioEngine's own property setters can make the realtime
    /// render block refuse a slice while they synchronize.
    private func set(_ parameter: AudioUnitParameterID, _ band: Int, _ value: Float) {
        let id = parameter + AudioUnitParameterID(band)
        var current: Float = 0
        AudioUnitGetParameter(eq.audioUnit, id, kAudioUnitScope_Global, 0, &current)
        guard current != value else { return }
        AudioUnitSetParameter(eq.audioUnit, id, kAudioUnitScope_Global, 0, value, 0)
    }
}

extension EQBand.Kind {
    fileprivate var audioUnitType: Int {
        switch self {
        case .peak: kAUNBandEQFilterType_Parametric
        case .lowShelf: kAUNBandEQFilterType_LowShelf
        case .highShelf: kAUNBandEQFilterType_HighShelf
        case .highPass: kAUNBandEQFilterType_2ndOrderButterworthHighPass
        case .lowPass: kAUNBandEQFilterType_2ndOrderButterworthLowPass
        }
    }
}
