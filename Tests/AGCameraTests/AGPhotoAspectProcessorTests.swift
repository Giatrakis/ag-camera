import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

@MainActor
struct AGPhotoAspectProcessorTests {
    @Test(arguments: [
        (AGPhotoAspectRatio.fourThree, 400, 300),
        (.sixteenNine, 400, 225),
        (.square, 300, 300)
    ])
    func cropsLandscapePhotoToSelectedAspect(
        aspect: AGPhotoAspectRatio,
        expectedWidth: Int,
        expectedHeight: Int
    ) throws {
        let source = try makePhoto(width: 400, height: 300)
        let cropped = try AGPhotoAspectProcessor.crop(source, to: aspect)
        let imageSource = try #require(CGImageSourceCreateWithData(cropped as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any])

        #expect(image.width == expectedWidth)
        #expect(image.height == expectedHeight)
        #expect(properties[kCGImagePropertyOrientation as String] as? Int == 1)
        #expect(AGPhotoFormat.fileExtension(for: cropped) == "jpg")
    }

    @Test
    func aspectSelectionUpdatesConfiguration() {
        let manager = AGCameraManager()
        manager.setPhotoAspectRatio(.square)

        #expect(manager.photoAspectRatio == .square)
        #expect(manager.configuration.photoAspectRatio == .square)
    }

    @Test
    func cropsPortraitPhotoWithoutChangingOrientation() throws {
        let source = try makePhoto(width: 300, height: 400)
        let cropped = try AGPhotoAspectProcessor.crop(source, to: .sixteenNine)
        let imageSource = try #require(CGImageSourceCreateWithData(cropped as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any])

        #expect(image.width == 225)
        #expect(image.height == 400)
        #expect(properties[kCGImagePropertyOrientation as String] as? Int == 1)
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8], [false, true])
    func normalizesPixelsToMatchEXIFDisplayIncludingMirroring(orientation: Int, portraitPixels: Bool) throws {
        let source = try makePhoto(width: portraitPixels ? 300 : 400,
            height: portraitPixels ? 400 : 300, orientation: orientation)
        let expected = try #require(UIImage(data: source))
        let data = try AGPhotoAspectProcessor.crop(source, to: .fourThree)
        let actual = try #require(UIImage(data: data))
        let pixels = try #require(actual.cgImage)
        let properties = try properties(of: data)

        // A raw decoder / upload receiver sees the same dimensions as an EXIF-aware UI.
        #expect(actual.imageOrientation == .up)
        #expect(pixels.width == Int(expected.size.width))
        #expect(pixels.height == Int(expected.size.height))
        #expect(properties[kCGImagePropertyOrientation as String] as? Int == 1)
        let expectedColors = try samples(expected)
        let actualColors = try samples(actual)
        #expect(zip(expectedColors, actualColors).allSatisfy { abs(Int($0) - Int($1)) < 15 })
    }

    @Test(arguments: [6, 8], [UTType.jpeg, .heic])
    func landscapeCaptureRemainsLandscapeInImageDataAndResult(orientation: Int, type: UTType) async throws {
        // Camera sensors can store portrait pixels tagged for landscape display.
        let source = try makePhoto(width: 300, height: 400, orientation: orientation, type: type)
        let data = try AGPhotoAspectProcessor.crop(source, to: .sixteenNine)
        let image = try #require(UIImage(data: data))
        let result = try await AGCaptureResult.photo(data: data)
        defer { try? result.removeFiles() }
        let uploaded = try #require(CGImageSourceCreateWithData(Data(contentsOf: result.fileURL) as CFData, nil))
        let pixels = try #require(CGImageSourceCreateImageAtIndex(uploaded, 0, nil))

        #expect(image.imageOrientation == .up)
        #expect(image.size == CGSize(width: 400, height: 225))
        #expect(pixels.width == 400)
        #expect(pixels.height == 225)
        #expect(result.metadata.pixelWidth == 400)
        #expect(result.metadata.pixelHeight == 225)
        #expect(result.metadata.orientation == 1)
        #expect(result.metadata.codec == type.identifier)
    }

    @Test
    func normalizationKeepsPhotoMetadataAndLivePhotoIdentifier() throws {
        let source = try makePhoto(width: 400, height: 300, orientation: 6)
        let before = try properties(of: source)
        let after = try properties(of: AGPhotoAspectProcessor.crop(source, to: .sixteenNine))
        let originalMaker = try #require(before[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any])
        let maker = try #require(after[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any])
        #expect(originalMaker["17"] as? String == "E5F45DC4-D61B-4A53-9A2E-B2803382FEC3")
        #expect(maker["17"] as? String == originalMaker["17"] as? String)
        let exif = try #require(after[kCGImagePropertyExifDictionary as String] as? [String: Any])
        #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:12:01 10:00:00")
        #expect(exif[kCGImagePropertyExifPixelXDimension as String] as? Int == 225)
        #expect(exif[kCGImagePropertyExifPixelYDimension as String] as? Int == 400)
        let tiff = try #require(after[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        #expect(tiff[kCGImagePropertyTIFFOrientation as String] as? Int == 1)
    }

    @Test
    func uprightPhotoWithMatchingAspectAvoidsReencoding() throws {
        let data = try makePhoto(width: 400, height: 300)
        #expect(try AGPhotoAspectProcessor.crop(data, to: .fourThree) == data)
    }

    private func properties(of data: Data) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    /// UIKit supplies an independent EXIF-aware reference, with a different color in each corner.
    private func samples(_ image: UIImage) throws -> [UInt8] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format).image { context in
            context.cgContext.interpolationQuality = .none
            image.draw(in: CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let cgImage = try #require(rendered.cgImage)
        let data = try #require(cgImage.dataProvider?.data) as Data
        return (0..<2).flatMap { row in Array(data[(row * cgImage.bytesPerRow)..<(row * cgImage.bytesPerRow + 8)]) }
    }

    private func makePhoto(width: Int, height: Int, orientation: Int = 1, type: UTType = .jpeg) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            let halfWidth = CGFloat(width) / 2
            let halfHeight = CGFloat(height) / 2
            for (index, color) in [UIColor.red, .green, .blue, .yellow].enumerated() {
                color.setFill()
                context.fill(CGRect(x: CGFloat(index % 2) * halfWidth, y: CGFloat(index / 2) * halfHeight,
                    width: halfWidth, height: halfHeight))
            }
        }
        let cgImage = try #require(image.cgImage)
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data, type.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFOrientation: orientation],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:01 10:00:00"],
            kCGImagePropertyMakerAppleDictionary: ["17": "E5F45DC4-D61B-4A53-9A2E-B2803382FEC3"]
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
