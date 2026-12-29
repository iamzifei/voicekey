import Foundation
import LC3

// Report bytes published by jtc268 and MicFlow (links in Docs/Protocol.md).
// There is no captured voice in these fixtures.
private let reports = [
    (
        "55 16 05 2D 19 00 00 01 77 59 02 20 00 01 00 20 00 00 00 00 00 00",
        "55 16 05 2C 19 00 00 01 77 97 02 20 01 01 00 20 00 00 00 00 00 00"
    ),
    (
        "55 16 05 04 19 00 00 01 77 E6 00 00 00 05 00 08 00 00 00 00 00 00",
        "55 16 05 07 19 00 00 01 77 28 00 00 01 05 00 08 00 00 00 00 00 00"
    ),
    (
        "55 16 05 01 19 00 00 01 77 94 10 00 00 04 00 08 00 00 00 00 00 00",
        "55 16 05 08 19 00 00 01 77 5A 10 00 01 04 00 08 00 00 00 00 00 00"
    ),
]

public func report(_ down: Bool, version: Int = 1) -> [UInt8] {
    (down ? reports[version].1 : reports[version].0).split(separator: " ").map { UInt8($0, radix: 16)! }
}

public func packets(
    _ stream: [UInt8], group: Int = 5, voice: (Int) -> [UInt8] = { _ in [UInt8](repeating: 0, count: 111) }
) -> Data {
    var result = Data()
    for base in stride(from: 0, to: stream.count, by: group) {
        let count = min(group, stream.count - base)
        result.append(contentsOf: [0xaa, UInt8(count << 2), 3])
        for index in base..<(base + count) {
            result.append(contentsOf: [
                0, 0, 0, 0, 0, 0, 0x55, 0, 0, 0, 0x10, stream[index], UInt8(truncatingIfNeeded: index),
            ])
            result.append(contentsOf: voice(index))
            result.append(0)
        }
        result.append(contentsOf: [0xaa, 0x55, 0xa5, 0xa5])
    }
    return result
}

public func sinePackets(_ bits: String) -> Data {
    let mem = UnsafeMutableRawPointer.allocate(byteCount: Int(lc3_encoder_size(5000, 48000)), alignment: 16)
    defer { mem.deallocate() }
    guard let encoder = lc3_setup_encoder(5000, 48000, 0, mem) else { fatalError("LC3 encoder") }
    return packets(bits.flatMap { report($0 == "1") }) { frame in
        var wave = [Float](repeating: 0, count: 240)
        for i in wave.indices { wave[i] = Float(sin(Double(frame * 240 + i) * .pi / 24) * 0.08) }
        var encoded = [UInt8](repeating: 0, count: 111)
        let result = lc3_encode(encoder, LC3_PCM_FORMAT_FLOAT, wave, 1, 111, &encoded)
        precondition(result == 0)
        return encoded
    }
}
