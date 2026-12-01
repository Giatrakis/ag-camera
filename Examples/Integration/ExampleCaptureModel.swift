import Foundation
import Observation
import SwiftUI
#if canImport(AGCamera)
import AGCamera
#else
import ag_camera
#endif

/// App-owned file handling shared by the examples. No SDK internals are accessed.
@Observable @MainActor
public final class ExampleCaptureModel {
    public let camera: AGCameraManager
    public private(set) var latest: AGCaptureResult?
    public private(set) var message = "Ready"
    public private(set) var isSaving = false
    public private(set) var lastFallbackMessage: String?
    private var isVisible = true
    private var savingResultID: UUID?
    private var deferredRemoval: [AGCaptureResult] = []

    public init(configuration: AGCameraConfiguration? = nil) {
        camera = AGCameraManager(configuration: configuration)
        // A manager callback also handles results finishing after the screen has disappeared.
        camera.onCapture = { [weak self] result in
            guard let self else { try? result.removeFiles(); return }
            self.receive(result)
        }
        camera.onError = { [weak self] error in self?.show(error) }
        camera.onFallback = { [weak self] event in
            self?.lastFallbackMessage = "\(event.setting): \(event.requestedValue) → \(event.appliedValue)"
        }
    }

    public func appear() { isVisible = true }

    public func receive(_ result: AGCaptureResult) {
        guard isVisible else { if result.isTemporary { try? result.removeFiles() }; return }
        let previous = latest
        latest = result
        message = "Captured \(result.metadata.pixelWidth) × \(result.metadata.pixelHeight), \(result.fileSize) bytes"
        if let previous, previous.id != result.id, previous.isTemporary {
            if previous.id == savingResultID { deferredRemoval.append(previous) }
            else { try? previous.removeFiles() }
        }
    }

    public func show(_ error: Error) { message = error.localizedDescription }

    public func save() async {
        guard let source = latest, source.isTemporary, !isSaving else { return }
        isSaving = true
        savingResultID = source.id
        defer {
            isSaving = false; savingResultID = nil
            for result in deferredRemoval { try? result.removeFiles() }
            deferredRemoval.removeAll()
            if !isVisible { discardTemporary() }
        }
        do {
            let directory = URL.documentsDirectory.appendingPathComponent("AGCameraExamples", isDirectory: true)
            let saved = try await source.persist(to: directory)
            if latest?.id == source.id { latest = saved }
            try source.removeFiles()
            message = "Saved in Documents/AGCameraExamples"
        } catch { show(error) }
    }

    public func discardTemporary() {
        guard !isSaving else { return }
        if let latest, latest.isTemporary { try? latest.removeFiles() }
        latest = nil // Saved files are deliberately retained in Documents.
    }

    public func disappear() {
        isVisible = false
        discardTemporary()
        let camera = camera
        Task { @MainActor in
            if camera.isFinalizingRecording {
                // A result finishing offscreen is cleaned by the manager callback above.
                _ = try? await camera.stopVideoRecordingResult()
            } else {
                try? await camera.cancelVideoRecording()
            }
        }
    }
}

@MainActor
struct ExampleResultBar: View {
    @Bindable var model: ExampleCaptureModel
    var body: some View {
        VStack(spacing: 8) {
            Text(model.message).font(.footnote).accessibilityIdentifier("capture.status")
            if let fallback = model.lastFallbackMessage {
                Text(fallback).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("capture.fallback")
            }
            HStack {
                Button("Save copy") { Task { await model.save() } }
                    .disabled(model.latest?.isTemporary != true || model.isSaving)
                    .accessibilityIdentifier("capture.save")
                Button("Discard / clear") { model.discardTemporary() }
                    .disabled(model.latest == nil || model.isSaving)
            }
        }
        .padding().frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }
}
