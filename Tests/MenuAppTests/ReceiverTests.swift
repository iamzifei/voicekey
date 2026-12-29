import AVFoundation
import Testing
import os
@testable import MenuApp

/// A real Core Media linear PCM buffer with no microphone session.
private func pcmBuffer(frames: Int, rate: Double = 48_000, channels: UInt32 = 1, integer: Bool = false) throws
    -> CMSampleBuffer
{
    let format = try #require(
        AVAudioFormat(
            commonFormat: integer ? .pcmFormatInt32 : .pcmFormatFloat32,
            sampleRate: rate, channels: channels, interleaved: true))
    let samples = (0..<(frames * Int(channels))).map { Float($0 % 64) / 64 }
    let byteCount = samples.count * MemoryLayout<Float>.stride
    var block: CMBlockBuffer?
    try #require(
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &block) == noErr
    )
    let data = try #require(block)
    let copied = samples.withUnsafeBytes { bytes in
        CMBlockBufferReplaceDataBytes(
            with: bytes.baseAddress!, blockBuffer: data, offsetIntoDestination: 0, dataLength: bytes.count)
    }
    try #require(copied == noErr)
    var buffer: CMSampleBuffer?
    let status = CMAudioSampleBufferCreateWithPacketDescriptions(
        allocator: kCFAllocatorDefault, dataBuffer: data, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
        formatDescription: format.formatDescription, sampleCount: frames, presentationTimeStamp: .zero,
        packetDescriptions: nil, sampleBufferOut: &buffer)
    try #require(status == noErr)
    return try #require(buffer)
}

@Test(arguments: [128, 480, 512, 960, 1024, 3840, 4096, 8192])
func receiverPreservesSamplesAndLimitsPacketSize(frames: Int) throws {
    let buffer = try pcmBuffer(frames: frames)
    let output = OSAllocatedUnfairLock(initialState: [Float]())
    let start = mach_absolute_time()
    let ok = ReceiverAudio.unpack(buffer) { pcm, stamp in
        #expect(!pcm.isEmpty && pcm.count <= 3840)
        #expect(stamp >= start && stamp <= mach_absolute_time())
        output.withLock { $0.append(contentsOf: pcm) }
    }
    #expect(ok)
    let received = output.withLock { $0 }
    let expected = (0..<frames).map { Float($0 % 64) / 64 }
    #expect(received == expected)
}

@Test func receiverRejectsUnexpectedInput() throws {
    for buffer in try [
        pcmBuffer(frames: 8193), pcmBuffer(frames: 512, rate: 44_100),
        pcmBuffer(frames: 1024, channels: 2), pcmBuffer(frames: 1024, integer: true),
    ] {
        let ok = ReceiverAudio.unpack(buffer) { _, _ in Issue.record("Invalid PCM escaped") }
        #expect(!ok)
    }
}
