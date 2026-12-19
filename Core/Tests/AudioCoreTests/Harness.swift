import CoreAudio
import RenderCore

@testable import AudioCore

/// Drives the real IOProc with made-up device buffers, so tests cover the whole audio path but the hardware.
final class Harness {
    let chain: EQChain
    /// Input streams ahead of the tap, like a device with its own microphone.
    var micChannels = 0
    var outputChannels = 2

    init(_ settings: EQSettings = EQSettings(), sampleRate: Double = 48_000, enabled: Bool = true) throws {
        chain = try EQChain(sampleRate: sampleRate, settings: settings)
        AORendererSetOutputEnabled(chain.renderer.pointer, enabled)
        _ = process([Float](repeating: 0, count: 512), [Float](repeating: 0, count: 512))  // settle the ramps
    }

    var missed: UInt64 { AORendererMissedCount(chain.renderer.pointer) }
    /// Whether the tap delivered sound since this was last called.
    func takeSignal() -> Bool { AORendererTakeSignal(chain.renderer.pointer) }

    /// Returns one array per output channel.
    func process(_ left: [Float], _ right: [Float], slice: Int = 512) -> [[Float]] {
        var result = [[Float]](repeating: [], count: outputChannels)
        var offset = 0
        while offset < left.count {
            let frames = min(slice, left.count - offset)
            var mic = [Float](repeating: 0.9, count: frames * max(micChannels, 1))
            var tap = (0..<frames).flatMap { [left[offset + $0], right[offset + $0]] }
            var out = [Float](repeating: .nan, count: frames * outputChannels)
            let input = AudioBufferList.allocate(maximumBuffers: 2)
            let output = AudioBufferList.allocate(maximumBuffers: 1)
            defer {
                free(input.unsafeMutablePointer)
                free(output.unsafeMutablePointer)
            }
            mic.withUnsafeMutableBytes { micBytes in
                tap.withUnsafeMutableBytes { tapBytes in
                    out.withUnsafeMutableBytes { outBytes in
                        let tapBuffer = AudioBuffer(
                            mNumberChannels: 2, mDataByteSize: UInt32(tapBytes.count), mData: tapBytes.baseAddress)
                        if micChannels > 0 {
                            input[0] = AudioBuffer(
                                mNumberChannels: UInt32(micChannels), mDataByteSize: UInt32(micBytes.count),
                                mData: micBytes.baseAddress)
                            input[1] = tapBuffer
                        } else {
                            input.count = 1
                            input[0] = tapBuffer
                        }
                        output[0] = AudioBuffer(
                            mNumberChannels: UInt32(outputChannels), mDataByteSize: UInt32(outBytes.count),
                            mData: outBytes.baseAddress)
                        var time = AudioTimeStamp()
                        _ = AORendererIOProc(
                            0, &time, input.unsafePointer, &time, output.unsafeMutablePointer, &time,
                            UnsafeMutableRawPointer(chain.renderer.pointer))
                    }
                }
            }
            for c in 0..<outputChannels {
                result[c] += stride(from: c, to: out.count, by: outputChannels).map { out[$0] }
            }
            offset += frames
        }
        return result
    }
}

func sine(_ frequency: Double, amplitude: Float = 0.25, count: Int, sampleRate: Double = 48_000) -> [Float] {
    (0..<count).map { amplitude * Float(sin(2 * .pi * frequency * Double($0) / sampleRate)) }
}

func peak(_ samples: some Sequence<Float>) -> Float { samples.reduce(0) { max($0, abs($1)) } }
