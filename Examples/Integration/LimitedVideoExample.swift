import SwiftUI
import AVFoundation
#if canImport(AGCamera)
import AGCamera
#else
import ag_camera
#endif

/// Optional audio, stop thresholds, progress, cancellation, and explicit completion reasons.
public struct LimitedVideoExample: View {
    @State private var model = ExampleCaptureModel(configuration: .init(
        errorPresentation: .callbackOnly, recordingAudio: .optional,
        recordingLimits: .init(maximumDuration: 15, maximumFileSize: 10_000_000)))
    @State private var completion = "Not recorded yet"
    public init() {}
    public var body: some View {
        AGCameraView(manager: model.camera)
            .showDefaultControls(false)
            .sessionPreset(.hd1920x1080)
            .onError { model.show($0) }
            .onRecordingCompletion { event in
                switch event {
                case .finished(_, let reason): completion = "Finished: \(reason)"
                case .cancelled: completion = "Cancelled; unfinished file removed"
                case .failed(let error): completion = error.localizedDescription
                @unknown default: completion = "Unsupported recording completion status"
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack {
                    Text(completion).font(.footnote).accessibilityIdentifier("recording.completion")
                    ProgressView(value: model.camera.recordingProgress.durationFraction ?? 0)
                        .accessibilityIdentifier("recording.progress")
                    HStack {
                        Button(model.camera.isRecording ? "Stop" : "Record") { Task { await recordOrStop() } }
                            .disabled(!model.camera.isSessionRunning || model.camera.isPreparingVideoRecording || model.camera.isFinalizingRecording)
                            .accessibilityIdentifier("recording.toggle")
                        Button("Cancel") {
                            Task {
                                do { try await model.camera.cancelVideoRecording() }
                                catch { model.show(error) }
                            }
                        }
                        .disabled((!model.camera.isRecording && !model.camera.isPreparingVideoRecording) || model.camera.isFinalizingRecording)
                        .accessibilityIdentifier("recording.cancel")
                    }.buttonStyle(.borderedProminent)
                    ExampleResultBar(model: model)
                }.padding(.horizontal)
            }
            .navigationTitle("Limited video")
            .onAppear { model.appear() }
            .onDisappear { model.disappear() }
    }

    private func recordOrStop() async {
        do {
            if model.camera.isRecording { _ = try await model.camera.stopVideoRecordingResult() }
            else { _ = try await model.camera.startVideoRecording() }
        } catch { model.show(error) }
    }
}
