//
//  ImageTools.swift
//  Cutout
//
//  Converting, shrinking and cleaning images, cutting out the subject, and reading the text in them.
//

import Foundation
import ImageIO
import CoreImage
import CoreGraphics
import UniformTypeIdentifiers
import Vision

nonisolated enum ImageFormat: String, CaseIterable, Sendable {
    case png, jpeg, heic, webp

    var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    var title: String { self == .jpeg ? "JPEG" : rawValue.uppercased() }

    var typeIdentifier: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        case .webp: return "org.webmproject.webp"
        }
    }

    /// Formats with no transparency, which an image with some is flattened for.
    var hasAlpha: Bool { self == .png || self == .webp || self == .heic }

    /// The format a file already is, if it is one of these.
    static func of(_ url: URL) -> ImageFormat? {
        switch url.pathExtension.lowercased() {
        case "png": return .png
        case "jpg", "jpeg": return .jpeg
        case "heic", "heif": return .heic
        case "webp": return .webp
        default: return nil
        }
    }
}

nonisolated enum ImageTools {
    // MARK: - Reading

    /// The picture with its rotation applied, so no orientation tag is needed afterwards.
    static func load(_ url: URL) throws -> CGImage {
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw FileToolError("Couldn't open \(url.lastPathComponent) as an image.")
        }
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: space])
        guard let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: space) else {
            throw FileToolError("Couldn't read the pixels of \(url.lastPathComponent).")
        }
        return cg
    }

    static func size(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        // A quarter turn swaps them.
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
            return (height, width)
        }
        return (width, height)
    }

    /// The camera and location data an image carries, as the labels macOS gives them.
    static func metadata(of url: URL) -> [String: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return [:] }
        return properties
    }

    /// Camera, location, date and author data. The few entries every file has, such as its colour
    /// space, don't count.
    static func hasPersonalMetadata(_ url: URL) -> Bool {
        let properties = metadata(of: url)
        if properties[kCGImagePropertyGPSDictionary as String] != nil
            || properties[kCGImagePropertyIPTCDictionary as String] != nil { return true }

        let structural: Set<String> = [
            kCGImagePropertyExifColorSpace, kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension,
            kCGImagePropertyExifVersion, kCGImagePropertyExifComponentsConfiguration, kCGImagePropertyExifFlashPixVersion
        ].map { $0 as String }.reduce(into: Set<String>()) { $0.insert($1) }
        if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
           exif.keys.contains(where: { !structural.contains($0) }) { return true }

        let tiffStructural: Set<String> = [
            kCGImagePropertyTIFFOrientation as String, kCGImagePropertyTIFFXResolution as String,
            kCGImagePropertyTIFFYResolution as String, kCGImagePropertyTIFFResolutionUnit as String
        ]
        if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
           tiff.keys.contains(where: { !tiffStructural.contains($0) }) { return true }
        return false
    }

    // MARK: - Writing

    static func encode(_ image: CGImage, as format: ImageFormat, quality: Double,
                       properties: [CFString: Any]? = nil) throws -> Data {
        var image = image
        if !format.hasAlpha, image.alphaInfo != .none, image.alphaInfo != .noneSkipFirst, image.alphaInfo != .noneSkipLast {
            image = try flattened(image)
        }
        if format == .webp {
            return try WebPEncoder.encode(image, quality: quality)
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.typeIdentifier as CFString, 1, nil) else {
            throw FileToolError("This Mac can't write \(format.title) files.")
        }
        var options = properties ?? [:]
        if format != .png { options[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw FileToolError("Writing the \(format.title) file failed.")
        }
        return data as Data
    }

    /// Transparent areas become white, as a format with no transparency needs.
    private static func flattened(_ image: CGImage) throws -> CGImage {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) ?? CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw FileToolError("Couldn't prepare the image.") }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        guard let result = context.makeImage() else { throw FileToolError("Couldn't prepare the image.") }
        return result
    }

    private static func write(_ data: Data, to url: URL) throws {
        do { try data.write(to: url, options: .atomic) }
        catch { throw FileToolError("Couldn't save \(url.lastPathComponent): \(error.localizedDescription)") }
    }

    /// What can stay when converting: the camera data, with the rotation already applied.
    private static func carriedProperties(from url: URL) -> [CFString: Any]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        for key in [kCGImagePropertyOrientation, kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight,
                    kCGImagePropertyDepth, kCGImagePropertyColorModel, kCGImagePropertyProfileName,
                    kCGImagePropertyHasAlpha, kCGImagePropertyFileSize, kCGImagePropertyIsFloat,
                    kCGImagePropertyIsIndexed, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            properties[key] = nil
        }
        for key in [kCGImagePropertyTIFFDictionary, kCGImagePropertyExifDictionary] {
            guard var inner = properties[key] as? [CFString: Any] else { continue }
            inner[kCGImagePropertyTIFFOrientation] = nil
            inner[kCGImagePropertyExifPixelXDimension] = nil
            inner[kCGImagePropertyExifPixelYDimension] = nil
            properties[key] = inner
        }
        // Formats keep their own: a PNG's text chunks mean nothing in a JPEG.
        properties[kCGImagePropertyPNGDictionary] = nil
        properties[kCGImagePropertyJFIFDictionary] = nil
        properties[kCGImagePropertyHEICSDictionary] = nil
        properties[kCGImagePropertyMakerAppleDictionary] = nil
        return properties.isEmpty ? nil : properties
    }

    // MARK: - Tools

    /// To another format. The camera data goes with it, except to WebP, which this can't carry it to.
    static func convert(_ url: URL, to format: ImageFormat, quality: Double = 0.9, keepMetadata: Bool = true) throws -> URL {
        let image = try load(url)
        let data = try encode(image, as: format, quality: quality,
                              properties: keepMetadata ? carriedProperties(from: url) : nil)
        let output = OutputName.beside(url, ext: format.fileExtension)
        try write(data, to: output)
        return output
    }

    /// The same picture with its camera, location and other data left out.
    static func removeMetadata(_ url: URL) throws -> URL {
        let format = ImageFormat.of(url).flatMap { $0 == .webp && !WebPEncoder.isAvailable ? nil : $0 } ?? .png
        let data = try encode(try load(url), as: format, quality: 0.95, properties: nil)
        let output = OutputName.beside(url, adding: "no metadata", ext: format.fileExtension)
        try write(data, to: output)
        return output
    }

    enum Scale: Equatable, Sendable {
        /// The longer side, in pixels. Smaller images stay as they are.
        case longestSide(Int)
        case percent(Int)
    }

    static func resize(_ image: CGImage, _ scale: Scale) throws -> CGImage {
        let factor: Double
        switch scale {
        case .longestSide(let pixels):
            let longest = Double(max(image.width, image.height))
            factor = min(1, Double(pixels) / longest)
        case .percent(let value):
            factor = Double(value) / 100
        }
        guard factor > 0, factor != 1 else { return image }
        let width = max(1, Int((Double(image.width) * factor).rounded()))
        let height = max(1, Int((Double(image.height) * factor).rounded()))
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) ?? CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw FileToolError("Couldn't resize the image.") }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw FileToolError("Couldn't resize the image.") }
        return result
    }

    /// Smaller by size, by quality or both. PNG has no quality, so it only gets smaller by size.
    static func shrink(_ url: URL, scale: Scale? = nil, quality: Double = 0.7) throws -> URL {
        var format = ImageFormat.of(url) ?? .jpeg
        if format == .webp, !WebPEncoder.isAvailable { format = .jpeg }
        var image = try load(url)
        if let scale { image = try resize(image, scale) }
        let data = try encode(image, as: format, quality: quality, properties: carriedProperties(from: url))
        let output = OutputName.beside(url, adding: scale == nil ? "compressed" : "resized", ext: format.fileExtension)
        try write(data, to: output)
        return output
    }

    /// The subject on its own, on a transparent background, as a PNG.
    static func removeBackground(_ url: URL) throws -> URL {
        let image = try load(url)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) }
        catch { throw FileToolError("Couldn't look for a subject: \(error.localizedDescription)") }
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw FileToolError("No subject found in this image.")
        }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler,
                                                    croppedToInstancesExtent: false)
        let cutout = CIImage(cvPixelBuffer: buffer)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let rendered = CIContext().createCGImage(cutout, from: cutout.extent, format: .RGBA8, colorSpace: space) else {
            throw FileToolError("Couldn't draw the cut-out.")
        }
        let output = OutputName.beside(url, adding: "no background", ext: "png")
        try write(try encode(rendered, as: .png, quality: 1), to: output)
        return output
    }

    /// The text found in the picture, top to bottom.
    static func recognizeText(in url: URL) throws -> String {
        let image = try load(url)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
        catch { throw FileToolError("Couldn't read the text: \(error.localizedDescription)") }

        let lines = (request.results ?? [])
            .sorted { a, b in
                // Lines on the same row (within half a line) go left to right.
                if abs(a.boundingBox.midY - b.boundingBox.midY) < min(a.boundingBox.height, b.boundingBox.height) / 2 {
                    return a.boundingBox.minX < b.boundingBox.minX
                }
                return a.boundingBox.midY > b.boundingBox.midY
            }
            .compactMap { $0.topCandidates(1).first?.string }
        let text = lines.joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FileToolError("No text found in this image.")
        }
        return text
    }

    /// Saves recognized text next to the image.
    static func saveText(_ text: String, besides url: URL) throws -> URL {
        let output = OutputName.beside(url, adding: "text", ext: "txt")
        do { try text.write(to: output, atomically: true, encoding: .utf8) }
        catch { throw FileToolError("Couldn't save the text: \(error.localizedDescription)") }
        return output
    }
}
