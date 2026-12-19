//
//  WebPEncoder.swift
//  Cutout
//
//  macOS reads WebP but has no way to write it, so a small library built from libwebp does.
//  It is loaded when first needed. Without it, everything else still works.
//

import Foundation
import CoreGraphics

nonisolated enum WebPEncoder {
    private typealias EncodeFunction = @convention(c) (
        UnsafePointer<UInt8>, Int32, Int32, Int32, Float, Int32, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>
    ) -> Int
    private typealias FreeFunction = @convention(c) (UnsafeMutableRawPointer?) -> Void

    private static let library: (encode: EncodeFunction, free: FreeFunction)? = {
        var candidates: [String] = []
        if let override = ProcessInfo.processInfo.environment["CUTOUT_WEBP_LIB"] { candidates.append(override) }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("CutoutWebP.dylib").path)
        }
        for path in candidates {
            guard let handle = dlopen(path, RTLD_NOW),
                  let encode = dlsym(handle, "cutout_webp_encode"),
                  let free = dlsym(handle, "cutout_webp_free") else { continue }
            return (unsafeBitCast(encode, to: EncodeFunction.self), unsafeBitCast(free, to: FreeFunction.self))
        }
        return nil
    }()

    static var isAvailable: Bool { library != nil }

    /// `quality` is 0...1. Lossless ignores it.
    static func encode(_ image: CGImage, quality: Double, lossless: Bool = false) throws -> Data {
        guard let library else {
            throw FileToolError("WebP needs a component that isn't in this copy of Cutout.")
        }
        let width = image.width, height = image.height
        // Premultiplied is what a bitmap context can draw into, and WebP wants it straight.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw FileToolError("Couldn't read the image's pixels.") }

        var index = 0
        while index < pixels.count {
            let alpha = Int(pixels[index + 3])
            if alpha > 0, alpha < 255 {
                for channel in 0..<3 {
                    pixels[index + channel] = UInt8(min(255, Int(pixels[index + channel]) * 255 / alpha))
                }
            }
            index += 4
        }

        var output: UnsafeMutablePointer<UInt8>?
        let size = pixels.withUnsafeBufferPointer { buffer in
            library.encode(buffer.baseAddress!, Int32(width), Int32(height), Int32(width * 4),
                           Float(min(max(quality, 0), 1) * 100), lossless ? 1 : 0, &output)
        }
        guard size > 0, let output else { throw FileToolError("WebP encoding failed.") }
        defer { library.free(output) }
        return Data(bytes: output, count: size)
    }
}
