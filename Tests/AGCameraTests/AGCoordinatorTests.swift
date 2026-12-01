import AVFoundation
import Foundation
import ImageIO
import Observation
import Synchronization
import Testing
import UIKit
import UniformTypeIdentifiers
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

@MainActor
private final class Suspension<Value> {
    private var continuation: CheckedContinuation<Value, Never>?
    let entered: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    init() { (entered, signal) = AsyncStream.makeStream() }
    func wait() async -> Value {
        await withCheckedContinuation { continuation in self.continuation = continuation; signal.yield(()) }
    }
    func resume(_ value: Value) { let pending = continuation; continuation = nil; pending?.resume(returning: value) }
}

@MainActor
private final class RecordingBackend: AGRecordingBackend {
    var isRecording = false
    var onRecordingStateChanged: ((Bool, TimeInterval) -> Void)?
    var onRecordingProgress: ((AGRecordingProgress) -> Void)?
    var onRecordingOutputSettings: ((AGRecordingOutputSettings) -> Void)?
    var onRecordingLimitReached: ((UUID, AGRecordingStopReason) -> Void)?
    var authorized = true
    var authorizationCalls = 0
    var startCalls = 0
    var stopCalls = 0
    var cancelCalls = 0
    var preparedAudio: [Bool] = []
    var startedAudio: [Bool] = []
    var recordingIDs: [UUID] = []
    var authorization: Suspension<Bool>?
    var stopping: Suspension<Void>?
    var cancelling: Suspension<Void>?
    var restoring: Suspension<Void>?
    var failAudioSetup = false
    var signalLimitDuringStart: AGRecordingStopReason?
    let url = URL(fileURLWithPath: "/unused-recording.mov")

    func authorizeAudio(handlePermissions: Bool) async -> Bool {
        authorizationCalls += 1
        if let authorization { return await authorization.wait() }
        return authorized
    }
    func prepare(configuration: AGCameraConfiguration, includeAudio: Bool) async throws {
        preparedAudio.append(includeAudio)
        if includeAudio && failAudioSetup { throw CameraError.microphonePermissionDenied }
    }
    func configure(configuration: AGCameraConfiguration) async throws {}
    func start(configuration: AGCameraConfiguration, includeAudio: Bool, limits: AGRecordingLimits,
               recordingID: UUID, audioMayFallback: Bool) async throws -> URL {
        startCalls += 1; startedAudio.append(includeAudio); recordingIDs.append(recordingID)
        isRecording = true; onRecordingStateChanged?(true, 0)
        if let signalLimitDuringStart { onRecordingLimitReached?(recordingID, signalLimitDuringStart) }
        return url
    }
    func stop() async throws -> URL {
        stopCalls += 1
        if let stopping { await stopping.wait() }
        isRecording = false; onRecordingStateChanged?(false, 0)
        return url
    }
    func cancel() async {
        cancelCalls += 1
        if let cancelling { await cancelling.wait() }
        isRecording = false; onRecordingStateChanged?(false, 0)
    }
    func restoreLivePhotos(configuration: AGCameraConfiguration) async {
        if let restoring { await restoring.wait() }
    }
}

@MainActor
private final class PhotoBackend: AGPhotoCaptureBackend {
    let data: Data
    var fallbackConfigurations: [AGCameraConfiguration] = []
    var liveCalls = 0
    var liveCapture: AGLivePhotoCapture?
    init(data: Data) { self.data = data }
    func capturePhoto() async throws -> Data { data }
    func captureLivePhoto() async throws -> AGLivePhotoCapture {
        liveCalls += 1
        if let liveCapture { return liveCapture }
        throw CameraError.livePhotoUnavailable
    }
    func configureFallbacks(_ configuration: AGCameraConfiguration) { fallbackConfigurations.append(configuration) }
}

@MainActor
private final class LifecycleBackend: AGSessionLifecycleBackend {
    var starts: [@Sendable (Bool) -> Void] = []
    var stops: [@Sendable (Bool) -> Void] = []
    func startSession(completion: @escaping @Sendable (Bool) -> Void) { starts.append(completion) }
    func stopSession(completion: @escaping @Sendable (Bool) -> Void) { stops.append(completion) }
}

@MainActor
struct AGCoordinatorTests {
    private func imageData() -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).jpegData(withCompressionQuality: 1) { _ in }
    }

    private func recording(_ backend: RecordingBackend, audio: AGRecordingAudioPolicy = .disabled,
                           result: AGCaptureResult) -> (AGRecordingCoordinator, AGCameraEventHub) {
        let config = AGCameraConfiguration(recordingAudio: audio)
        let log = AGCameraLog(enabled: false)
        let hub = AGCameraEventHub(log: log)
        return (AGRecordingCoordinator(backend: backend, configuration: AGCameraConfigurationStore(config),
            captureState: AGCameraCaptureState(configuration: config), events: hub, log: log, makeResult: { _ in result }), hub)
    }

    @Test(.timeLimit(.minutes(1)))
    func finalizationRemainsSharedThroughRestorationAndPublishesOnce() async throws {
        let result = try await AGCaptureResult.photo(data: imageData())
        defer { try? result.removeFiles() }
        let backend = RecordingBackend(); backend.restoring = Suspension()
        let (coordinator, hub) = recording(backend, result: result)
        var completions: [AGRecordingCompletion] = []
        hub.onRecordingCompletion = { completions.append($0) }
        _ = try await coordinator.startVideoRecording()
        let first = Task { try await coordinator.stopVideoRecordingResult() }
        _ = await backend.restoring?.entered.first(where: { true })
        #expect(coordinator.isFinalizingRecording)
        await #expect(throws: CameraError.self) { try await coordinator.startVideoRecording() }
        await #expect(throws: CameraError.self) { try await coordinator.cancelVideoRecording() }
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let second = Task { signal.yield(()); return try await coordinator.stopVideoRecordingResult() }
        _ = await entered.first(where: { true })
        backend.restoring?.resume(())
        #expect(try await first.value == result)
        #expect(try await second.value == result)
        #expect(backend.stopCalls == 1)
        #expect(completions == [.finished(result, reason: .user)])
        #expect(!coordinator.isFinalizingRecording)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellationWhileAwaitingPermissionNeverStartsOrDuplicatesCompletion() async throws {
        let result = try await AGCaptureResult.photo(data: imageData())
        defer { try? result.removeFiles() }
        let backend = RecordingBackend(); backend.authorization = Suspension()
        let (coordinator, hub) = recording(backend, audio: .required, result: result)
        var completions: [AGRecordingCompletion] = []
        hub.onRecordingCompletion = { completions.append($0) }
        let pending = Task { try await coordinator.startVideoRecording() }
        _ = await backend.authorization?.entered.first(where: { true })
        try await coordinator.cancelVideoRecording()
        try await coordinator.cancelVideoRecording()
        backend.authorization?.resume(true)
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(backend.startCalls == 0)
        #expect(backend.cancelCalls == 1)
        #expect(completions == [.cancelled])
        #expect(hub.error == nil)
        #expect(!coordinator.isPreparingVideoRecording)
    }

    @Test(.timeLimit(.minutes(1)))
    func concurrentCancellationsAwaitTheSameCleanup() async throws {
        let result = try await AGCaptureResult.photo(data: imageData())
        defer { try? result.removeFiles() }
        let backend = RecordingBackend(); backend.cancelling = Suspension()
        let (coordinator, hub) = recording(backend, result: result)
        var completions: [AGRecordingCompletion] = []
        hub.onRecordingCompletion = { completions.append($0) }
        _ = try await coordinator.startVideoRecording()
        let first = Task { try await coordinator.cancelVideoRecording() }
        _ = await backend.cancelling?.entered.first(where: { true })
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let second = Task { signal.yield(()); try await coordinator.cancelVideoRecording() }
        _ = await entered.first(where: { true })
        backend.cancelling?.resume(())
        try await first.value; try await second.value
        #expect(!coordinator.isRecording)
        #expect(coordinator.lastVideoURL == nil)
        #expect(backend.cancelCalls == 1)
        #expect(completions == [.cancelled])
    }

    @Test
    func optionalAudioRetriesOnlyWhenAudioWasRequested() async throws {
        let result = try await AGCaptureResult.photo(data: imageData())
        defer { try? result.removeFiles() }
        let backend = RecordingBackend(); backend.failAudioSetup = true
        let (coordinator, _) = recording(backend, audio: .optional, result: result)
        _ = try await coordinator.startVideoRecording()
        #expect(backend.preparedAudio == [true, false])
        #expect(backend.startedAudio == [false])
        _ = try await coordinator.stopVideoRecording()
    }

    @Test(.timeLimit(.minutes(1)))
    func staleLimitsCannotFinalizeAnotherRecordingAndStartupLimitsAreDelivered() async throws {
        let result = try await AGCaptureResult.photo(data: imageData())
        defer { try? result.removeFiles() }
        let backend = RecordingBackend()
        let (coordinator, hub) = recording(backend, result: result)
        _ = try await coordinator.startVideoRecording()
        let oldID = try #require(backend.recordingIDs.first)
        _ = try await coordinator.stopVideoRecording()
        _ = try await coordinator.startVideoRecording()
        backend.onRecordingLimitReached?(oldID, .fileSizeLimit)
        #expect(backend.stopCalls == 1)
        _ = try await coordinator.stopVideoRecording()
        backend.signalLimitDuringStart = .durationLimit
        let (completed, signal) = AsyncStream<AGRecordingCompletion>.makeStream()
        hub.onRecordingCompletion = { signal.yield($0) }
        _ = try await coordinator.startVideoRecording()
        let completion = await completed.first(where: { _ in true })
        #expect(completion == .finished(result, reason: .durationLimit))
        #expect(backend.stopCalls == 3)
    }

    @Test(.timeLimit(.minutes(1)))
    func failedSharedFinalizationReportsOneErrorAndOneCompletion() async throws {
        let backend = RecordingBackend(); backend.stopping = Suspension()
        let config = AGCameraConfiguration(recordingAudio: .disabled)
        let log = AGCameraLog(enabled: false)
        let hub = AGCameraEventHub(log: log)
        let coordinator = AGRecordingCoordinator(backend: backend, configuration: AGCameraConfigurationStore(config),
            captureState: AGCameraCaptureState(configuration: config), events: hub, log: log,
            makeResult: { _ in throw CameraError.recordingFailed })
        var errors: [CameraError] = []
        var completions: [AGRecordingCompletion] = []
        hub.onError = { errors.append($0) }
        hub.onRecordingCompletion = { completions.append($0) }
        _ = try await coordinator.startVideoRecording()
        let first = Task { try await coordinator.stopVideoRecordingResult() }
        _ = await backend.stopping?.entered.first(where: { true })
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let second = Task { signal.yield(()); return try await coordinator.stopVideoRecordingResult() }
        _ = await entered.first(where: { true })
        backend.stopping?.resume(())
        await #expect(throws: CameraError.recordingFailed) { try await first.value }
        await #expect(throws: CameraError.recordingFailed) { try await second.value }
        #expect(errors == [.recordingFailed])
        #expect(completions == [.failed(.recordingFailed)])
        #expect(!coordinator.isFinalizingRecording)
        #expect(backend.stopCalls == 1)
    }

    @Test
    func dataOnlyPhotosDoNotAllocateResultsUntilSubscribed() async throws {
        let config = AGCameraConfiguration()
        let log = AGCameraLog(enabled: false)
        let hub = AGCameraEventHub(log: log)
        let backend = PhotoBackend(data: imageData())
        let coordinator = AGPhotoCaptureCoordinator(backend: backend, configuration: AGCameraConfigurationStore(config),
            captureState: AGCameraCaptureState(configuration: config), events: hub, log: log, microphoneAuthorized: { false })
        _ = try await coordinator.capturePhoto()
        #expect(hub.lastCaptureResult == nil)
        let observer = hub.addObserver(captureResults: true) { _ in }
        _ = try await coordinator.capturePhoto()
        let result = try #require(hub.lastCaptureResult)
        defer { try? result.removeFiles() }
        #expect(result.kind == .photo)
        hub.removeObserver(observer)
        #expect(!hub.wantsCaptureResults)
    }

    @Test
    func photoWorkflowKeepsCallbackOrderAndUsesOnlyOneResultOwner() async throws {
        let config = AGCameraConfiguration()
        let log = AGCameraLog(enabled: false)
        let hub = AGCameraEventHub(log: log)
        let backend = PhotoBackend(data: imageData())
        let coordinator = AGPhotoCaptureCoordinator(backend: backend, configuration: AGCameraConfigurationStore(config),
            captureState: AGCameraCaptureState(configuration: config), events: hub, log: log, microphoneAuthorized: { true })
        var order: [String] = []
        coordinator.onPhotoCapture = { _ in order.append("image") }
        hub.onCapture = { _ in order.append("result") }
        let result = try await coordinator.capturePhotoResult()
        defer { try? result.removeFiles() }
        #expect(order == ["image", "result"])
        #expect(hub.lastCaptureResult == result)
        #expect(coordinator.lastCapturedPhotoData == backend.data)
    }

    @Test(arguments: [false, true])
    func landscapePhotoWorkflowDeliversMatchingImageDataAndUploadFile(live: Bool) async throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 64), format: format).image { _ in }
        let encoded = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(image.cgImage), [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let pairedURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data([1, 2, 3]).write(to: pairedURL)
        defer { try? FileManager.default.removeItem(at: pairedURL) }
        let backend = PhotoBackend(data: encoded as Data)
        backend.liveCapture = AGLivePhotoCapture(photoData: encoded as Data, pairedVideoURL: pairedURL)
        let config = AGCameraConfiguration(livePhotoMode: live ? .on : .off)
        let log = AGCameraLog(enabled: false)
        let hub = AGCameraEventHub(log: log)
        let state = AGCameraCaptureState(configuration: config)
        state.isLivePhotoAvailable = live
        let coordinator = AGPhotoCaptureCoordinator(backend: backend, configuration: AGCameraConfigurationStore(config),
            captureState: state, events: hub, log: log, microphoneAuthorized: { true })
        var delivered: UIImage?
        coordinator.onPhotoCapture = { delivered = $0 }
        coordinator.onLivePhotoCapture = { delivered = UIImage(data: $0.photoData) }
        let result = try await coordinator.captureSelectedResult()
        defer { try? result.removeFiles() }
        let display = try #require(delivered)
        let uploaded = try Data(contentsOf: result.fileURL)
        let pixels = try #require(UIImage(data: uploaded)?.cgImage)

        #expect(display.size == CGSize(width: 64, height: 48))
        #expect(display.imageOrientation == .up)
        #expect(pixels.width == 64)
        #expect(pixels.height == 48)
        #expect(result.metadata.pixelWidth == 64)
        #expect(result.metadata.pixelHeight == 48)
        #expect(result.kind == (live ? .livePhoto : .photo))
        if live {
            #expect(coordinator.lastCapturedLivePhoto?.photoData == uploaded)
            #expect(try Data(contentsOf: #require(result.pairedVideoURL)) == Data([1, 2, 3]))
        } else {
            #expect(coordinator.lastCapturedPhotoData == uploaded)
            #expect(coordinator.capturedImage?.imageOrientation == .up)
        }
    }

    @Test
    func facadePreservesObservationAndWritableLegacyProperties() {
        let manager = AGCameraManager()
        let changes = Mutex(0)
        withObservationTracking { _ = manager.capturedImage } onChange: { changes.withLock { $0 += 1 } }
        manager.capturedImage = UIImage()
        #expect(changes.withLock { $0 } == 1)
        withObservationTracking { _ = manager.configuration.defaultZoomScale } onChange: { changes.withLock { $0 += 1 } }
        manager.configuration.defaultZoomScale = 2
        #expect(changes.withLock { $0 } == 2)
        #expect(manager.configuration.defaultZoomScale == 2)
    }

    @Test
    func lifecycleDeduplicatesStartsAndIgnoresStaleCompletions() async {
        let backend = LifecycleBackend()
        let lifecycle = AGCameraLifecycleCoordinator(backend: backend)
        lifecycle.startSession(); lifecycle.startSession()
        #expect(backend.starts.count == 1)
        lifecycle.stopSession()
        lifecycle.startSession()
        backend.starts[1](true)
        for _ in 0..<20 { await Task.yield() }
        #expect(lifecycle.isSessionRunning)
        backend.stops[0](false) // A previous stop must not overwrite the latest start.
        for _ in 0..<20 { await Task.yield() }
        #expect(lifecycle.isSessionRunning)
        lifecycle.background()
        #expect(!lifecycle.isSessionRunning)
        lifecycle.foreground(hasPermission: false, isConfigured: true)
        #expect(backend.starts.count == 2)
    }
}
