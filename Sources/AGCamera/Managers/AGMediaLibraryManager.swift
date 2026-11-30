//
//  AGMediaLibraryManager.swift
//  ag-camera
//

import Photos
import UIKit

@MainActor
class AGMediaLibraryManager {

    private let permissionManager: AGPermissionManager

    init(permissionManager: AGPermissionManager) {
        self.permissionManager = permissionManager
    }

    private func saveChanges(_ changes: @escaping () -> Void) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges(changes)
        } catch {
            throw CameraError.wrapping(error, operation: "Save to Photos")
        }
    }

    func savePhotoToLibrary(_ data: Data) async throws {
        guard await permissionManager.requestPhotoLibraryPermission() else {
            throw CameraError.photoLibraryPermissionDenied
        }

        guard AGPhotoFormat.fileExtension(for: data) != nil else {
            throw CameraError.operationFailed(operation: "Save Photo", reason: "The photo data is not a recognized image. Capture another photo and try saving again.")
        }

        try await saveChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
        }
    }

    func saveLivePhotoToLibrary(_ capture: AGLivePhotoCapture) async throws {
        guard await permissionManager.requestPhotoLibraryPermission() else {
            throw CameraError.photoLibraryPermissionDenied
        }

        try await saveChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: capture.photoData, options: nil)
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            request.addResource(with: .pairedVideo, fileURL: capture.pairedVideoURL, options: options)
        }
    }

    func saveVideoToLibrary(url: URL) async throws {
        guard await permissionManager.requestPhotoLibraryPermission() else {
            throw CameraError.photoLibraryPermissionDenied
        }

        try await saveChanges {
            PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }

        try? FileManager.default.removeItem(at: url)
    }
}
