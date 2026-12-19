import Foundation

public struct EQBand: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case peak, lowShelf, highShelf, highPass, lowPass

        public var label: String {
            switch self {
            case .peak: "Peak"
            case .lowShelf: "Low shelf"
            case .highShelf: "High shelf"
            case .highPass: "High pass"
            case .lowPass: "Low pass"
            }
        }
        public var hasGain: Bool { self != .highPass && self != .lowPass }
        public var hasBandwidth: Bool { self == .peak }
    }

    public static let frequencyRange: ClosedRange<Double> = 20...20_000
    public static let gainRange: ClosedRange<Double> = -18...18
    public static let bandwidthRange: ClosedRange<Double> = 0.1...4

    public var id: UUID
    public var kind: Kind
    public var frequency: Double
    /// dB
    public var gain: Double
    /// Octaves
    public var bandwidth: Double
    public var isOn: Bool

    public init(_ kind: Kind, _ frequency: Double, gain: Double = 0, bandwidth: Double = 1, isOn: Bool = true) {
        id = UUID()
        self.kind = kind
        self.frequency = frequency
        self.gain = gain
        self.bandwidth = bandwidth
        self.isOn = isOn
    }
}

/// Everything the engine needs to process audio for one device.
public struct EQSettings: Equatable, Sendable {
    public static let maxBands = 12
    public static let gainRange: ClosedRange<Double> = -12...12

    public var bands: [EQBand]
    /// dB, applied before the EQ. Positive values are the volume boost; the limiter catches the peaks.
    public var gain: Double
    /// -1 is left, 1 is right
    public var balance: Double
    /// 0...1
    public var loudness: Double

    public init(bands: [EQBand] = [], gain: Double = 0, balance: Double = 0, loudness: Double = 0) {
        self.bands = bands
        self.gain = gain
        self.balance = balance
        self.loudness = loudness
    }

    /// Quiet listening loses bass first and treble second, so lift both. Always on: at 0 dB they change nothing, and
    /// switching a band on or off clicks.
    var loudnessBands: [EQBand] {
        [EQBand(.lowShelf, 110, gain: 8 * loudness), EQBand(.highShelf, 9_000, gain: 4 * loudness)]
    }

    var channelGains: (left: Float, right: Float) {
        let linear = pow(10, gain / 20)
        return (Float(linear * min(1, 1 - balance)), Float(linear * min(1, 1 + balance)))
    }

    /// Combined response in dB of all active bands, without the overall gain.
    public func response(at frequencies: [Double], sampleRate: Double) -> [Double] {
        let filters = (bands + loudnessBands).filter(\.isOn).map { Biquad($0, sampleRate: sampleRate) }
        return frequencies.map { f in filters.reduce(0) { $0 + $1.decibels(at: f, sampleRate: sampleRate) } }
    }

    /// The original sound, for comparing. The gain makes it as loud as these settings do, because the louder of two
    /// sounds always seems better. Bands move to where they change nothing instead of switching off, which clicks.
    func bypassed(sampleRate: Double) -> EQSettings {
        var original = self
        for i in original.bands.indices {
            switch original.bands[i].kind {
            case .peak, .lowShelf, .highShelf: original.bands[i].gain = 0
            case .highPass: original.bands[i].frequency = 10
            case .lowPass: original.bands[i].frequency = sampleRate / 2
            }
        }
        original.loudness = 0
        original.gain += loudnessChange(sampleRate: sampleRate)
        return original
    }

    /// How many dB louder the bands make pink noise, which is spread across the octaves much like music is.
    private func loudnessChange(sampleRate: Double) -> Double {
        let frequencies = (0...200).map { 20 * pow(1000, Double($0) / 200) }
        let heard = Self.hearing.response(at: frequencies, sampleRate: sampleRate)
        let changed = zip(heard, response(at: frequencies, sampleRate: sampleRate)).map(+)
        func power(_ levels: [Double]) -> Double { levels.reduce(0) { $0 + pow(10, $1 / 10) } }
        return 10 * log10(power(changed) / power(heard))
    }

    /// Roughly the K-weighting that loudness meters use (ITU-R BS.1770): deep bass counts less, treble a little more.
    static let hearing = EQSettings(bands: [EQBand(.highPass, 38), EQBand(.highShelf, 1_680, gain: 4)])
}

/// Audio EQ Cookbook filters. Used to draw the curve; tests hold it to what AVAudioUnitEQ really does.
struct Biquad {
    private let b: (Double, Double, Double)
    private let a: (Double, Double, Double)

    init(_ band: EQBand, sampleRate: Double) {
        let w = 2 * Double.pi * min(band.frequency, sampleRate * 0.49) / sampleRate
        let cosw = cos(w), sinw = sin(w)
        let A = pow(10, band.gain / 40)
        let butterworth = sinw / sqrt(2)
        switch band.kind {
        case .peak:
            let alpha = sinw * sinh(log(2) / 2 * band.bandwidth * w / sinw)
            b = (1 + alpha * A, -2 * cosw, 1 - alpha * A)
            a = (1 + alpha / A, -2 * cosw, 1 - alpha / A)
        case .lowShelf:
            let s = 2 * sqrt(A) * butterworth
            b = (A * ((A + 1) - (A - 1) * cosw + s), 2 * A * ((A - 1) - (A + 1) * cosw), A * ((A + 1) - (A - 1) * cosw - s))
            a = ((A + 1) + (A - 1) * cosw + s, -2 * ((A - 1) + (A + 1) * cosw), (A + 1) + (A - 1) * cosw - s)
        case .highShelf:
            let s = 2 * sqrt(A) * butterworth
            b = (A * ((A + 1) + (A - 1) * cosw + s), -2 * A * ((A - 1) + (A + 1) * cosw), A * ((A + 1) + (A - 1) * cosw - s))
            a = ((A + 1) - (A - 1) * cosw + s, 2 * ((A - 1) - (A + 1) * cosw), (A + 1) - (A - 1) * cosw - s)
        case .highPass:
            b = ((1 + cosw) / 2, -(1 + cosw), (1 + cosw) / 2)
            a = (1 + butterworth, -2 * cosw, 1 - butterworth)
        case .lowPass:
            b = ((1 - cosw) / 2, 1 - cosw, (1 - cosw) / 2)
            a = (1 + butterworth, -2 * cosw, 1 - butterworth)
        }
    }

    func decibels(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * min(frequency, sampleRate * 0.499) / sampleRate
        func power(_ c: (Double, Double, Double)) -> Double {
            let re = c.0 + c.1 * cos(w) + c.2 * cos(2 * w)
            let im = c.1 * sin(w) + c.2 * sin(2 * w)
            return re * re + im * im
        }
        return 10 * log10(max(power(b), 1e-12) / max(power(a), 1e-12))
    }
}
