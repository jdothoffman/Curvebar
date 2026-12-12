import Foundation
import Testing

@testable import AudioCore

struct EQTests {
    static let bands: [EQBand] = [
        EQBand(.peak, 1_000, gain: 6, bandwidth: 1),
        EQBand(.peak, 80, gain: -9, bandwidth: 2),
        EQBand(.peak, 9_000, gain: 12, bandwidth: 0.5),
        EQBand(.lowShelf, 130, gain: 6),
        EQBand(.lowShelf, 200, gain: -8),
        EQBand(.highShelf, 6_000, gain: 5),
        EQBand(.highShelf, 9_000, gain: -7),
        EQBand(.highPass, 55),
        EQBand(.lowPass, 12_000),
    ]

    /// The curve on screen has to be what AVAudioUnitEQ actually does.
    @Test(arguments: bands, [44_100.0, 48_000, 96_000])
    func drawnCurveMatchesAppleEQ(band: EQBand, sampleRate: Double) throws {
        let settings = EQSettings(bands: [band])
        let harness = try Harness(settings, sampleRate: sampleRate)
        var impulse = [Float](repeating: 0, count: 65_536)
        impulse[0] = 0.1
        let output = harness.process(impulse, impulse)[0]
        #expect(harness.missed == 0)

        let frequencies = [30.0, 55, 80, 130, 200, 500, 1_000, 3_000, 6_000, 9_000, 12_000, 16_000]
        let expected = settings.response(at: frequencies, sampleRate: sampleRate)
        for (f, want) in zip(frequencies, expected) {
            var re = 0.0, im = 0.0
            for (n, x) in output.enumerated() where x != 0 {
                let phase = 2 * Double.pi * f * Double(n) / sampleRate
                re += Double(x) * cos(phase)
                im -= Double(x) * sin(phase)
            }
            let got = 20 * log10(sqrt(re * re + im * im) / 0.1)
            #expect(abs(got - want) < 0.5, "\(band.kind) \(band.frequency) at \(f) Hz: Apple \(got), drawn \(want)")
        }
    }

    @Test func everyBandSlotWorks() throws {
        let bands = (0..<EQSettings.maxBands).map { _ in EQBand(.peak, 1_000, gain: -1) }
        let harness = try Harness(EQSettings(bands: bands))
        let input = sine(1_000, count: 24_000)
        let level = 20 * log10(peak(harness.process(input, input)[0].suffix(4_800)) / 0.25)
        #expect(abs(level + 12) < 0.2)
    }

    @Test func balanceOnlyAttenuates() {
        let left = EQSettings(balance: -0.5).channelGains
        #expect(left.left == 1 && left.right == 0.5)
        let right = EQSettings(balance: 1).channelGains
        #expect(right.left == 0 && right.right == 1)
    }
}

extension EQTests {
    @Test func presetNamesAreUnique() {
        #expect(Set(Preset.builtIn.map(\.name)).count == Preset.builtIn.count)
    }

    /// Played through the real chain: a full-scale tone at the curve's loudest point must not need the limiter.
    @Test(arguments: Preset.music)
    func musicPresetsLeaveHeadroom(preset: Preset) throws {
        let settings = EQSettings(bands: preset.bands, gain: preset.gain)
        let frequencies = (0...300).map { 20 * pow(1000, Double($0) / 300) }
        let response = settings.response(at: frequencies, sampleRate: 48_000)
        let loudest = response.indices.max { response[$0] < response[$1] }!
        #expect(response[loudest] + preset.gain <= 0.05)
        #expect(response[loudest] + preset.gain > -0.6, "quieter than it needs to be")

        let input = sine(frequencies[loudest], amplitude: 1, count: 48_000)
        let output = try Harness(settings).process(input, input)[0].suffix(24_000)
        let expected = pow(10, (response[loudest] + preset.gain) / 20)
        #expect(abs(Double(peak(output)) - expected) < 0.03)
    }
}
