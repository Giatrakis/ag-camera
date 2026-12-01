import SwiftUI
#if canImport(AGCamera)
import AGCamera
#else
import ag_camera
#endif

/// Built-in controls, structured results, and app-owned persistence.
public struct BuiltInCameraExample: View {
    @State private var model = ExampleCaptureModel()
    public init() {}
    public var body: some View {
        AGCameraView(manager: model.camera)
            .onCapture { model.receive($0) }
            .safeAreaInset(edge: .bottom) { ExampleResultBar(model: model) }
            .navigationTitle("Built-in camera")
            .onAppear { model.appear() }
            .onDisappear { model.disappear() }
    }
}
