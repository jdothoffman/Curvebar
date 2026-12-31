import Foundation
import RenderCore
import Testing

@testable import AudioCore

struct RendererTests {
    @Test func flatSettingsPassAudioThrough() throws {
        let harness = try Harness()
        let left = sine(440, count: 9_600), right = sine(880, count: 9_600)
        let output = harness.process(left, right)
        // The limiter looks ahead, so find its delay before comparing.
        let delay = (0..<2_000).min { a, b in
            func error(_ d: Int) -> Float { (4_000..<4_400).reduce(0) { $0 + abs(output[0][$1 + d] - left[$1]) } }
            return error(a) < error(b)
        }!
        for i in 4_000..<7_000 {
            #expect(abs(output[0][i + delay] - left[i]) < 0.001)
            #expect(abs(output[1][i + delay] - right[i]) < 0.001)
        }
        #expect(delay < 480, "added latency \(delay) frames")
        #expect(harness.missed == 0)
    }

    @Test func boostNeverClips() throws {
        let harness = try Harness(EQSettings(bands: [EQBand(.lowShelf, 130, gain: 12)], gain: 12))
        let input = sine(60, amplitude: 1, count: 48_000)
        let output = harness.process(input, input)[0].suffix(24_000)
        #expect(peak(output) <= 1)
        // Clipping would flatten the tops; the limiter must do the work before the safety clip does.
        #expect(output.filter { abs($0) > 0.999 }.count < 240)
    }

    @Test func closedGateIsSilentButStillHears() throws {
        let harness = try Harness(enabled: false)
        #expect(!harness.takeSignal())
        let input = sine(440, count: 4_800)
        #expect(peak(harness.process(input, input)[0]) == 0)
        #expect(harness.takeSignal())
    }

    @Test func losingTheSignalIsNoticed() throws {
        let harness = try Harness()
        let sound = sine(440, count: 4_800), silence = [Float](repeating: 0, count: 4_800)
        _ = harness.process(sound, silence)  // one channel is enough
        #expect(harness.takeSignal())
        _ = harness.process(silence, silence)
        #expect(!harness.takeSignal())
        _ = harness.process(silence, sound)
        #expect(harness.takeSignal())
    }

    @Test func captureIsLostOnlyWhenOthersKeepPlayingUnheard() {
        /// The check, counted from 1, at which capture is called lost.
        func lostAt(_ checks: [(heard: Bool, playing: Bool)]) -> Int? {
            var detector = LostCaptureDetector()
            return checks.firstIndex { detector.isLost(heardSound: $0.heard, playing: $0.playing ? [1] : []) }.map { $0 + 1 }
        }
        let deaf = (heard: false, playing: true), paused = (heard: false, playing: false), music = (heard: true, playing: true)
        let limit = LostCaptureDetector.checksNeeded
        #expect(lostAt(Array(repeating: deaf, count: 60)) == limit)
        #expect(lostAt(Array(repeating: paused, count: 60)) == nil)
        // A gap between songs, or a pause, starts the count again.
        let gap = Array(repeating: deaf, count: limit - 1)
        #expect(lostAt(gap + [music] + gap + [paused] + gap) == nil)
        #expect(lostAt(gap + [music] + gap + [deaf]) == 2 * limit)
        // If Core Audio won't say who is playing, the original still has to come back.
        var detector = LostCaptureDetector()
        #expect((1...limit).map { _ in detector.isLost(heardSound: false, playing: nil) }.last == true)
    }

    @Test func pauseIsToldApartFromLostCapture() {
        let music: UInt32 = 1, holder: UInt32 = 2, other: UInt32 = 3
        var detector = LostCaptureDetector()
        #expect(!detector.looksPaused(playing: [holder]))  // never heard anything
        _ = detector.isLost(heardSound: true, playing: [music, holder])
        // Music closes its output a moment after the pause. The original comes back all the same.
        let checks = [[music, holder], [holder], [holder], [holder], [holder]].map { (playing: Set<UInt32>) in
            detector.isLost(heardSound: false, playing: playing)
        }
        #expect(checks == [false, false, false, false, true])
        #expect(detector.looksPaused(playing: [holder]))
        #expect(!detector.looksPaused(playing: [music, holder]))  // playing again, but unheard
        #expect(!detector.looksPaused(playing: [holder, other]))
        #expect(!detector.looksPaused(playing: nil))
    }

    @Test func appsThatStartBetweenRefreshesAreKnown() {
        let music: UInt32 = 1, holder: UInt32 = 2
        var detector = LostCaptureDetector()
        _ = detector.isLost(heardSound: true, playing: [holder])
        _ = detector.isLost(heardSound: true, playing: [music, holder])  // not read this time
        _ = detector.isLost(heardSound: false, playing: [music, holder])
        #expect(detector.looksPaused(playing: [holder]))
    }

    @Test func playingAppsAreRarelyReadWhileSoundArrives() {
        var detector = LostCaptureDetector(), reads = 0
        func read() -> Set<UInt32> { reads += 1; return [1] }
        for _ in 0..<30 { _ = detector.isLost(heardSound: true, playing: read()) }
        #expect(reads == 30 / LostCaptureDetector.checksPerRefresh)
    }

    @Test func reopenedGatePlaysAgain() throws {
        let harness = try Harness()
        let input = sine(440, count: 4_800), renderer = harness.chain.renderer.pointer
        AORendererSetOutputEnabled(renderer, false)
        _ = harness.process(input, input)
        #expect(peak(harness.process(input, input)[0]) == 0)
        AORendererSetOutputEnabled(renderer, true)
        _ = harness.process(input, input)
        #expect(peak(harness.process(input, input)[0]) > 0.2)
        #expect(harness.missed == 0)
    }

    @Test func microphoneStreamsAreIgnored() throws {
        let harness = try Harness()
        harness.micChannels = 2
        let silence = [Float](repeating: 0, count: 4_800)
        #expect(peak(harness.process(silence, silence)[0]) == 0)
        #expect(!harness.takeSignal())
    }

    @Test func extraOutputChannelsStaySilent() throws {
        let harness = try Harness()
        harness.outputChannels = 6
        let input = sine(440, count: 4_800)
        let output = harness.process(input, input)
        #expect(peak(output[0]) > 0.2 && peak(output[1]) > 0.2)
        for c in 2..<6 { #expect(peak(output[c]) == 0) }
    }

    @Test func slicesLargerThanTheEngineLimitAreSplit() throws {
        let harness = try Harness()
        let input = sine(440, count: 20_000)
        let whole = harness.process(input, input, slice: 10_000)[0]
        let small = try Harness().process(input, input, slice: 256)[0]
        #expect(harness.missed == 0)
        #expect(zip(whole, small).allSatisfy { abs($0 - $1) < 0.001 })
    }

    /// Dragging a band must never make the realtime render refuse a slice.
    @Test func editingWhileRenderingDropsNothing() async throws {
        struct Box: @unchecked Sendable { let harness: Harness }
        let box = Box(harness: try Harness())
        let render = Task.detached {
            let input = sine(440, count: 480_000)
            return peak(box.harness.process(input, input, slice: 128)[0])
        }
        let edit = Task.detached {
            var i = 0.0
            while !Task.isCancelled {
                i += 1
                let band = EQBand(i.truncatingRemainder(dividingBy: 7) == 0 ? .lowShelf : .peak, 100 + i.truncatingRemainder(dividingBy: 5_000), gain: 6 * sin(i / 50))
                box.harness.chain.apply(EQSettings(bands: [band], gain: sin(i / 80), loudness: 0.5))
            }
            return i
        }
        let loudest = await render.value
        edit.cancel()
        #expect(await edit.value > 100)
        #expect(box.harness.missed == 0)
        #expect(loudest.isFinite && loudest <= 1)
    }
}
