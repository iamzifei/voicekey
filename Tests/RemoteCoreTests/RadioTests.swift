import Foundation
import Testing
import LC3
@testable import RemoteCore

import RadioFixtures

private func replay(_ data: Data, chunk: Int) -> (Radio, [TapAction]) {
    var radio = Radio()
    var clicks = RadioClicks()
    var gestures: [TapAction] = []
    for position in stride(from: 0, to: data.count, by: chunk) {
        radio.ingest(data[position..<min(position + chunk, data.count)]) { signal in
            if let result = clicks.consume(signal) { gestures.append(result) }
        }
    }
    return (radio, gestures)
}

@Test(arguments: [0, 1, 2]) func fragmentedMessagesAndWraparound(version: Int) {
    let bits = "0100000001001000000010010010000000"
    let bytes = bits.flatMap { report($0 == "1", version: version) }
    for size in [1, 5, 8] {
        let data = packets(bytes, group: size)
        for width in [1, 3, 73, 997, data.count] {
            let (state, gestures) = replay(data, chunk: width)
            #expect(state.validReports == bits.count)
            #expect(state.bufferedBytes == 0)
            #expect(state.interruptions == 0)
            #expect(gestures == [.dictate, .send, .undo])
        }
    }
}

@Test func rejectsCorruptOrLostThirdPress() {
    let bits = "0100100100000000"
    for bad in [1, 4, 7] {
        var bytes = bits.flatMap { report($0 == "1") }
        bytes[22 * bad + 9] ^= 0x80
        let (state, gestures) = replay(packets(bytes), chunk: 91)
        #expect(state.interruptions == 1)
        #expect(gestures.isEmpty)
    }
    let data = packets(bits.flatMap { report($0 == "1") }, group: 1)
    let lost = 132 * (22 * 7 + 2)
    var broken = data
    broken.removeSubrange(lost..<(lost + 132))
    #expect(replay(broken, chunk: 117).1.isEmpty)
    var malformed = data
    malformed[lost + 131] = 0
    #expect(replay(malformed, chunk: 918).1.isEmpty)
}

@Test func staleOrAmbiguousReports() {
    for bits in ["10000000", "10010010000000", "0110010000000", "0100100", "01010101000000000"] {
        #expect(replay(packets(bits.flatMap { report($0 == "1") }), chunk: 41).1.isEmpty)
    }
}

@Test func boundedResynchronization() {
    var radio = Radio()
    radio.ingest(Data(repeating: 0xaa, count: 50_000)) { _ in Issue.record("spurious report") }
    #expect(radio.bufferedBytes < 2028)
    var events: [Radio.Signal] = []
    radio.ingest(packets(report(false))) { events.append($0) }
    #expect(events == [.button(pressed: false, milliseconds: 110)])
}

@Test func lossAtAnyPositionOfATripleNeverSends() {
    let reports = "01001001000000000"
    let data = packets(reports.flatMap { report($0 == "1") }, group: 1)
    // Remove one 5 ms audio/status frame at each position from the start of
    // the first pulse to the end of the third, or remove a whole pulse.
    for length in [1, 22] {
        for index in 22..<(22 * 8) {
            var damaged = data
            damaged.removeSubrange((132 * index)..<(132 * (index + length)))
            let (_, actions) = replay(damaged, chunk: 779)
            #expect(!actions.contains(.send), "lost \(length) frame(s) at \(index)")
        }
    }
}

@Test func duplicateAudioFramesDoNotAddTapsOrDelayDeadlines() {
    let bits = "010100000001010100000000"
    let data = packets(bits.flatMap { report($0 == "1") }, group: 1)
    var duplicates = Data()
    for offset in stride(from: 0, to: data.count, by: 132) {
        let frame = data[offset..<(offset + 132)]
        duplicates.append(frame)
        duplicates.append(frame)
    }
    let (state, actions) = replay(duplicates, chunk: 346)
    #expect(state.validReports == bits.count)
    #expect(state.interruptions == 0)
    #expect(actions == [.send, .undo])
}

@Test func realCodecAndClicksShareOneStream() throws {
    let bits = "010010010000000"
    let data = sinePackets(bits)
    var radio = Radio()
    var clicks = RadioClicks()
    var gestures: [TapAction] = []
    var pcm: [Float] = []
    let decoder = try #require(VoiceDecoder())
    radio.ingest(
        data,
        audio: { seq, audio in
            decoder.decode(sequence: seq, payload: audio, into: &pcm)
        },
        signal: {
            if let action = clicks.consume($0) { gestures.append(action) }
        })
    #expect(gestures == [.undo])
    #expect(decoder.decoded == bits.count * 22)
    #expect(decoder.concealed == 0)
    #expect(pcm.count == bits.count * 22 * 240)
    let rms = sqrt(pcm.map { $0 * $0 }.reduce(0, +) / Float(pcm.count))
    #expect(rms > 0.08 && rms < 0.15)
    // Exclude the codec's filter startup from the frequency measurement.
    let steady = pcm.dropFirst(480)
    let crossings = zip(steady, steady.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
    #expect(abs(crossings - steady.count / 48) <= 1)
    // Project onto both quadratures, independent of the codec's phase delay.
    var sine = 0.0, cosine = 0.0, energy = 0.0
    for (index, sample) in steady.enumerated() {
        let phase = Double(index) * Double.pi / 24
        sine += Double(sample) * sin(phase)
        cosine += Double(sample) * cos(phase)
        energy += Double(sample) * Double(sample)
    }
    let toneFraction = 2 * (sine * sine + cosine * cosine) / (Double(steady.count) * energy)
    #expect(toneFraction > 0.99)
    let seq = UInt8(truncatingIfNeeded: bits.count * 22)
    let payload = [UInt8](repeating: 0, count: 111)[...]
    decoder.decode(sequence: seq &+ 3, payload: payload, into: &pcm)
    #expect(pcm.count == bits.count * 22 * 240 + 4 * 240)
    #expect(decoder.concealed >= 3)
}

@Test func partialPacketsCannotIntroduceAudioAcrossSessions() {
    let input = packets(report(false) + report(true))
    let width = 5 * 125 + 7
    for cut in 0...width {
        var radio = Radio()
        var controls = [Radio.Signal]()
        var decoded = [UInt8]()
        radio.ingest(input.prefix(cut)) { controls.append($0) }
        radio.markAudioBoundary()
        // 2 callbacks after the boundary exercise retained partial prefixes.
        let remaining = input.dropFirst(cut)
        for next in [remaining.prefix(3), remaining.dropFirst(3)] {
            radio.ingest(next, audio: { n, _ in decoded.append(n) }) { controls.append($0) }
        }
        #expect(decoded == Array(UInt8(cut > 0 ? 5 : 0)..<44))
        #expect(controls == [.button(pressed: false, milliseconds: 110), .button(pressed: true, milliseconds: 220)])
    }
}

@Test func conflictingDuplicateOrReorderedFrameInvalidatesDouble() {
    let bytes = packets("0100100000000000".flatMap { report($0 == "1") },group:1)
    for n in [22,42,61,83,106,120,155] {
        let start=132*n
        var frame = Data(bytes[start..<(start+132)])
        frame[14] ^= 1
        var duplicate = bytes
        duplicate.insert(contentsOf:frame,at:start+132)
        let (decoder, gestures) = replay(duplicate,chunk:75)
        #expect(decoder.interruptions > 0)
        #expect(!gestures.contains(.send))
        var reordered = bytes
        reordered.replaceSubrange(start..<(start+264),with:bytes[(start+132)..<(start+264)]+bytes[start..<(start+132)])
        #expect(!replay(reordered,chunk:281).1.contains(.send))
    }
}
