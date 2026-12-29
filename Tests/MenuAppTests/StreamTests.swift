import Foundation
import RadioFixtures
import Testing
import RemoteCore
import os
@testable import MenuApp

@MainActor private func awaitDelivery(_ ready: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation)
    async throws
{
    let deadline = ContinuousClock.now + .seconds(2)
    while !ready(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(3))
    }
    try #require(ready(), sourceLocation: sourceLocation)
}

// Encoding several seconds of synthetic audio must never block MainActor
// while another test is rejecting stale input on that same actor.
private func prepare(_ bits: String) async -> Data {
    await Task.detached { sinePackets(bits) }.value
}

/// Real dispatch queues, packet grouping, timestamps, 5 ms decode and output
/// scheduling. The substitute sink cannot touch the system microphone.
@MainActor @Test func streamingWhileClicking() async throws {
    let stats = OSAllocatedUnfairLock(initialState: (samples: 0, energy: 0.0, resets: 0))
    let control = Interaction()
    var actions: [TapAction] = []
    var reports = 0
    var metered = false
    control.onResult = { action, focus in
        #expect(focus == nil)
        actions.append(action)
    }
    let writer = AudioWriter { id, _, packet in
        guard id == 99 else { return -1 }
        stats.withLock { s in
            s.samples += packet.count
            s.energy += packet.reduce(0.0) { $0 + Double($1 * $1) }
            if packet.isEmpty { s.resets += 1 }
        }
        return 0
    }
    let worker = StreamWorker { event in
        switch event {
        case let .signal(signal, arrived):
            reports += 1
            control.receive(signal, arrived: arrived)
        case .stalled, .audioError: Issue.record("Unexpected stream interruption")
        }
    }
    let bits = "01000000100100000001001001000000"
    let source = await prepare(bits)
    let packetSize = 5 * 125 + 7
    let start = ContinuousClock.now
    writer.showMeter(true)
    worker.configure(
        writer.open(99) { event in
            switch event {
            case .level(let value): metered = metered || value > 0.2
            case .error: Issue.record("Unexpected write failure")
            }
        })
    for (index, pos) in stride(from: 0, to: source.count, by: packetSize).enumerated() {
        try await Task.sleep(until: start + .milliseconds(index * 25), clock: .continuous)
        worker.receive(source[pos..<min(pos + packetSize, source.count)], at: uptimeMS())
    }
    try await awaitDelivery {
        reports == bits.count && stats.withLock { $0.samples >= bits.count * 22 * 240 - 960 }
    }
    worker.configure(writer.open(nil))
    try await awaitDelivery { stats.withLock { $0.resets == 1 } }
    let result = stats.withLock { $0 }
    #expect(result.samples >= bits.count * 22 * 240 - 960)
    #expect(result.samples <= bits.count * 22 * 240)
    #expect(result.resets == 1)
    #expect(result.energy / Double(max(result.samples, 1)) > 0.009)
    #expect(metered)
    #expect(reports == bits.count)
    #expect(actions == [.dictate, .send, .undo])
}

@MainActor @Test func stalledOutputDoesNotBlockButtonReports() async throws {
    let sink = DispatchSemaphore(value: 0)
    defer { sink.signal() }
    var reports = 0
    let blocked = OSAllocatedUnfairLock(initialState: false)
    let writer = AudioWriter { _, _, _ in
        blocked.withLock { $0 = true }
        _ = sink.wait(timeout: .now() + 2)
        blocked.withLock { $0 = false }
        sink.signal()
        return 0
    }
    let worker = StreamWorker { event in
        if case .signal = event { reports += 1 }
    }
    let source = await prepare("0100100100000")
    worker.configure(writer.open(1))
    worker.receive(source, at: uptimeMS())
    try await awaitDelivery { reports == 13 && blocked.withLock { $0 } }
    #expect(reports == 13)
}

@MainActor @Test func noDecoderWithoutReaderEvenWhenClicking() async throws {
    let creations = OSAllocatedUnfairLock(initialState: 0)
    let submitted = OSAllocatedUnfairLock(initialState: 0)
    let flushed = OSAllocatedUnfairLock(initialState: false)
    let writer = AudioWriter { _, _, samples in
        if samples.isEmpty { flushed.withLock { $0 = true } }
        submitted.withLock { $0 += samples.count }
        return 0
    }
    var events = 0
    // Measure button continuity in radio time. Host deadlines are exercised
    // by streamingWhileClicking and the explicit stale-arrival tests.
    var clicks = RadioClicks()
    var results = [TapAction]()
    let worker = StreamWorker(makeDecoder: {
        creations.withLock { $0 += 1 }
        return VoiceDecoder()
    }) { event in
        if case .signal(let signal, _) = event {
            if case .discontinuity = signal { Issue.record("Radio lost synchronization") }
            events += 1
            if let action = clicks.consume(signal) { results.append(action) }
        } else {
            Issue.record("Unexpected stream interruption")
        }
    }
    let bits = "010010010000000"
    // Preserve sequence numbers while only the consumer changes.
    let source = await prepare(String(repeating: bits, count: 4))
    let width = source.count / 4
    func feed(_ index: Int) async throws {
        // Keep the five-frame wire packets intact. Sending all 1.65 seconds
        // at once can age the very first sample past the writer's 120 ms
        // cutoff before the decoder finishes on an instrumented runner.
        let packetSize = 5 * 125 + 7
        var start = index * width
        for report in 1...bits.count {
            let packets = (report * 22 + 4) / 5
            let end = index * width + packets * packetSize
            worker.receive(source[start..<end], at: uptimeMS())
            try await awaitDelivery { events == index * bits.count + report }
            start = end
        }
        #expect(start == (index + 1) * width)
    }
    // A meter request, including opening the practice view, cannot arm audio.
    writer.showMeter(true)
    try await feed(0)
    #expect(events == bits.count)
    #expect(results == [.undo])
    #expect(creations.withLock { $0 } == 0)
    #expect(submitted.withLock { $0 } == 0)
    worker.configure(writer.open(7))
    try await feed(1)
    try await awaitDelivery { submitted.withLock { $0 > 0 } }
    #expect(creations.withLock { $0 } == 1)
    worker.configure(writer.open(nil))
    try await awaitDelivery { flushed.withLock { $0 } }
    let active = submitted.withLock { $0 }
    try await feed(2)
    #expect(creations.withLock { $0 } == 1)
    #expect(submitted.withLock { $0 } == active)
    #expect(events == 3 * bits.count)
    worker.configure(writer.open(7))
    try await feed(3)
    try await awaitDelivery { submitted.withLock { $0 > active } }
    #expect(results == [.undo, .undo, .undo, .undo])
    #expect(creations.withLock { $0 } == 2)
    #expect(submitted.withLock { $0 } > active)
}

@MainActor @Test func staleSamplesAreDiscardedWithinTheSameSession() async throws {
    let writes = OSAllocatedUnfairLock(initialState: [Float]())
    let writer = AudioWriter { _, _, samples in
        writes.withLock { $0.append(contentsOf: samples) }
        return 0
    }
    let feed = try #require(writer.open(71))
    let expired = mach_absolute_time()
    try await Task.sleep(for: .milliseconds(150))
    feed([0.1], expired)
    feed([0.2], mach_absolute_time())
    try await awaitDelivery { writes.withLock { $0.last == 0.2 } }
    #expect(writes.withLock { $0 } == [0.2])
}

@MainActor @Test func lateAudioCannotCrossHandover() async throws {
    let writes = OSAllocatedUnfairLock(initialState: [Float]())
    let writer = AudioWriter { _, _, samples in
        writes.withLock { $0.append(samples.first ?? 0) }
        return 0
    }
    let bluetooth = try #require(writer.open(71))
    bluetooth([0.1], mach_absolute_time())
    try await awaitDelivery { writes.withLock { $0.count == 1 } }
    let stale = mach_absolute_time()
    try await Task.sleep(for: .milliseconds(1))
    let usb = try #require(writer.open(71))
    bluetooth([0.2], mach_absolute_time())
    usb([0.3], stale)
    usb([0.4], mach_absolute_time())
    try await awaitDelivery { writes.withLock { $0.count == 3 } }
    _ = writer.open(nil)
    usb([0.5], mach_absolute_time())
    try await awaitDelivery { writes.withLock { $0.count == 4 } }
    #expect(writes.withLock { $0 } == [0.1, 0, 0.4, 0])
}
