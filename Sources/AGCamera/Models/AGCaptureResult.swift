import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum AGCaptureKind: Sendable, Equatable { case photo, livePhoto, video }

public struct AGCaptureMetadata: Sendable, Equatable {
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let orientation: Int?
    public let duration: TimeInterval?
    public let frameRate: Double?
    /// Image type identifier (UTI) for photos, video codec FourCC for movies.
    public let codec: String?
    public let hasAudio: Bool?
    /// Original ImageIO properties as a binary property list; may include EXIF/GPS metadata.
    public let imageMetadataPropertyList: Data?
}

/// The host app owns these files. Temporary results are not automatically deleted by the SDK.
/// Call `persist(to:)` to make a durable copy, or `removeFiles()` when no longer needed.
public struct AGCaptureResult: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let kind: AGCaptureKind
    public let fileURL: URL
    public let pairedVideoURL: URL?
    public let mimeType: String
    /// Combined size of all resources, including the paired Live Photo movie.
    public let fileSize: Int64
    public let metadata: AGCaptureMetadata
    public let isTemporary: Bool

    private let ownedDirectory: URL?

    public func persist(to directory: URL) async throws -> AGCaptureResult {
        try await Task.detached {
            try Task.checkCancellation()
            let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                let photo = folder.appendingPathComponent(fileURL.lastPathComponent)
                try FileManager.default.copyItem(at: fileURL, to: photo)
                try Task.checkCancellation()
                var paired: URL?
                if let pairedVideoURL {
                    let destination = folder.appendingPathComponent("paired.mov")
                    try FileManager.default.copyItem(at: pairedVideoURL, to: destination)
                    paired = destination
                }
                return AGCaptureResult(id: id, kind: kind, fileURL: photo, pairedVideoURL: paired,
                    mimeType: mimeType, fileSize: fileSize, metadata: metadata, isTemporary: false, ownedDirectory: folder)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }.value
    }

    /// Removes only this result's resources. Existing copies returned by `persist(to:)` survive.
    public func removeFiles() throws {
        for url in [fileURL, pairedVideoURL].compactMap({ $0 }) where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        if let ownedDirectory,
           (try? FileManager.default.contentsOfDirectory(atPath: ownedDirectory.path).isEmpty) == true {
            try FileManager.default.removeItem(at: ownedDirectory)
        }
    }

    static func photo(data: Data, pairedVideoURL: URL? = nil) async throws -> AGCaptureResult {
        try await Task.detached {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let identifier = CGImageSourceGetType(source) as String?,
                  let type = UTType(identifier),
                  let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight as String] as? Int else {
                throw CameraError.operationFailed(operation: "Capture Result", reason: "The captured image metadata could not be read.")
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AGCamera/Captures/\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                try Task.checkCancellation()
                let file = folder.appendingPathComponent("photo.\(type.preferredFilenameExtension ?? "img")")
                try data.write(to: file, options: .atomic)
                var paired: URL?
                if let pairedVideoURL {
                    let destination = folder.appendingPathComponent("paired.mov")
                    try FileManager.default.copyItem(at: pairedVideoURL, to: destination)
                    paired = destination
                }
                let metadata = AGCaptureMetadata(pixelWidth: width, pixelHeight: height,
                    orientation: properties[kCGImagePropertyOrientation as String] as? Int,
                    duration: nil, frameRate: nil, codec: identifier, hasAudio: nil,
                    imageMetadataPropertyList: try? PropertyListSerialization.data(fromPropertyList: properties, format: .binary, options: 0))
                return AGCaptureResult(id: UUID(), kind: paired == nil ? .photo : .livePhoto,
                    fileURL: file, pairedVideoURL: paired, mimeType: type.preferredMIMEType ?? "application/octet-stream",
                    fileSize: size(of: file) + (paired.map(size(of:)) ?? 0), metadata: metadata,
                    isTemporary: true, ownedDirectory: folder)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }.value
    }

    static func video(url: URL) async throws -> AGCaptureResult {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CameraError.operationFailed(operation: "Capture Result", reason: "The completed recording has no video track.")
        }
        let duration = try await asset.load(.duration).seconds
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let displaySize = naturalSize.applying(transform)
        let frameRate = try await track.load(.nominalFrameRate)
        let descriptions = try await track.load(.formatDescriptions)
        let codec = descriptions.first.map { fourCC(CMFormatDescriptionGetMediaSubType($0)) }
        let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        let metadata = AGCaptureMetadata(pixelWidth: Int(abs(displaySize.width).rounded()), pixelHeight: Int(abs(displaySize.height).rounded()),
            orientation: nil, duration: duration.isFinite ? duration : nil, frameRate: Double(frameRate), codec: codec,
            hasAudio: hasAudio, imageMetadataPropertyList: nil)
        return AGCaptureResult(id: UUID(), kind: .video, fileURL: url, pairedVideoURL: nil, mimeType: "video/quicktime",
            fileSize: size(of: url), metadata: metadata, isTemporary: true, ownedDirectory: nil)
    }

    static func size(of url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private static func fourCC(_ value: FourCharCode) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((value >> $0) & 255) }, encoding: .ascii) ?? String(value)
    }
}
