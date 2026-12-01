import AVFoundation
import Foundation
import Synchronization
import Testing
import UIKit
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

struct AGCameraIntegrationTests {
    @Test
    func audioPoliciesDoNotTreatOptionalOrDisabledAsPermissionErrors() throws {
        #expect(try AGRecordingAudioPolicy.disabled.includesAudio(authorized: true) == false)
        #expect(try AGRecordingAudioPolicy.disabled.includesAudio(authorized: false) == false)
        #expect(try AGRecordingAudioPolicy.optional.includesAudio(authorized: false) == false)
        #expect(try AGRecordingAudioPolicy.optional.includesAudio(authorized: true))
        #expect(try AGRecordingAudioPolicy.required.includesAudio(authorized: true))
        #expect(throws: CameraError.microphonePermissionDenied) {
            try AGRecordingAudioPolicy.required.includesAudio(authorized: false)
        }
    }

    @Test
    func fallbackEventsAreDeliveredWithLoggingDisabledAndOutsideTheLock() throws {
        let log = AGCameraLog(enabled: false)
        let received = Mutex<[AGCameraFallbackEvent]>([])
        log.setFallbackHandler { event in
            received.withLock { $0.append(event) }
            log.setFallbackHandler(nil) // Would deadlock if callbacks ran inside the mutex.
        }
        _ = try AGCameraFallback.automatic.number(2, default: 1, range: 0...1, name: "Torch", log: log)
        let events = received.withLock { $0 }
        #expect(events.count == 1)
        #expect(events.first?.setting == "Torch")
        #expect(events.first?.requestedValue == "2.0")
        #expect(events.first?.appliedValue == "1.0")
    }

    @MainActor @Test
    func callbackOnlyConfigurationAndNewModifiersRemainOnTheView() {
        let manager = AGCameraManager()
        let view = AGCameraView(manager: manager)
            .errorPresentation(.callbackOnly)
            .recordingAudio(.disabled)
            .recordingLimits(.init(maximumDuration: 10, maximumFileSize: 1_000_000))
            .onFallback { _ in }.onCapture { _ in }.onRecordingCompletion { _ in }
        #expect(view.configuration.errorPresentation == .callbackOnly)
        #expect(view.configuration.recordingAudio == .disabled)
        #expect(view.configuration.recordingLimits.maximumDuration == 10)
        #expect(manager.configuration.errorPresentation == .alert)
        #expect(manager.configuration.recordingAudio == .required)
        #expect(manager.appliedSettings == nil)
    }

    @MainActor @Test
    func repeatedIndependentErrorsAreDeliveredAndReportedErrorsAreNotDuplicated() {
        let manager = AGCameraManager()
        var events: [AGCameraErrorEvent] = []
        let observer = manager.addIntegrationObserver { event in
            if case .error(let error) = event { events.append(error) }
        }
        let cursor = manager.lastErrorEvent?.id
        manager.reportViewError(CameraError.permissionDenied, after: cursor)
        manager.reportViewError(CameraError.permissionDenied, after: cursor)
        #expect(events.count == 1)
        manager.reportViewError(CameraError.permissionDenied, after: manager.lastErrorEvent?.id)
        #expect(events.count == 2)
        #expect(events[0].id != events[1].id)
        manager.removeIntegrationObserver(observer)
    }

    @Test
    func recordingLimitsRejectInvalidValuesAndProgressClampsFractions() throws {
        for duration in [Double.nan, .infinity, .greatestFiniteMagnitude, -1, 0] {
            #expect(throws: CameraError.self) { try AGRecordingLimits(maximumDuration: duration).validate() }
        }
        #expect(throws: CameraError.self) { try AGRecordingLimits(maximumFileSize: 0).validate() }
        let progress = AGRecordingProgress(duration: 12, bytes: 200, limits: .init(maximumDuration: 10, maximumFileSize: 100))
        #expect(progress.durationFraction == 1)
        #expect(progress.fileSizeFraction == 1)
        #expect(AGRecordingProgress.zero.durationFraction == nil)
        try AGRecordingLimits().validate()
    }

    @MainActor @Test
    func photoResultsHaveMetadataAndDurableCopiesSurviveTemporaryCleanup() async throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60), format: format).jpegData(withCompressionQuality: 1) { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
        }
        let temporary = try await AGCaptureResult.photo(data: data)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory); try? temporary.removeFiles() }
        let persisted = try await temporary.persist(to: directory)
        #expect(temporary.kind == .photo)
        #expect(temporary.metadata.pixelWidth == 80)
        #expect(temporary.metadata.pixelHeight == 60)
        #expect(temporary.mimeType == "image/jpeg")
        #expect(temporary.fileSize == data.count)
        #expect(temporary.metadata.imageMetadataPropertyList != nil)
        #expect(!persisted.isTemporary)
        #expect(persisted.fileURL != temporary.fileURL)
        try temporary.removeFiles()
        #expect(try Data(contentsOf: persisted.fileURL) == data)
        try persisted.removeFiles()
        #expect(!FileManager.default.fileExists(atPath: persisted.fileURL.path))
    }

    @MainActor @Test
    func livePhotoResultOwnsItsOwnPairedCopyAndFailedCopiesCleanUp() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).pngData { _ in }
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data([1, 2, 3]).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        let result = try await AGCaptureResult.photo(data: data, pairedVideoURL: original)
        defer { try? result.removeFiles() }
        #expect(result.kind == .livePhoto)
        #expect(result.pairedVideoURL != original)
        try FileManager.default.removeItem(at: original)
        #expect(try Data(contentsOf: #require(result.pairedVideoURL)) == Data([1, 2, 3]))
        await #expect(throws: (any Error).self) { try await AGCaptureResult.photo(data: Data([1, 2, 3])) }
    }
}
