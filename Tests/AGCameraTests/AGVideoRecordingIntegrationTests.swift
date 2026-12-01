import AVFoundation
import Foundation
import Synchronization
import Testing
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

struct AGVideoRecordingIntegrationTests {
    private func writer() -> AGVideoRecordingWriter {
        AGVideoRecordingWriter(log: AGCameraLog(enabled: false), startupTimeout: 0.3) {
            [AVVideoCodecKey: AVVideoCodecType.h264.rawValue, AVVideoWidthKey: 64, AVVideoHeightKey: 48]
        }
    }

    private func sample(_ index: Int) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        #expect(CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess)
        let pixel = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixel, [])
        if let base = CVPixelBufferGetBaseAddress(pixel) { base.initializeMemory(as: UInt8.self, repeating: 0, count: CVPixelBufferGetDataSize(pixel)) }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        var format: CMVideoFormatDescription?
        #expect(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescriptionOut: &format) == noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(value: Int64(index), timescale: 30), decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        #expect(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel,
            formatDescription: try #require(format), sampleTiming: &timing, sampleBufferOut: &result) == noErr)
        return try #require(result)
    }

    private func audioSample(_ index: Int) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        #expect(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0,
            layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr)
        var buffer: CMBlockBuffer?
        #expect(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: 1920,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: 1920, flags: 0,
            blockBufferOut: &buffer) == kCMBlockBufferNoErr)
        let block = try #require(buffer)
        #expect(CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: 1920) == kCMBlockBufferNoErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: CMTime(value: Int64(index * 960), timescale: 48_000), decodeTimeStamp: .invalid)
        var size = 2
        var result: CMSampleBuffer?
        #expect(CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: try #require(format),
            sampleCount: 960, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
            sampleSizeArray: &size, sampleBufferOut: &result) == noErr)
        return try #require(result)
    }

    @Test(.timeLimit(.minutes(1)))
    func requiredAudioRecordingPreservesAnActualAudioTrack() async throws {
        let writer = writer()
        let id = UUID()
        let start = Task { try await writer.start(codec: .h264, includeAudio: true, recordingID: id) }
        for index in 0..<18 {
            try await Task.sleep(for: .milliseconds(20))
            writer.processVideo(try sample(index))
            writer.processAudio(try audioSample(index * 2))
            writer.processAudio(try audioSample(index * 2 + 1))
        }
        let url = try await start.value
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = await writer.outputSettings()
        #expect(settings?.recordingID == id)
        #expect(settings?.includesAudio == true)
        _ = try await writer.stop()
        let result = try await AGCaptureResult.video(url: url)
        #expect(result.metadata.hasAudio == true)
        #expect((result.metadata.duration ?? 0) > 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func silentRecordingStartsWithVideoOnlyAndReturnsReadableMetadata() async throws {
        let writer = writer()
        let start = Task { try await writer.start(codec: .h264, includeAudio: false) }
        for index in 0..<18 {
            try await Task.sleep(for: .milliseconds(20))
            writer.processVideo(try sample(index))
        }
        let url = try await start.value
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await writer.stop()
        let result = try await AGCaptureResult.video(url: url)
        #expect(result.metadata.pixelWidth == 64)
        #expect(result.metadata.pixelHeight == 48)
        #expect(result.metadata.hasAudio == false)
        #expect((result.metadata.duration ?? 0) > 0)
        #expect(result.fileSize > 0)
        #expect(result.metadata.codec == "avc1")
    }

    @Test(.timeLimit(.minutes(1)))
    func requiredAudioDoesNotStartWithoutAudioAndPendingStartCanBeCancelled() async throws {
        let writer = writer()
        let start = Task { try await writer.start(codec: .h264, includeAudio: true) }
        try await Task.sleep(for: .milliseconds(30))
        writer.processVideo(try sample(0))
        await writer.cancel()
        await #expect(throws: CancellationError.self) { try await start.value }
        // A cancelled start must release its continuation and permit a subsequent recording.
        let second = Task { try await writer.start(codec: .h264, includeAudio: false) }
        for index in 0..<10 { try await Task.sleep(for: .milliseconds(20)); writer.processVideo(try sample(index)) }
        let url = try await second.value
        _ = try await writer.stop()
        try FileManager.default.removeItem(at: url)
    }

    @Test(.timeLimit(.minutes(1)))
    func durationLimitSignalsOnceAndOldTimersCannotStopTheNextRecording() async throws {
        let writer = writer()
        let reasons = Mutex<[AGRecordingStopReason]>([])
        writer.onLimitReached = { _, reason in reasons.withLock { $0.append(reason) } }
        let first = Task { try await writer.start(codec: .h264, includeAudio: false, limits: .init(maximumDuration: 0.15)) }
        for index in 0..<15 { try await Task.sleep(for: .milliseconds(20)); writer.processVideo(try sample(index)) }
        let firstURL = try await first.value
        _ = try await writer.stop()
        defer { try? FileManager.default.removeItem(at: firstURL) }
        #expect(reasons.withLock { $0 } == [.durationLimit])
        let second = Task { try await writer.start(codec: .h264, includeAudio: false) }
        for index in 0..<15 { try await Task.sleep(for: .milliseconds(20)); writer.processVideo(try sample(index)) }
        let secondURL = try await second.value
        _ = try await writer.stop()
        defer { try? FileManager.default.removeItem(at: secondURL) }
        #expect(reasons.withLock { $0 } == [.durationLimit])
    }
    @Test(.timeLimit(.minutes(1)))
    func optionalAudioFallsBackIfNoAudioSamplesArrive() async throws {
        let writer = writer()
        let start = Task { try await writer.start(codec: .h264, includeAudio: true, audioMayFallback: true) }
        for index in 0..<20 { try await Task.sleep(for: .milliseconds(20)); writer.processVideo(try sample(index)) }
        let url = try await start.value
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await writer.stop()
        let result = try await AGCaptureResult.video(url: url)
        #expect(result.metadata.hasAudio == false)
    }

    @Test(.timeLimit(.minutes(1)))
    func fileSizeThresholdSignalsOnceFromMeasuredBytes() async throws {
        let writer = writer()
        let reasons = Mutex<[AGRecordingStopReason]>([])
        writer.onLimitReached = { _, reason in reasons.withLock { $0.append(reason) } }
        let start = Task { try await writer.start(codec: .h264, includeAudio: false, limits: .init(maximumFileSize: 1)) }
        for index in 0..<25 {
            try await Task.sleep(for: .milliseconds(20))
            writer.processVideo(try sample(index))
            _ = await writer.progress()
        }
        let url = try await start.value
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await writer.stop()
        #expect(reasons.withLock { $0 } == [.fileSizeLimit])
    }

    @Test(.timeLimit(.minutes(1)))
    func manuallyStoppedRecordingCannotLimitItsSuccessor() async throws {
        let writer = writer()
        let reasons = Mutex<[AGRecordingStopReason]>([])
        writer.onLimitReached = { _, reason in reasons.withLock { $0.append(reason) } }
        let first = Task { try await writer.start(codec: .h264, includeAudio: false, limits: .init(maximumDuration: 0.6)) }
        for index in 0..<6 { try await Task.sleep(for: .milliseconds(20)); writer.processVideo(try sample(index)) }
        let firstURL = try await first.value
        _ = try await writer.stop()
        defer { try? FileManager.default.removeItem(at: firstURL) }
        let second = Task { try await writer.start(codec: .h264, includeAudio: false) }
        for index in 0..<40 { try await Task.sleep(for: .milliseconds(20)); writer.processVideo(try sample(index)) }
        let secondURL = try await second.value
        _ = try await writer.stop()
        defer { try? FileManager.default.removeItem(at: secondURL) }
        #expect(reasons.withLock { $0 }.isEmpty)
    }

}
