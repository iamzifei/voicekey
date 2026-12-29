import Foundation
import MicAudio

/// Single-producer 5 ms LC3plus stream. Packet loss concealment is bounded.
/// A discontinuity in button data is handled independently by Radio.
public final class VoiceDecoder {
    private let state: OpaquePointer
    private var previous: UInt8?
    private var pcm = [Float](repeating: 0, count: Int(VM_SAMPLES))
    public private(set) var concealed = 0
    public private(set) var decoded = 0

    public init?() {
        guard let state = VMCodecCreate() else { return nil }
        self.state = state
    }

    deinit { VMCodecDestroy(state) }

    public func reset() {
        previous = nil
        VMCodecReset(state)
    }

    public func decode(sequence: UInt8, payload: ArraySlice<UInt8>, into output: inout [Float]) {
        guard payload.count == VM_BYTES else { return }
        if let previous {
            let stride = Int(sequence &- previous)
            if stride == 0 { return }
            if stride > 5 {
                reset()
            } else {
                for _ in 1..<stride { append(nil, to: &output) }
            }
        }
        previous = sequence
        payload.withUnsafeBufferPointer { append($0.baseAddress, to: &output) }
    }

    private func append(_ bytes: UnsafePointer<UInt8>?, to output: inout [Float]) {
        let status = VMDecode(state, bytes, &pcm)
        if status == 0 { decoded += 1 } else { concealed += 1 }
        for sample in pcm {
            // Preserve low-level speech and soften peaks above 75% scale.
            let value = sample * 2
            guard status >= 0, value.isFinite else { output.append(0); continue }
            let excess = abs(value) - 0.75
            if excess <= 0 {
                output.append(value)
            } else {
                let peak = 1 - 0.25 / (1 + 4 * excess)
                output.append(value < 0 ? -peak : peak)
            }
        }
    }
}
