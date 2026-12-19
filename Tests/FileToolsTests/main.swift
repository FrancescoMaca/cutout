// Checks for the file tools. build.sh runs these before every build and stops if one fails.
// Every fixture is made here, in a temporary folder that is removed at the end.

import Foundation
import AppKit
import AVFoundation
import CoreMedia
import CoreVideo
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import VideoToolbox

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
var checks = 0
var skipped: [String] = []

func expect(_ condition: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("  FAILED (line \(line)): \(what)")
    }
}

func expectThrows(_ what: String, line: Int = #line, containing text: String? = nil, _ body: () async throws -> Void) async {
    do {
        try await body()
        expect(false, "\(what): no error", line: line)
    } catch {
        if let text { expect("\(error.localizedDescription)".localizedCaseInsensitiveContains(text), "\(what): got “\(error.localizedDescription)”", line: line) }
        else { checks += 1 }
    }
}

func section(_ name: String, _ body: () async throws -> Void) async {
    print("• \(name)")
    do { try await body() } catch {
        failures += 1
        print("  FAILED: \(name) threw \(error.localizedDescription)")
    }
}

let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cutout-filetools-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
var counter = 0
func scratch(_ name: String) -> URL {
    counter += 1
    let folder = root.appendingPathComponent("t\(counter)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent(name)
}
func scratchFolder(_ name: String) -> URL {
    let url = scratch(name)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? -1 }
func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
let noProgress: ProgressReport = { _ in }

// MARK: - Fixtures

func makeImage(width: Int, height: Int, noisy: Bool = false, transparent: Bool = false,
               draw: ((CGContext) -> Void)? = nil) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if !transparent {
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    if noisy, let data = context.data {
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var generator = SystemRandomNumberGenerator()
        for index in stride(from: 0, to: context.bytesPerRow * height, by: 4) {
            bytes[index] = UInt8.random(in: 0...255, using: &generator)
            bytes[index + 1] = UInt8.random(in: 0...255, using: &generator)
            bytes[index + 2] = UInt8.random(in: 0...255, using: &generator)
            bytes[index + 3] = 255
        }
    }
    draw?(context)
    return context.makeImage()!
}

func writeImage(_ image: CGImage, to url: URL, type: UTType, properties: [CFString: Any]? = nil) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, properties as CFDictionary?)
    precondition(CGImageDestinationFinalize(destination), "couldn't write fixture \(url.lastPathComponent)")
}

let cameraProperties: [CFString: Any] = [
    kCGImagePropertyOrientation: 6,
    kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TestCam", kCGImagePropertyTIFFModel: "X1"],
    kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "private note",
                                     kCGImagePropertyExifDateTimeOriginal: "2024:01:02 03:04:05"],
    kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 45.0, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 9.0, kCGImagePropertyGPSLongitudeRef: "E"]
]

func imageType(_ url: URL) -> String? {
    CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
}

func pixel(_ url: URL, x: Int, y: Int) -> (r: Int, g: Int, b: Int, a: Int)? {
    guard let image = try? ImageTools.load(url) else { return nil }
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    // Row 0 of the context is the bottom.
    let offset = (image.height - 1 - y) * context.bytesPerRow + x * 4
    return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]), Int(bytes[offset + 3]))
}

func writeText(_ text: String, to url: URL) { try! text.write(to: url, atomically: true, encoding: .utf8) }

func makePDF(_ text: String, to url: URL) {
    let data = DocumentTools.pdfData(from: NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11)]))!
    try! data.write(to: url)
}

// Video and audio made from scratch.
func makeVideo(width: Int, height: Int, seconds: Int, fps: Int = 30, hdr: Bool = false, noisy: Bool = false, to url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    var settings: [String: Any] = [
        AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
        AVVideoWidthKey: width, AVVideoHeightKey: height
    ]
    if hdr {
        settings[AVVideoColorPropertiesKey] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
        ]
        settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String]
    } else if noisy {
        settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: 12_000_000]
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: format,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? NSError(domain: "fixture", code: 1) }
    writer.startSession(atSourceTime: .zero)

    for frame in 0..<(seconds * fps) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, nil, &buffer)
        let pixels = buffer!
        CVPixelBufferLockBaseAddress(pixels, [])
        if hdr {
            for plane in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(pixels, plane)!.assumingMemoryBound(to: UInt16.self)
                let count = CVPixelBufferGetBytesPerRowOfPlane(pixels, plane) / 2 * CVPixelBufferGetHeightOfPlane(pixels, plane)
                for index in 0..<count { base[index] = UInt16(plane == 0 ? 400 + (frame % 8) * 40 : 512) << 6 }
            }
        } else {
            let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(pixels)
            for y in 0..<height {
                for x in 0..<width {
                    let offset = y * rowBytes + x * 4
                    if noisy {
                        base[offset] = UInt8.random(in: 0...255); base[offset + 1] = UInt8.random(in: 0...255)
                        base[offset + 2] = UInt8.random(in: 0...255)
                    } else {
                        base[offset] = UInt8((x + frame * 4) % 256); base[offset + 1] = UInt8((y + frame) % 256)
                        base[offset + 2] = UInt8(frame * 5 % 256)
                    }
                    base[offset + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? NSError(domain: "fixture", code: 2) }
}

func makeTone(seconds: Double, to url: URL) throws {
    try? FileManager.default.removeItem(at: url)
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000
    ])
    let frames = AVAudioFrameCount(44100 * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for channel in 0..<2 {
        let samples = buffer.floatChannelData![channel]
        for index in 0..<Int(frames) { samples[index] = Float(sin(Double(index) * 2 * .pi * 440 / 44100)) * 0.4 }
    }
    try file.write(from: buffer)
}

/// A video with a soundtrack, as phones make them.
func makeMovie(seconds: Int = 2, width: Int = 320, height: Int = 240, noisy: Bool = false, to url: URL) async throws {
    let silent = scratch("silent.mov"), tone = scratch("tone.m4a")
    try await makeVideo(width: width, height: height, seconds: seconds, noisy: noisy, to: silent)
    try makeTone(seconds: Double(seconds), to: tone)
    let composition = AVMutableComposition()
    let video = AVURLAsset(url: silent), audio = AVURLAsset(url: tone)
    let range = CMTimeRange(start: .zero, duration: CMTime(seconds: Double(seconds), preferredTimescale: 600))
    try composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        .insertTimeRange(range, of: try await video.loadTracks(withMediaType: .video)[0], at: .zero)
    try composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        .insertTimeRange(range, of: try await audio.loadTracks(withMediaType: .audio)[0], at: .zero)
    try? FileManager.default.removeItem(at: url)
    let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)!
    export.outputURL = url
    export.outputFileType = url.pathExtension == "mp4" ? .mp4 : .mov
    await export.export()
    guard export.status == .completed else { throw export.error ?? NSError(domain: "fixture", code: 3) }
}

func pixelSize(_ url: URL) async -> (Int, Int)? {
    guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
          let natural = try? await track.load(.naturalSize) else { return nil }
    return (Int(natural.width), Int(natural.height))
}

func seconds(_ url: URL) async -> Double {
    (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
}

// MARK: - Basics

await section("Names, kinds and cancelling") {
    let folder = scratchFolder("names")
    let taken = folder.appendingPathComponent("photo.png")
    expect(OutputName.unique(in: folder, name: "photo", ext: "png") == taken, "free name is used as it is")
    writeText("x", to: taken)
    expect(OutputName.unique(in: folder, name: "photo", ext: "png").lastPathComponent == "photo 2.png", "second name is numbered")
    writeText("x", to: folder.appendingPathComponent("photo 2.png"))
    expect(OutputName.unique(in: folder, name: "photo", ext: "png").lastPathComponent == "photo 3.png", "third name is numbered")
    expect(OutputName.beside(taken, adding: "no background", ext: "png").lastPathComponent == "photo (no background).png",
           "addition goes in brackets")

    let png = scratch("a.png"), jpg = scratch("b.jpg"), mp4 = scratch("c.mp4"), txt = scratch("d.txt"), pdf = scratch("e.pdf")
    let heic = scratch("h.heic"), wav = scratch("w.wav"), unknown = scratch("f.zzz")
    writeImage(makeImage(width: 8, height: 8), to: png, type: .png)
    writeImage(makeImage(width: 8, height: 8), to: jpg, type: .jpeg)
    writeText("hello", to: txt); makePDF("hello", to: pdf); writeText("?", to: unknown)
    try Data(count: 32).write(to: mp4); try Data(count: 32).write(to: wav); try Data(count: 32).write(to: heic)
    expect(FileKind.of(png) == .image && FileKind.of(jpg) == .image && FileKind.of(heic) == .image, "images")
    expect(FileKind.of(mp4) == .video, "mp4 is video")
    expect(FileKind.of(wav) == .audio, "wav is audio")
    expect(FileKind.of(txt) == .document && FileKind.of(pdf) == .document, "text and pdf are documents")
    expect(FileKind.of(root) == .folder, "folder")
    expect(FileKind.of(unknown) == .other, "unknown")

    let control = JobControl()
    expect(!control.isCancelled, "starts running")
    var called = 0
    control.onCancel { called += 1 }
    control.cancel()
    control.onCancel { called += 1 }
    expect(control.isCancelled && called == 2, "handlers run, also when added late")
    expect((try? control.check()) == nil, "check throws once cancelled")
}

// MARK: - Images

await section("Image conversion") {
    let source = makeImage(width: 400, height: 300, noisy: true)
    let png = scratch("pic.png"), jpg = scratch("pic.jpg")
    writeImage(source, to: png, type: .png)
    writeImage(source, to: jpg, type: .jpeg)

    var made: [(ImageFormat, URL)] = []
    for (input, format) in [(png, ImageFormat.jpeg), (png, .heic), (jpg, .png), (jpg, .heic)] {
        let output = try ImageTools.convert(input, to: format)
        made.append((format, output))
        expect(exists(output), "\(input.pathExtension)→\(format.title) file exists")
        expect(output.pathExtension == format.fileExtension, "\(format.title) extension")
        expect(imageType(output) == format.typeIdentifier, "\(format.title) really is \(format.typeIdentifier), is \(imageType(output) ?? "nil")")
        let dims = ImageTools.size(of: output)
        expect(dims?.width == 400 && dims?.height == 300, "\(format.title) keeps its size, got \(String(describing: dims))")
        expect(output != input, "original is left alone")
    }
    expect(size(png) > 0 && size(jpg) > 0, "originals still there")

    if WebPEncoder.isAvailable {
        let webp = try ImageTools.convert(jpg, to: .webp, quality: 0.8)
        expect(imageType(webp) == "org.webmproject.webp", "jpeg→webp writes a WebP, is \(imageType(webp) ?? "nil")")
        expect(ImageTools.size(of: webp)?.width == 400, "webp size")
        let back = try ImageTools.convert(webp, to: .png)
        expect(imageType(back) == UTType.png.identifier && ImageTools.size(of: back)?.height == 300, "webp→png reads it back")
    } else {
        skipped.append("WebP encoding (CutoutWebP.dylib not found; set CUTOUT_WEBP_LIB)")
    }

    // Transparency has no place in a JPEG: it becomes white, not black.
    let clear = scratch("clear.png")
    writeImage(makeImage(width: 40, height: 40, transparent: true) { $0.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); $0.fill(CGRect(x: 20, y: 20, width: 20, height: 20)) }, to: clear, type: .png)
    let flat = try ImageTools.convert(clear, to: .jpeg)
    let corner = pixel(flat, x: 2, y: 38)
    expect((corner?.r ?? 0) > 240 && (corner?.g ?? 0) > 240 && (corner?.b ?? 0) > 240, "transparent corner is white in a JPEG, got \(String(describing: corner))")
    let keptClear = try ImageTools.convert(clear, to: .png)
    expect(pixel(keptClear, x: 2, y: 38)?.a == 0, "PNG→PNG keeps the transparency")

    await expectThrows("not an image", containing: "image") {
        let text = scratch("fake.png"); writeText("not an image", to: text)
        _ = try ImageTools.convert(text, to: .jpeg)
    }
}

await section("Image metadata") {
    let source = makeImage(width: 400, height: 300, noisy: true)
    let jpg = scratch("camera.jpg")
    writeImage(source, to: jpg, type: .jpeg, properties: cameraProperties)
    expect(ImageTools.hasPersonalMetadata(jpg), "fixture carries camera data")
    let props = ImageTools.metadata(of: jpg)
    expect(props[kCGImagePropertyGPSDictionary as String] != nil, "fixture has GPS")

    // Converting keeps it, unless told not to.
    let kept = try ImageTools.convert(jpg, to: .jpeg, keepMetadata: true)
    let keptExif = ImageTools.metadata(of: kept)[kCGImagePropertyExifDictionary as String] as? [String: Any]
    expect(keptExif?[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2024:01:02 03:04:05", "convert keeps EXIF date")
    expect(ImageTools.metadata(of: kept)[kCGImagePropertyGPSDictionary as String] != nil, "convert keeps GPS")
    let dropped = try ImageTools.convert(jpg, to: .jpeg, keepMetadata: false)
    expect(!ImageTools.hasPersonalMetadata(dropped), "convert without metadata has none")

    // Removing it: the rotation is applied to the pixels, since the tag goes.
    let clean = try ImageTools.removeMetadata(jpg)
    expect(clean != jpg && exists(jpg), "a new file, original kept")
    expect(clean.lastPathComponent.contains("no metadata"), "named for what was done")
    let after = ImageTools.metadata(of: clean)
    expect(after[kCGImagePropertyGPSDictionary as String] == nil, "GPS gone")
    expect(after[kCGImagePropertyExifDictionary as String] == nil || (after[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifUserComment as String] == nil, "EXIF comment gone")
    expect((after[kCGImagePropertyTIFFDictionary as String] as? [String: Any])?[kCGImagePropertyTIFFMake as String] == nil, "camera make gone")
    expect(!ImageTools.hasPersonalMetadata(clean), "nothing personal is left")
    let dims = ImageTools.size(of: clean)
    expect(dims?.width == 300 && dims?.height == 400, "rotation baked in (400×300 turned is 300×400), got \(String(describing: dims))")
    expect((after[kCGImagePropertyOrientation as String] as? Int ?? 1) == 1, "no orientation tag left")

    let png = scratch("c.png")
    writeImage(source, to: png, type: .png)
    let cleanPNG = try ImageTools.removeMetadata(png)
    expect(imageType(cleanPNG) == UTType.png.identifier, "a PNG stays a PNG")
}

await section("Resize and compress") {
    let source = makeImage(width: 400, height: 300, noisy: true)
    let png = scratch("big.png"), jpg = scratch("big.jpg")
    writeImage(source, to: png, type: .png)
    writeImage(source, to: jpg, type: .jpeg, properties: [kCGImageDestinationLossyCompressionQuality: 0.95])

    let half = try ImageTools.shrink(jpg, scale: .percent(50))
    expect(ImageTools.size(of: half)?.width == 200 && ImageTools.size(of: half)?.height == 150, "50% of 400×300")
    expect(half.pathExtension == "jpg" && imageType(half) == UTType.jpeg.identifier, "a JPEG stays a JPEG")
    expect(size(half) < size(jpg), "smaller file")

    let limited = try ImageTools.shrink(png, scale: .longestSide(200))
    expect(ImageTools.size(of: limited)?.width == 200 && ImageTools.size(of: limited)?.height == 150, "longest side 200")
    expect(imageType(limited) == UTType.png.identifier, "a PNG stays a PNG")

    let unchanged = try ImageTools.shrink(png, scale: .longestSide(5000))
    expect(ImageTools.size(of: unchanged)?.width == 400, "never made bigger")

    let low = try ImageTools.shrink(jpg, scale: nil, quality: 0.2)
    expect(size(low) < size(jpg) / 2, "quality 0.2 is much smaller (\(size(low)) vs \(size(jpg)))")
    expect(ImageTools.size(of: low)?.width == 400, "compressing alone keeps the size")
    let high = try ImageTools.shrink(jpg, scale: nil, quality: 0.95)
    expect(size(high) > size(low), "higher quality is bigger")

    let heic = try ImageTools.convert(jpg, to: .heic)
    let small = try ImageTools.shrink(heic, scale: .percent(25), quality: 0.6)
    expect(imageType(small) == UTType.heic.identifier && ImageTools.size(of: small)?.width == 100, "HEIC resized stays HEIC")
}

await section("Text recognition") {
    let text = "Hello Cutout\nInvoice 2024 total 1,250 euro"
    let canvas = makeImage(width: 900, height: 260) { context in
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 900, height: 260))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(in: CGRect(x: 30, y: 30, width: 840, height: 200),
                                withAttributes: [.font: NSFont.systemFont(ofSize: 54, weight: .medium), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
    }
    let url = scratch("words.png")
    writeImage(canvas, to: url, type: .png)
    let found = try ImageTools.recognizeText(in: url)
    expect(found.localizedCaseInsensitiveContains("hello cutout"), "first line read, got “\(found)”")
    expect(found.contains("2024") && found.contains("1,250"), "numbers read, got “\(found)”")
    expect(found.range(of: "Hello")!.lowerBound < found.range(of: "Invoice")!.lowerBound, "top line first")
    let saved = try ImageTools.saveText(found, besides: url)
    expect((try? String(contentsOf: saved, encoding: .utf8)) == found && saved.pathExtension == "txt", "saved as a text file")

    let blank = scratch("blank.png")
    writeImage(makeImage(width: 200, height: 200), to: blank, type: .png)
    await expectThrows("no text", containing: "no text") { _ = try ImageTools.recognizeText(in: blank) }
}

await section("Background removal") {
    // An emoji on a plain wall: something the subject detector recognises.
    let canvas = makeImage(width: 600, height: 600) { context in
        context.setFillColor(CGColor(red: 0.85, green: 0.85, blue: 0.8, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("🐶" as NSString).draw(in: CGRect(x: 80, y: 60, width: 460, height: 480), withAttributes: [.font: NSFont.systemFont(ofSize: 380)])
        NSGraphicsContext.restoreGraphicsState()
    }
    let url = scratch("dog.jpg")
    writeImage(canvas, to: url, type: .jpeg)
    do {
        let result = try ImageTools.removeBackground(url)
        expect(imageType(result) == UTType.png.identifier, "result is a PNG")
        expect(result.lastPathComponent == "dog (no background).png", "named for what was done, is \(result.lastPathComponent)")
        expect(ImageTools.size(of: result)?.width == 600 && ImageTools.size(of: result)?.height == 600, "same size as the original")
        expect(pixel(result, x: 5, y: 5)?.a == 0, "the wall is transparent, alpha \(String(describing: pixel(result, x: 5, y: 5)?.a))")
        expect((pixel(result, x: 300, y: 300)?.a ?? 0) > 200, "the subject is kept, alpha \(String(describing: pixel(result, x: 300, y: 300)?.a))")
    } catch let error as FileToolError where error.message.contains("No subject") {
        skipped.append("Background removal found no subject in the synthetic image")
        print("  (Vision found no subject in the synthetic image)")
    }
    let plain = scratch("plain.png")
    writeImage(makeImage(width: 100, height: 100), to: plain, type: .png)
    await expectThrows("flat colour has no subject", containing: "subject") { _ = try ImageTools.removeBackground(plain) }
}

// MARK: - Video and audio

await section("Media information") {
    let movie = scratch("clip.mp4")
    try await makeMovie(to: movie)
    let info = try await MediaTools.inspect(movie)
    expect(info.value("Container")?.contains("MPEG-4") == true, "container, got \(info.value("Container") ?? "nil")")
    expect(Set(info.sections.map(\.title)) == ["File", "Video", "Audio"], "sections: \(info.sections.map(\.title))")
    expect(info.value("Codec", in: "Video") == "H.264", "video codec, got \(info.value("Codec", in: "Video") ?? "nil")")
    expect(info.value("Resolution") == "320 × 240", "resolution, got \(info.value("Resolution") ?? "nil")")
    expect(info.value("Frame rate") == "30 fps", "frame rate, got \(info.value("Frame rate") ?? "nil")")
    expect(info.value("HDR") == "No (SDR)", "SDR, got \(info.value("HDR") ?? "nil")")
    expect(info.value("Duration") == "0:02", "duration, got \(info.value("Duration") ?? "nil")")
    expect(info.value("Overall bitrate")?.contains("bps") == true, "bitrate shown")
    expect(info.value("Sample rate") == "44.1 kHz", "sample rate, got \(info.value("Sample rate") ?? "nil")")
    expect(info.value("Channels") == "Stereo", "channels, got \(info.value("Channels") ?? "nil")")
    expect(info.value("Codec", in: "Audio") == "AAC", "audio codec, got \(info.value("Codec", in: "Audio") ?? "nil")")
    expect(info.text.contains("Video") && info.text.contains("H.264"), "text form")

    let mov = scratch("clip.mov")
    try await makeMovie(to: mov)
    expect((try await MediaTools.inspect(mov)).value("Container")?.contains("QuickTime") == true, "QuickTime container")

    let hdr = scratch("hdr.mov")
    do {
        try await makeVideo(width: 320, height: 240, seconds: 1, hdr: true, to: hdr)
        let hdrInfo = try await MediaTools.inspect(hdr)
        expect(hdrInfo.value("Codec", in: "Video") == "HEVC (H.265)", "HEVC, got \(hdrInfo.value("Codec", in: "Video") ?? "nil")")
        expect(hdrInfo.value("HDR")?.contains("HDR10") == true, "HDR10 found, got \(hdrInfo.value("HDR") ?? "nil")")
        expect(hdrInfo.value("Transfer")?.contains("PQ") == true, "PQ transfer, got \(hdrInfo.value("Transfer") ?? "nil")")
        expect(hdrInfo.value("Color primaries") == "BT.2020", "BT.2020, got \(hdrInfo.value("Color primaries") ?? "nil")")
        expect(hdrInfo.value("Bit depth") == "10-bit", "10-bit, got \(hdrInfo.value("Bit depth") ?? "nil")")
    } catch {
        skipped.append("HDR fixture couldn't be written here: \(error.localizedDescription)")
    }

    let audio = scratch("song.m4a")
    try makeTone(seconds: 3, to: audio)
    let audioInfo = try await MediaTools.inspect(audio)
    expect(audioInfo.sections.map(\.title) == ["File", "Audio"], "audio has no video section")
    expect(audioInfo.value("Duration") == "0:03", "audio duration")

    let mkv = scratch("film.mkv")
    try Data(repeating: 1, count: 2048).write(to: mkv)
    let foreign = try await MediaTools.inspect(mkv)
    expect(foreign.value("Container")?.contains("Matroska") == true, "container named from the extension")
    expect(foreign.value("Streams")?.contains("can't read") == true, "says what it can't do")

    expect(MediaTools.codecName(0x68766331) == "HEVC (H.265)" && MediaTools.codecName(0x61766331) == "H.264", "codec names")
    expect(MediaTools.bitrateText(2_500_000) == "2.5 Mbps" && MediaTools.bitrateText(128_000) == "128 kbps", "bitrate text")
    expect(MediaTools.durationText(3725) == "1:02:05", "long durations")
}

await section("Video conversion") {
    let mp4 = scratch("a.mp4")
    try await makeMovie(to: mp4)
    var reports: [Double] = []
    let lock = NSLock()
    let mov = try await MediaTools.convertVideo(mp4, to: .mov, control: JobControl()) { value in
        lock.lock(); if let value { reports.append(value) }; lock.unlock()
    }
    expect(mov.pathExtension == "mov" && exists(mov) && exists(mp4), "mp4→mov, original kept")
    var info = try await MediaTools.inspect(mov)
    expect(info.value("Container")?.contains("QuickTime") == true, "result is QuickTime")
    expect(info.value("Codec", in: "Video") == "H.264", "re-wrapped, not re-encoded")
    expect(abs(await seconds(mov) - 2) < 0.2, "same length")
    expect(reports.last == 1, "progress finishes, last \(String(describing: reports.last))")
    expect(zip(reports, reports.dropFirst()).allSatisfy { $0 <= $1 }, "progress never goes back")

    let back = try await MediaTools.convertVideo(mov, to: .mp4, control: JobControl(), report: noProgress)
    let backInfo = try await MediaTools.inspect(back)
    expect(back.pathExtension == "mp4" && backInfo.value("Container")?.contains("MPEG-4") == true, "mov→mp4")
    let m4v = try await MediaTools.convertVideo(mp4, to: .m4v, control: JobControl(), report: noProgress)
    expect(m4v.pathExtension == "m4v" && exists(m4v), "mp4→m4v")

    let hevc = try await MediaTools.convertVideo(mp4, to: .mp4, hevc: true, control: JobControl(), report: noProgress)
    info = try await MediaTools.inspect(hevc)
    expect(info.value("Codec", in: "Video") == "HEVC (H.265)", "re-encoded to HEVC, got \(info.value("Codec", in: "Video") ?? "nil")")
    expect(hevc.lastPathComponent != mp4.lastPathComponent, "didn't overwrite the source")

    let audioOnly = scratch("sound.m4a")
    try makeTone(seconds: 1, to: audioOnly)
    await expectThrows("audio file as video", containing: "no video") { _ = try await MediaTools.convertVideo(audioOnly, to: .mp4, control: JobControl(), report: noProgress) }
}

await section("Video compression") {
    let big = scratch("big.mov")
    try await makeMovie(seconds: 3, width: 1280, height: 720, noisy: true, to: big)
    let small = try await MediaTools.compressVideo(big, level: .small, control: JobControl(), report: noProgress)
    expect(exists(small) && exists(big), "new file next to the original")
    expect(small.lastPathComponent.contains("compressed"), "named for what was done")
    expect(size(small) < size(big) / 2, "much smaller: \(size(small)) vs \(size(big))")
    let dims = await pixelSize(small)
    expect(dims?.0 == 960 && dims?.1 == 540, "scaled to 540p, got \(String(describing: dims))")
    expect(abs(await seconds(small) - 3) < 0.3, "same length")
    expect((try await MediaTools.inspect(small)).sections.contains { $0.title == "Audio" }, "sound kept")

    let balanced = try await MediaTools.compressVideo(big, level: .balanced, control: JobControl(), report: noProgress)
    expect(await pixelSize(balanced)?.1 == 720 && size(balanced) < size(big), "balanced keeps 720p and is smaller")
    let light = try await MediaTools.compressVideo(big, level: .light, control: JobControl(), report: noProgress)
    let lightInfo = try await MediaTools.inspect(light)
    expect(lightInfo.value("Codec", in: "Video")?.contains("HEVC") == true, "light uses HEVC, got \(lightInfo.value("Codec", in: "Video") ?? "nil")")
    expect(size(light) < size(big), "light is smaller")

    // Cancelling stops the work and leaves nothing behind.
    let control = JobControl()
    let folder = big.deletingLastPathComponent()
    let before = (try FileManager.default.contentsOfDirectory(atPath: folder.path)).count
    Task { try? await Task.sleep(for: .milliseconds(30)); control.cancel() }
    var cancelled = false
    do { _ = try await MediaTools.compressVideo(big, level: .small, control: control, report: noProgress) }
    catch let error as FileToolError { cancelled = error == .cancelled }
    expect(cancelled, "cancelling throws “cancelled”")
    let after = (try FileManager.default.contentsOfDirectory(atPath: folder.path)).count
    expect(after <= before + 0 || after == before, "no half-written file left, \(before) → \(after)")
}

await section("Audio") {
    let movie = scratch("talk.mp4")
    try await makeMovie(to: movie)

    for format in AudioFormat.allCases {
        var reports: [Double] = []
        let lock = NSLock()
        let audio = try await MediaTools.extractAudio(movie, as: format, control: JobControl()) { value in
            lock.lock(); if let value { reports.append(value) }; lock.unlock()
        }
        expect(audio.pathExtension == format.rawValue && exists(audio), "extract to \(format.title)")
        expect(abs(await seconds(audio) - 2) < 0.15, "\(format.title) is as long as the video, \(await seconds(audio))")
        let info = try await MediaTools.inspect(audio)
        expect(info.sections.map(\.title) == ["File", "Audio"], "\(format.title) has no picture")
        let codec = info.value("Codec", in: "Audio")
        expect(format == .m4a ? codec == "AAC" : codec == "Linear PCM", "\(format.title) codec \(codec ?? "nil")")
        expect(reports.last == 1, "\(format.title) progress reaches 1")
        if format != .m4a { expect(info.value("Bit depth") == "16-bit" && info.value("Sample rate") == "44.1 kHz", "\(format.title) is 16-bit 44.1") }
    }

    let tone = scratch("tone.m4a")
    try makeTone(seconds: 2, to: tone)
    let wav = try await MediaTools.convertAudio(tone, to: .wav, control: JobControl(), report: noProgress)
    expect(size(wav) > 300_000, "wav is uncompressed, \(size(wav)) bytes")
    let again = try await MediaTools.convertAudio(wav, to: .m4a, control: JobControl(), report: noProgress)
    let againLength = await seconds(again)
    expect(size(again) < size(wav) / 4 && abs(againLength - 2) < 0.15, "wav→m4a shrinks it and keeps the length")
    let aiff = try await MediaTools.convertAudio(wav, to: .aiff, control: JobControl(), report: noProgress)
    expect(abs(await seconds(aiff) - 2) < 0.15, "wav→aiff")

    let silent = scratch("silent.mov")
    try await makeVideo(width: 64, height: 64, seconds: 1, to: silent)
    await expectThrows("no audio track", containing: "no audio") {
        _ = try await MediaTools.extractAudio(silent, control: JobControl(), report: noProgress)
    }
}

// MARK: - Documents

await section("Documents to PDF") {
    func pdfText(_ url: URL) -> String { PDFDocument(url: url)?.string ?? "" }

    let txt = scratch("note.txt")
    writeText("First line of the note.\nSecond line, with an accent: è.", to: txt)
    let fromText = try await DocumentTools.toPDF(txt)
    expect(fromText.pathExtension == "pdf" && fromText.deletingPathExtension().lastPathComponent == "note", "named after the source")
    expect(pdfText(fromText).contains("First line of the note.") && pdfText(fromText).contains("è"), "text is in the PDF and selectable")
    expect(PDFDocument(url: fromText)?.pageCount == 1, "one page")

    let long = scratch("long.txt")
    writeText((1...220).map { "Line number \($0) of a long document" }.joined(separator: "\n"), to: long)
    let longPDF = try await DocumentTools.toPDF(long)
    let pages = PDFDocument(url: longPDF)?.pageCount ?? 0
    expect(pages >= 3, "a long text takes several pages, got \(pages)")
    expect(pdfText(longPDF).contains("Line number 220"), "the last line made it")

    let rich = NSMutableAttributedString(string: "Heading\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 24)])
    rich.append(NSAttributedString(string: "Body of the rich text.", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
    let rtf = scratch("rich.rtf")
    try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: rtf)
    let fromRTF = try await DocumentTools.toPDF(rtf)
    expect(pdfText(fromRTF).contains("Heading") && pdfText(fromRTF).contains("Body of the rich text."), "rtf")

    let html = scratch("page.html")
    writeText("<html><body><h1>Title here</h1><p>A paragraph in a web page.</p></body></html>", to: html)
    let fromHTML = try await DocumentTools.toPDF(html)
    expect(pdfText(fromHTML).contains("Title here") && pdfText(fromHTML).contains("A paragraph in a web page."), "html")

    let docx = scratch("word.docx")
    if let data = try? rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]) {
        try data.write(to: docx)
        let fromDocx = try await DocumentTools.toPDF(docx)
        expect(pdfText(fromDocx).contains("Body of the rich text."), "docx")
    } else {
        skipped.append("docx fixture couldn't be written")
    }

    let image = scratch("scan.png")
    writeImage(makeImage(width: 300, height: 200), to: image, type: .png)
    let fromImage = try await DocumentTools.toPDF(image)
    expect(PDFDocument(url: fromImage)?.pageCount == 1, "image becomes a page")

    let pdf = scratch("already.pdf")
    makePDF("hello", to: pdf)
    await expectThrows("a PDF to PDF", containing: "already") { _ = try await DocumentTools.toPDF(pdf) }
    let pages1 = scratch("deck.pages")
    writeText("x", to: pages1)
    await expectThrows("an unsupported file", containing: "can't") { _ = try await DocumentTools.toPDF(pages1) }
    let empty = scratch("empty.txt")
    writeText("", to: empty)
    await expectThrows("an empty file", containing: "empty") { _ = try await DocumentTools.toPDF(empty) }

    expect(DocumentTools.canConvertToPDF(txt) && DocumentTools.canConvertToPDF(rtf) && DocumentTools.canConvertToPDF(image), "can convert")
    expect(!DocumentTools.canConvertToPDF(pdf) && !DocumentTools.canConvertToPDF(pages1), "can't convert a PDF or a Pages file")
    expect(DocumentTools.canMerge(pdf) && DocumentTools.canMerge(txt) && !DocumentTools.canMerge(pages1), "merge support")
    expect(DocumentTools.canTranslate(txt) && DocumentTools.canTranslate(pdf) && !DocumentTools.canTranslate(image), "translate support")
    expect(FileKind.of(docx) == .document && FileKind.of(pages1) == .document, "Word and Pages files are documents")
}

await section("Merging into one PDF") {
    let first = scratch("one.pdf"), second = scratch("two.pdf")
    makePDF("Contents of the first", to: first)
    makePDF((1...150).map { "Row \($0) of the second" }.joined(separator: "\n"), to: second)
    let secondPages = PDFDocument(url: second)!.pageCount
    let text = scratch("three.txt"); writeText("Third document", to: text)
    let image = scratch("four.png"); writeImage(makeImage(width: 100, height: 100), to: image, type: .png)

    var reported: [Double] = []
    let lock = NSLock()
    let merged = try await DocumentTools.merge([first, second, text, image]) { value in
        lock.lock(); if let value { reported.append(value) }; lock.unlock()
    }
    let document = PDFDocument(url: merged)!
    expect(document.pageCount == 1 + secondPages + 1 + 1, "all pages, in total \(document.pageCount) of \(1 + secondPages + 2)")
    expect(document.page(at: 0)?.string?.contains("first") == true, "order kept: first document first")
    expect(document.page(at: 1)?.string?.contains("Row 1 ") == true, "second document follows")
    expect(document.page(at: document.pageCount - 2)?.string?.contains("Third") == true, "text before the image")
    expect(merged.deletingLastPathComponent() == first.deletingLastPathComponent(), "saved beside the first file")
    expect(merged.lastPathComponent == "Merged.pdf" && reported.last == 1, "named Merged.pdf, progress \(String(describing: reported.last))")
    expect(DocumentTools.canMerge(merged) && exists(first) && exists(second), "sources untouched")
    let second2 = try await DocumentTools.merge([first, second])
    expect(second2.lastPathComponent == "Merged 2.pdf", "doesn't overwrite an earlier merge")

    await expectThrows("one file", containing: "at least two") { _ = try await DocumentTools.merge([first]) }
    let pages1 = scratch("x.pages"); writeText("x", to: pages1)
    await expectThrows("unsupported file", containing: "x.pages") { _ = try await DocumentTools.merge([first, pages1]) }
}

await section("Translating documents") {
    let shout: DocumentTools.Translator = { lines in lines.map { "[it] " + $0.uppercased() } }

    let txt = scratch("letter.txt")
    writeText("Dear friend,\n\nThe weather is nice.\nSee you soon.\n", to: txt)
    var reported: [Double] = []
    let lock = NSLock()
    let output = try await DocumentTools.translateDocument(txt, languageName: "Italian", translator: shout, control: JobControl()) { value in
        lock.lock(); if let value { reported.append(value) }; lock.unlock()
    }
    expect(output.lastPathComponent == "letter (Italian).txt", "named with the language, is \(output.lastPathComponent)")
    let result = try String(contentsOf: output, encoding: .utf8)
    expect(result == "[it] DEAR FRIEND,\n\n[it] THE WEATHER IS NICE.\n[it] SEE YOU SOON.\n", "lines translated, blank lines kept: \(result.debugDescription)")
    expect(reported.last == 1, "progress ends at 1")
    expect(try String(contentsOf: txt, encoding: .utf8).hasPrefix("Dear friend,"), "original untouched")

    // Batches: more paragraphs than fit in one go.
    let many = (1...60).map { "Paragraph \($0)." }.joined(separator: "\n")
    let batches = BatchLog()
    let counted: DocumentTools.Translator = { lines in batches.add(lines.count); return lines.map { $0 + "!" } }
    let big = try await DocumentTools.translate(many, batchSize: 25, translator: counted, control: JobControl(), report: noProgress)
    expect(batches.sizes == [25, 25, 10], "three batches, got \(batches.sizes)")
    expect(big.components(separatedBy: "\n").count == 60 && big.hasSuffix("Paragraph 60.!"), "order kept across batches")

    let pdf = scratch("report.pdf")
    makePDF("The quarterly report shows growth.\nSales went up again.", to: pdf)
    let translated = try await DocumentTools.translateDocument(pdf, languageName: "French", translator: shout, control: JobControl(), report: noProgress)
    expect(translated.pathExtension == "pdf" && translated.lastPathComponent == "report (French).pdf", "a PDF gives a PDF")
    expect(PDFDocument(url: translated)?.string?.contains("[it] THE QUARTERLY REPORT SHOWS GROWTH.") == true,
           "translated words are in it, got \(PDFDocument(url: translated)?.string ?? "nil")")

    let rtf = scratch("memo.rtf")
    let memo = NSAttributedString(string: "Memo line one\nMemo line two")
    try memo.data(from: NSRange(location: 0, length: memo.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: rtf)
    let fromRTF = try await DocumentTools.translateDocument(rtf, languageName: "German", translator: shout, control: JobControl(), report: noProgress)
    expect(PDFDocument(url: fromRTF)?.string?.contains("MEMO LINE TWO") == true, "rtf can be translated")

    // Text from PDFs comes broken at each printed line.
    let reflowed = DocumentTools.reflow("This sentence runs over\ntwo printed lines and a hyphen-\nated word.\n\nNew paragraph here.")
    expect(reflowed == "This sentence runs over two printed lines and a hyphenated word.\n\nNew paragraph here.", "reflow: \(reflowed.debugDescription)")
    expect((try await DocumentTools.extractText(from: txt)).contains("Dear friend"), "extract from text")

    let failing: DocumentTools.Translator = { _ in ["only one"] }
    await expectThrows("a short answer", containing: "incomplete") {
        _ = try await DocumentTools.translate("a\nb\nc", translator: failing, control: JobControl(), report: noProgress)
    }
    await expectThrows("nothing to translate", containing: "no text") {
        _ = try await DocumentTools.translate("\n  \n", translator: shout, control: JobControl(), report: noProgress)
    }
    let control = JobControl()
    control.cancel()
    await expectThrows("cancelled", containing: "cancel") {
        _ = try await DocumentTools.translate("a\nb", translator: shout, control: control, report: noProgress)
    }
    let scan = scratch("scan.pdf")
    let blank = PDFDocument(); blank.insert(PDFPage(image: NSImage(size: NSSize(width: 100, height: 100), flipped: false) { _ in true })!, at: 0)
    blank.write(to: scan)
    await expectThrows("a scanned PDF", containing: "no text") { _ = try await DocumentTools.extractText(from: scan) }
}

final class BatchLog: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var sizes: [Int] = []
    func add(_ count: Int) { lock.lock(); sizes.append(count); lock.unlock() }
}

// MARK: - Folders

func fill(_ url: URL, bytes: Int, byte: UInt8 = 7) { try! Data(repeating: byte, count: bytes).write(to: url) }

await section("Disk usage") {
    let folder = scratchFolder("project")
    let sub = folder.appendingPathComponent("photos"), deep = sub.appendingPathComponent("trips")
    try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
    fill(folder.appendingPathComponent("movie.mp4"), bytes: 3_000_000)
    fill(sub.appendingPathComponent("a.jpg"), bytes: 800_000)
    fill(deep.appendingPathComponent("b.png"), bytes: 400_000, byte: 9)
    fill(folder.appendingPathComponent("notes.txt"), bytes: 2_000)
    fill(folder.appendingPathComponent("song.mp3"), bytes: 600_000)
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: folder.appendingPathComponent("movie.mp4"))

    var reports: [Double] = []
    let lock = NSLock()
    let usage = try FolderTools.diskUsage(of: folder, control: JobControl()) { value in
        lock.lock(); if let value { reports.append(value) }; lock.unlock()
    }
    expect(usage.fileCount == 5, "five files, the link not counted twice, got \(usage.fileCount)")
    expect(usage.folderCount == 2, "two folders, got \(usage.folderCount)")
    expect(usage.total >= 4_800_000 && usage.total < 5_400_000, "total is about 4.8 MB, got \(usage.total)")
    expect(usage.entries.first?.url.lastPathComponent == "movie.mp4", "movie is the biggest item")
    expect(usage.entries.first(where: { $0.url.lastPathComponent == "photos" })?.isFolder == true, "folders are listed")
    let photos = usage.entries.first(where: { $0.url.lastPathComponent == "photos" })?.size ?? 0
    expect(photos >= 1_200_000 && photos < 1_500_000, "photos folder sums its contents, got \(photos)")
    expect(usage.entries.map(\.size) == usage.entries.map(\.size).sorted(by: >), "sorted biggest first")
    expect(usage.largestFiles.map { $0.url.lastPathComponent } == ["movie.mp4", "a.jpg", "song.mp3", "b.png", "notes.txt"], "largest files: \(usage.largestFiles.map { $0.url.lastPathComponent })")
    let kinds = Dictionary(uniqueKeysWithValues: usage.byKind.map { ($0.kind, $0.size) })
    expect(kinds["Video"] ?? 0 >= 3_000_000 && kinds["Images"] ?? 0 >= 1_200_000 && kinds["Audio"] ?? 0 >= 600_000 && kinds["Documents"] != nil, "by kind: \(kinds)")
    expect(usage.text.contains("movie.mp4") && usage.text.contains("Video"), "report text")
    expect(reports.last == 1 && zip(reports, reports.dropFirst()).allSatisfy { $0 <= $1 }, "progress runs up to 1")

    let control = JobControl(); control.cancel()
    var cancelled = false
    do { _ = try FolderTools.diskUsage(of: folder, control: control, report: noProgress) } catch { cancelled = (error as? FileToolError) == .cancelled }
    expect(cancelled, "can be cancelled")

    let empty = scratchFolder("empty")
    let none = try FolderTools.diskUsage(of: empty, control: JobControl(), report: noProgress)
    expect(none.total == 0 && none.fileCount == 0 && none.entries.isEmpty, "empty folder")
}

await section("Duplicate files") {
    let folder = scratchFolder("dupes")
    let a = folder.appendingPathComponent("a"), b = folder.appendingPathComponent("b")
    try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
    // Three copies of one file, two of another, and look-alikes that differ.
    let original = a.appendingPathComponent("report.pdf")
    fill(original, bytes: 50_000, byte: 1)
    fill(b.appendingPathComponent("report copy.pdf"), bytes: 50_000, byte: 1)
    fill(folder.appendingPathComponent("final.pdf"), bytes: 50_000, byte: 1)
    fill(a.appendingPathComponent("song.mp3"), bytes: 2_000_000, byte: 2)
    fill(b.appendingPathComponent("song 2.mp3"), bytes: 2_000_000, byte: 2)
    fill(a.appendingPathComponent("same size.bin"), bytes: 50_000, byte: 3)
    // Same size and same first and last bytes, different in the middle.
    var middle = Data(repeating: 4, count: 100_000); middle[50_000] = 99
    try Data(repeating: 4, count: 100_000).write(to: a.appendingPathComponent("almost.bin"))
    try middle.write(to: b.appendingPathComponent("almost 2.bin"))
    fill(a.appendingPathComponent("empty1"), bytes: 0)
    fill(b.appendingPathComponent("empty2"), bytes: 0)
    fill(folder.appendingPathComponent(".DS_Store"), bytes: 50_000, byte: 1)
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("alias.pdf"), withDestinationURL: original)
    // The oldest copy is the one to keep.
    try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: original.path)

    var reports: [Double] = []
    let lock = NSLock()
    let report = try FolderTools.findDuplicates(in: folder, control: JobControl()) { value in
        lock.lock(); if let value { reports.append(value) }; lock.unlock()
    }
    expect(report.groups.count == 2, "two sets, got \(report.groups.count)")
    let pdfs = report.groups.first(where: { $0.size == 50_000 })
    let songs = report.groups.first(where: { $0.size == 2_000_000 })
    expect(pdfs?.files.count == 3, "three identical PDFs, got \(String(describing: pdfs?.files.count))")
    expect(songs?.files.count == 2, "two identical songs")
    expect(pdfs?.files.first?.lastPathComponent == original.lastPathComponent, "oldest first, got \(String(describing: pdfs?.files.first?.lastPathComponent))")
    expect(report.wasted == 2 * 50_000 + 2_000_000, "wasted space adds up, got \(report.wasted)")
    expect(report.groups.first == songs, "biggest waste first")
    expect(!report.groups.flatMap(\.files).contains { $0.lastPathComponent.hasPrefix("almost") || $0.lastPathComponent.hasPrefix("empty") || $0.lastPathComponent == ".DS_Store" || $0.lastPathComponent == "alias.pdf" || $0.lastPathComponent == "same size.bin" },
           "look-alikes, empty files, aliases and .DS_Store are not duplicates")
    expect(report.text.contains("2 sets") && report.text.contains("report copy.pdf"), "report text")
    expect(reports.last == 1, "progress ends at 1")

    var removed: [URL] = []
    let count = try FolderTools.trashExtras(of: pdfs!) { removed.append($0) }
    expect(count == 2 && !removed.map(\.lastPathComponent).contains("report.pdf") && removed.count == 2, "keeps the oldest, removes the other two")
    let keepOther = try FolderTools.trashExtras(of: pdfs!, keeping: folder.appendingPathComponent("final.pdf")) { removed.append($0) }
    expect(keepOther == 2 && removed.suffix(2).map(\.lastPathComponent).contains("report.pdf") && !removed.suffix(2).map(\.lastPathComponent).contains("final.pdf"), "can keep a chosen one instead")

    let lonely = scratchFolder("unique")
    fill(lonely.appendingPathComponent("1"), bytes: 10, byte: 1); fill(lonely.appendingPathComponent("2"), bytes: 10, byte: 2)
    let none = try FolderTools.findDuplicates(in: lonely, control: JobControl(), report: noProgress)
    expect(none.groups.isEmpty && none.text.contains("No duplicates"), "nothing found when nothing is repeated")

    let control = JobControl(); control.cancel()
    var cancelled = false
    do { _ = try FolderTools.findDuplicates(in: folder, control: control, report: noProgress) } catch { cancelled = (error as? FileToolError) == .cancelled }
    expect(cancelled, "can be cancelled")
}

await section("Directory tree") {
    let folder = scratchFolder("site")
    let fm = FileManager.default
    for path in ["src/components", "src/lib", "docs", "node_modules/left-pad", ".git/objects"] {
        try fm.createDirectory(at: folder.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    for file in ["README.md", "src/main.swift", "src/components/Button.swift", "src/lib/util.swift", "docs/guide.md", ".env", ".DS_Store", "node_modules/left-pad/index.js"] {
        writeText("x", to: folder.appendingPathComponent(file))
    }
    let tree = try FolderTools.directoryTree(of: folder, control: JobControl())
    let expected = """
    site/
    ├── docs/
    │   └── guide.md
    ├── node_modules/  (not entered)
    ├── src/
    │   ├── components/
    │   │   └── Button.swift
    │   ├── lib/
    │   │   └── util.swift
    │   └── main.swift
    └── README.md

    5 folders, 5 files
    """
    expect(tree == expected, "tree is laid out like `tree`:\n\(tree)")
    expect(!tree.contains(".env") && !tree.contains(".DS_Store") && !tree.contains("left-pad"), "hidden files and generated folders left out")

    let hidden = try FolderTools.directoryTree(of: folder, includesHidden: true, control: JobControl())
    expect(hidden.contains(".env") && hidden.contains("left-pad/") && hidden.contains(".git/"), "everything with hidden on")

    let shallow = try FolderTools.directoryTree(of: folder, maxDepth: 1, control: JobControl())
    expect(shallow.contains("src/  …") && !shallow.contains("main.swift"), "depth limit stops at a folder")

    let saved = try FolderTools.saveTree(tree, for: folder)
    let savedText = try String(contentsOf: saved, encoding: .utf8)
    expect(saved.lastPathComponent == "site (tree).txt" && savedText == tree, "saved next to the folder")
    expect(saved.deletingLastPathComponent() == folder.deletingLastPathComponent(), "outside the folder, so it isn't listed in itself")

    let control = JobControl(); control.cancel()
    var cancelled = false
    do { _ = try FolderTools.directoryTree(of: folder, control: control) } catch { cancelled = (error as? FileToolError) == .cancelled }
    expect(cancelled, "can be cancelled")
}

await section("Compress a folder") {
    let folder = scratchFolder("archive me")
    let inner = folder.appendingPathComponent("inner")
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    writeText(String(repeating: "compressible text ", count: 5000), to: folder.appendingPathComponent("a.txt"))
    writeText("second", to: inner.appendingPathComponent("b.txt"))
    for index in 0..<30 { writeText("file \(index)", to: inner.appendingPathComponent("f\(index).txt")) }

    var reports: [Double] = []
    let lock = NSLock()
    let zip = try FolderTools.compress(folder, control: JobControl()) { value in
        lock.lock(); if let value { reports.append(value) }; lock.unlock()
    }
    expect(zip.lastPathComponent == "archive me.zip" && exists(zip), "zip named after the folder")
    expect(zip.deletingLastPathComponent() == folder.deletingLastPathComponent(), "next to the folder")
    expect(size(zip) > 0 && size(zip) < 90_000 / 4, "it really is compressed: \(size(zip)) bytes")
    expect(reports.last == 1 && zip.pathExtension == "zip", "progress ends at 1")
    expect(zip.path != folder.path && exists(folder), "folder untouched")

    let listing = Process()
    let pipe = Pipe()
    listing.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); listing.arguments = ["-l", zip.path]; listing.standardOutput = pipe
    try listing.run(); listing.waitUntilExit()
    let names = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    expect(names.contains("archive me/a.txt") && names.contains("archive me/inner/b.txt") && names.contains("f29.txt"), "zip holds the folder and everything in it")

    // It unpacks to the same content.
    let out = scratchFolder("unpacked")
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); unzip.arguments = ["-q", zip.path, "-d", out.path]
    try unzip.run(); unzip.waitUntilExit()
    expect((try? String(contentsOf: out.appendingPathComponent("archive me/inner/b.txt"), encoding: .utf8)) == "second", "content survives")

    let second = try FolderTools.compress(folder, control: JobControl(), report: noProgress)
    expect(second.lastPathComponent == "archive me 2.zip", "doesn't overwrite an earlier zip")

    let control = JobControl(); control.cancel()
    var cancelled = false
    do { _ = try FolderTools.compress(folder, control: control, report: noProgress) } catch { cancelled = (error as? FileToolError) == .cancelled }
    expect(cancelled, "can be cancelled")
}

await section("Encrypt a folder") {
    let folder = scratchFolder("secrets")
    writeText("the combination is 1234", to: folder.appendingPathComponent("safe.txt"))
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("more"), withIntermediateDirectories: true)
    writeText("nested", to: folder.appendingPathComponent("more/deep.txt"))

    await expectThrows("no password", containing: "password") {
        _ = try FolderTools.encrypt(folder, password: "", control: JobControl(), report: noProgress)
    }

    var reports: [Double] = []
    let lock = NSLock()
    let image = try FolderTools.encrypt(folder, password: "correct horse", control: JobControl()) { value in
        lock.lock(); if let value { reports.append(value) }; lock.unlock()
    }
    expect(image.lastPathComponent == "secrets (encrypted).dmg" && exists(image), "disk image next to the folder")
    expect(reports.last == 1, "progress ends at 1")
    expect(exists(folder.appendingPathComponent("safe.txt")), "original untouched")

    // The raw bytes must not contain the text.
    let raw = try Data(contentsOf: image)
    expect(raw.range(of: Data("the combination".utf8)) == nil, "the contents are not readable in the file")

    func attach(password: String, at mountPoint: URL) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["attach", image.path, "-stdinpass", "-nobrowse", "-readonly", "-mountpoint", mountPoint.path]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(Data(password.utf8)); try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }
    let wrong = scratchFolder("mount-wrong")
    expect(try attach(password: "wrong password", at: wrong) != 0, "a wrong password can't open it")
    let mount = scratchFolder("mount-ok")
    expect(try attach(password: "correct horse", at: mount) == 0, "the right password opens it")
    expect((try? String(contentsOf: mount.appendingPathComponent("safe.txt"), encoding: .utf8)) == "the combination is 1234", "the files are inside")
    expect((try? String(contentsOf: mount.appendingPathComponent("more/deep.txt"), encoding: .utf8)) == "nested", "folders too")
    let detach = Process()
    detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); detach.arguments = ["detach", mount.path, "-force"]
    detach.standardOutput = FileHandle.nullDevice; detach.standardError = FileHandle.nullDevice
    try detach.run(); detach.waitUntilExit()

    let control = JobControl(); control.cancel()
    var cancelled = false
    do { _ = try FolderTools.encrypt(folder, password: "x", control: control, report: noProgress) } catch { cancelled = (error as? FileToolError) == .cancelled }
    expect(cancelled, "can be cancelled")
}

await section("Open in other apps") {
    if let code = FolderTools.visualStudioCodeURL() {
        expect(exists(code) && code.pathExtension == "app", "Visual Studio Code found at \(code.path)")
    } else {
        expect(!exists(URL(fileURLWithPath: "/Applications/Visual Studio Code.app")), "not found, and not in Applications")
    }
    expect(FolderTools.terminalURL.map(exists) == true, "Terminal found")
}

try? FileManager.default.removeItem(at: root)
// Mounted images from the encryption check, in case a detach was refused.
print("")
if !skipped.isEmpty { skipped.forEach { print("  skipped: \($0)") } }
if failures > 0 {
    print("File tools: \(failures) of \(checks) checks FAILED")
    exit(1)
}
print("File tools: all \(checks) checks passed")
