import Accelerate
import RenderCore

/// Turns the renderer's recent output into log-spaced levels for drawing. Runs off the audio thread.
@MainActor
public final class SpectrumAnalyzer {
    public static let floor: Float = -90
    private static let size = 4096
    private static let log2Size = vDSP_Length(12)
    /// Updates a peak hangs for before it starts to sink, and how much faster it sinks each update after that.
    private static let peakHold = 10
    private static let peakGravity: Float = 0.1

    public let frequencies: [Double]
    private var levels: [Float]
    /// The recent high point at each of `frequencies`, never below the level. It hangs, then drops away.
    public private(set) var peaks: [Float]
    private var peakAges: [Int]
    private let window = vDSP.window(
        ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    private let fft = vDSP.FFT(log2n: log2Size, radix: .radix2, ofType: DSPSplitComplex.self)!
    private var samples = [Float](repeating: 0, count: size)
    private var real = [Float](repeating: 0, count: size / 2)
    private var imaginary = [Float](repeating: 0, count: size / 2)

    public init(points: Int = 120) {
        frequencies = (0..<points).map { 20 * pow(1000, Double($0) / Double(points - 1)) }
        levels = [Float](repeating: Self.floor, count: points)
        peaks = levels
        peakAges = [Int](repeating: 0, count: points)
    }

    /// Levels in dBFS for `frequencies`. Rises at once and falls gradually, so call it at a steady rate.
    public func update(from renderer: Renderer, sampleRate: Double) -> [Float] {
        AORendererCopyRecent(renderer.pointer, &samples, UInt32(Self.size))
        return advance(to: measure(samples, sampleRate: sampleRate))
    }

    func advance(to current: [Float]) -> [Float] {
        for i in levels.indices {
            levels[i] = max(current[i], levels[i] - 1.5)
            peakAges[i] += 1
            let peak = peaks[i] - Self.peakGravity * Float(max(0, peakAges[i] - Self.peakHold))
            if levels[i] >= peak {
                peaks[i] = levels[i]
                peakAges[i] = 0
            } else {
                peaks[i] = peak
            }
        }
        return levels
    }

    func measure(_ input: [Float], sampleRate: Double) -> [Float] {
        let windowed = vDSP.multiply(input, window)
        var magnitudes = [Float](repeating: 0, count: Self.size / 2)
        real.withUnsafeMutableBufferPointer { re in
            imaginary.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(Self.size / 2))
                }
                fft.forward(input: split, output: &split)
                split.imagp[0] = 0  // packed Nyquist bin
                vDSP.absolute(split, result: &magnitudes)
            }
        }
        // A full-scale sine reads 0 dB.
        let scale = 2 / Float(Self.size)
        let binWidth = sampleRate / Double(Self.size)
        let halfStep = pow(1000, 0.5 / Double(frequencies.count - 1))
        return frequencies.map { f in
            let low = f / halfStep / binWidth, high = f * halfStep / binWidth
            let last = Double(magnitudes.count - 1)
            guard low < last else { return Self.floor }
            let peak: Float
            if high - low < 1 {
                // Narrower than a bin: interpolate so the bass end isn't a staircase.
                let position = min(f / binWidth, last - 1)
                let i = Int(position), t = Float(position - Double(i))
                peak = magnitudes[i] * (1 - t) + magnitudes[i + 1] * t
            } else {
                peak = magnitudes[Int(low.rounded())...Int(min(high.rounded(), last))].max() ?? 0
            }
            return max(Self.floor, 20 * log10(max(peak * scale, 1e-9)))
        }
    }
}
