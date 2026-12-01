import SwiftUI
#if canImport(AGCamera)
import AGCamera
#else
import ag_camera
#endif

/// Custom capture and zoom controls with callback-only, app-owned error UI.
public struct CustomCameraExample: View {
    @State private var model = ExampleCaptureModel()
    public init() {}
    public var body: some View {
        AGCameraView(manager: model.camera)
            .showDefaultControls(false)
            .errorPresentation(.callbackOnly)
            .onError { model.show($0) }
            .safeAreaInset(edge: .bottom) {
                VStack {
                    HStack {
                        Button("Photo") {
                            Task {
                                do { _ = try await model.camera.captureSelectedResult() }
                                catch { model.show(error) }
                            }
                        }
                        .disabled(!model.camera.isPhotoCaptureReady)
                        .accessibilityIdentifier("capture.photo")
                        Button("1×") {
                            Task {
                                do { try await model.camera.setZoom(factor: 1) }
                                catch { model.show(error) }
                            }
                        }
                        .disabled(!model.camera.isSessionRunning)
                    }.buttonStyle(.borderedProminent)
                    ExampleResultBar(model: model)
                }
            }
            .navigationTitle("Custom camera")
            .onAppear { model.appear() }
            .onDisappear { model.disappear() }
    }
}
