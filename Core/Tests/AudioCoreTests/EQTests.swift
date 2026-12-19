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

/// Comparing with the original sound.
extension EQTests {
    static let compared = Preset.builtIn.map { EQSettings(bands: $0.bands, gain: $0.gain) } + [
        EQSettings(loudness: 1),
        EQSettings(bands: [EQBand(.lowPass, 4_000), EQBand(.peak, 100, gain: 9, isOn: false)], gain: 3, balance: 0.3),
    ]

    /// Equal tones per octave, like pink noise, each as strong as a loudness meter would count it.
    static let noise: [Float] = {
        let frequencies = (0..<80).map { 25 * pow(18_000 / 25, Double($0) / 79) }
        let heard = EQSettings.hearing.response(at: frequencies, sampleRate: 48_000)
        var noise = [Float](repeating: 0, count: 24_000)
        for (i, (f, db)) in zip(frequencies, heard).enumerated() {
            let amplitude = 0.005 * pow(10, db / 20), step = 2 * .pi * f / 48_000
            for n in noise.indices { noise[n] += Float(amplitude * sin(step * Double(n) + Double(i * i))) }
        }
        return noise
    }()

    @Test(arguments: compared)
    func bypassIsFlatAndAsLoud(settings: EQSettings) throws {
        let original = settings.bypassed(sampleRate: 48_000)
        #expect(original.balance == settings.balance)
        let response = original.response(at: [40, 100, 1_000, 10_000, 16_000], sampleRate: 48_000)
        #expect(response.allSatisfy { abs($0) < 0.1 }, "\(response)")

        func level(_ settings: EQSettings) throws -> Double {
            let output = try Harness(settings).process(Self.noise, Self.noise)[0].suffix(20_000)
            return 10 * log10(output.reduce(0) { $0 + Double($1 * $1) } / Double(output.count))
        }
        let difference = try level(original) - level(settings)
        #expect(abs(difference) < 0.5, "original is \(difference) dB louder")
    }

}

/// Changing the sound while it plays.
extension EQTests {
    /// Changes the settings ten times a second under a steady tone. Returns the loudest click in dB and the step it came
    /// with: whatever remains once the tone is removed.
    func loudestClick(tone: Double, _ steps: [EQSettings]) throws -> (level: Float, step: Int) {
        let harness = try Harness(steps[0])
        let input = sine(tone, count: 4_800)  // whole cycles, so the tone is unbroken
        let output = steps.flatMap {
            harness.chain.apply($0)
            return harness.process(input, input, slice: 128)[0]
        }
        #expect(harness.missed == 0)
        let c = Float(2 * cos(2 * .pi * tone / 48_000))
        let clicks = (1..<steps.count).map { step in
            peak((step * 4_800..<(step + 1) * 4_800).lazy.map { output[$0] - c * output[$0 - 1] + output[$0 - 2] })
        }
        let loudest = clicks.indices.max { clicks[$0] < clicks[$1] }!
        return (20 * log10(clicks[loudest]), loudest + 1)
    }

    static let tones = [60.0, 450, 4_000]

    @Test(arguments: tones)
    func changingPresetsNeverClicks(tone: Double) throws {
        let presets = Preset.builtIn
        // Every preset to every other and back.
        let steps = presets.indices.flatMap { i in
            presets[(i + 1)...].flatMap { [presets[i], $0] } + [presets[i]]
        }
        let click = try loudestClick(tone: tone, steps.map { EQSettings(bands: $0.bands, gain: $0.gain) })
        #expect(click.level < -50, "\(steps[click.step - 1].name) to \(steps[click.step].name): \(click.level) dB")
    }

    /// The On box, the type menu, deleting and adding. Looser than for presets, since some of these remove most of the tone.
    @Test(arguments: EQBand.Kind.allCases, tones)
    func editingABandNeverClicks(kind: EQBand.Kind, tone: Double) throws {
        let band = EQBand(kind, kind == .highPass ? 55 : kind == .lowPass ? 12_000 : 450, gain: 6)
        let others = [EQBand(.highPass, 80), EQBand(.peak, 3_000, gain: 4)]
        var off = band
        off.isOn = false
        var steps = [[band] + others, [off] + others, [band] + others]
        for other in EQBand.Kind.allCases {
            var changed = band
            changed.kind = other
            steps += [[changed] + others, [band] + others]
        }
        steps += [others, others + [EQBand(.peak, 1_000)]]
        let click = try loudestClick(tone: tone, steps.map { EQSettings(bands: $0) })
        #expect(click.level < -35, "step \(click.step): \(click.level) dB")
    }

    @Test(arguments: compared, tones)
    func comparingNeverClicks(settings: EQSettings, tone: Double) throws {
        let original = settings.bypassed(sampleRate: 48_000)
        let click = try loudestClick(tone: tone, (0..<8).map { $0 % 2 == 1 ? original : settings })
        #expect(click.level < -50, "\(click.level) dB")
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
