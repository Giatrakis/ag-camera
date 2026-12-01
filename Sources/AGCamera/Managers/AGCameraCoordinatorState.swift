import Observation

/// Shared configuration has one owner; the facade forwards rather than keeping a second copy.
@Observable @MainActor
final class AGCameraConfigurationStore {
    var value: AGCameraConfiguration
    init(_ value: AGCameraConfiguration) { self.value = value }
}

/// The selected capture context is shared with the photo workflow. Session/device mutation
/// remains the responsibility of AGSessionManager and the facade's settings operations.
@Observable @MainActor
final class AGCameraCaptureState {
    var isSwitchingCamera = false
    var livePhotoMode: AGLivePhotoMode
    var photoAspectRatio: AGPhotoAspectRatio
    var isLivePhotoAvailable = false

    init(configuration: AGCameraConfiguration) {
        livePhotoMode = configuration.livePhotoMode
        photoAspectRatio = configuration.photoAspectRatio
    }
}
