import CoreGraphics
import CoreImage
import Foundation
import ImageIO

enum AGPhotoAspectProcessor {
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    static func crop(_ data: Data, to aspectRatio: AGPhotoAspectRatio, fallback: AGCameraFallback = .disabled, log: AGCameraLog? = nil) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let encodedImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let type = CGImageSourceGetType(source) else {
            throw CameraError.operationFailed(operation: "Photo Processing", reason: "The captured photo data could not be decoded. Capture another photo and try again.")
        }

        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        let orientation = CGImagePropertyOrientation(rawValue: (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.uint32Value ?? 1) ?? .up
        let image: CGImage
        if orientation == .up {
            image = encodedImage
        } else {
            // Bake EXIF rotation/mirroring into pixels so UIImage, file uploads, and readers
            // that ignore EXIF all agree. Keep the source color space and component precision.
            let oriented = CIImage(cgImage: encodedImage).oriented(orientation)
            // RGBA rendering needs an RGB space; grayscale JPEGs may have a monochrome profile.
            let colorSpace = encodedImage.colorSpace?.model == .rgb
                ? encodedImage.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
            guard let upright = context.createCGImage(oriented, from: oriented.extent,
                format: encodedImage.bitsPerComponent > 8 ? .RGBAh : .RGBA8,
                colorSpace: colorSpace) else {
                throw CameraError.operationFailed(operation: "Photo Orientation", reason: "The captured photo could not be rotated to its capture orientation. Capture another photo and try again.")
            }
            image = upright
        }

        func originalPhoto(reason: String) -> Data {
            if orientation != .up {
                log?.fallback(setting: "Photo Orientation", requested: "Upright pixels", applied: "Original EXIF orientation \(orientation.rawValue)", reason: reason)
            }
            log?.fallback(setting: "Photo Aspect Ratio", requested: aspectRatio.title, applied: "Original dimensions", reason: reason)
            return data
        }
        let width = image.width
        let height = image.height
        let targetRatio = width >= height
            ? aspectRatio.landscapeRatio
            : 1.0 / aspectRatio.landscapeRatio
        let currentRatio = Double(width) / Double(height)
        let needsCrop = abs(currentRatio - targetRatio) > 0.001
        guard needsCrop || orientation != .up else { return data }

        let cropWidth = currentRatio > targetRatio
            ? Int((Double(height) * targetRatio).rounded(.down)) : width
        let cropHeight = currentRatio > targetRatio
            ? height : Int((Double(width) / targetRatio).rounded(.down))
        let rect = CGRect(
            x: (width - cropWidth) / 2,
            y: (height - cropHeight) / 2,
            width: cropWidth,
            height: cropHeight
        )
        guard let cropped = needsCrop ? image.cropping(to: rect) : image else {
            if fallback == .automatic { return originalPhoto(reason: "Cropping failed.") }
            throw CameraError.operationFailed(operation: "Photo Processing", reason: "The photo could not be cropped to the selected aspect ratio. Choose another aspect ratio and try again.")
        }

        let output = NSMutableData()
        guard let imageDestination = CGImageDestinationCreateWithData(output, type, 1, nil) else {
            if fallback == .automatic { return originalPhoto(reason: "An image encoder is unavailable.") }
            throw CameraError.operationFailed(operation: "Photo Processing", reason: "An encoder is unavailable for this photo format. Choose another photo format and try again.")
        }
        properties[kCGImagePropertyPixelWidth as String] = cropped.width
        properties[kCGImagePropertyPixelHeight as String] = cropped.height
        properties[kCGImagePropertyOrientation as String] = CGImagePropertyOrientation.up.rawValue
        properties[kCGImageDestinationLossyCompressionQuality as String] = 1.0
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = CGImagePropertyOrientation.up.rawValue
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = cropped.width
            exif[kCGImagePropertyExifPixelYDimension as String] = cropped.height
            properties[kCGImagePropertyExifDictionary as String] = exif
        }
        CGImageDestinationAddImage(imageDestination, cropped, properties as CFDictionary)
        guard CGImageDestinationFinalize(imageDestination) else {
            if fallback == .automatic { return originalPhoto(reason: "Encoding the processed image failed.") }
            throw CameraError.operationFailed(operation: "Photo Processing", reason: "The photo could not be encoded with its capture orientation and selected aspect ratio. Capture another photo or choose another format.")
        }
        return output as Data
    }
}
