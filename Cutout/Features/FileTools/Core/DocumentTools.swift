//
//  DocumentTools.swift
//  Cutout
//
//  Turning documents into PDF, joining PDFs, and getting the text out of a document to translate it.
//

import Foundation
import AppKit
import PDFKit
import UniformTypeIdentifiers

nonisolated enum DocumentTools {
    static let wordTypes: [UTType] = [
        UTType("org.openxmlformats.wordprocessingml.document"),
        UTType("com.microsoft.word.doc"),
        UTType("org.oasis-open.opendocument.text")
    ].compactMap { $0 }

    /// Documents this knows about. Some can be shown and not converted: see `canConvertToPDF`.
    static let officeTypes: [UTType] = wordTypes + [
        UTType("com.apple.iwork.pages.sffpages"),
        UTType("com.apple.iwork.keynote.sffkey"),
        UTType("com.apple.iwork.numbers.sffnumbers"),
        UTType("org.openxmlformats.spreadsheetml.sheet"),
        UTType("org.openxmlformats.presentationml.presentation")
    ].compactMap { $0 }

    private static func type(of url: URL) -> UTType? {
        (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(filenameExtension: url.pathExtension)
    }

    private static func isPDF(_ url: URL) -> Bool { type(of: url)?.conforms(to: .pdf) == true }
    private static func isImage(_ url: URL) -> Bool { type(of: url)?.conforms(to: .image) == true }

    /// Text, rich text, web pages and Word files are drawn by macOS itself. Images become a page each.
    static func canConvertToPDF(_ url: URL) -> Bool {
        guard let type = type(of: url), !type.conforms(to: .pdf) else { return false }
        return type.conforms(to: .text) || type.conforms(to: .rtf) || type.conforms(to: .rtfd)
            || type.conforms(to: .flatRTFD) || type.conforms(to: .html) || type.conforms(to: .image)
            || wordTypes.contains { type.conforms(to: $0) }
    }

    /// What can be put into a merged PDF.
    static func canMerge(_ url: URL) -> Bool { isPDF(url) || canConvertToPDF(url) }

    /// Whether the words can be read out for translating.
    static func canTranslate(_ url: URL) -> Bool {
        guard let type = type(of: url) else { return false }
        return type.conforms(to: .pdf) || (canConvertToPDF(url) && !type.conforms(to: .image))
    }

    // MARK: - To PDF

    static func toPDF(_ url: URL) async throws -> URL {
        guard canConvertToPDF(url) else {
            throw FileToolError(isPDF(url) ? "It is a PDF already." : "Cutout can't turn this kind of file into a PDF.")
        }
        let output = OutputName.beside(url, ext: "pdf")
        let document = try await pdfDocument(for: url)
        guard document.write(to: output) else { throw FileToolError("Couldn't save the PDF.") }
        return output
    }

    /// The pages of any convertible file, or of a PDF as it is.
    private static func pdfDocument(for url: URL) async throws -> PDFDocument {
        if isPDF(url) {
            guard let document = PDFDocument(url: url) else { throw FileToolError("Couldn't open \(url.lastPathComponent).") }
            return document
        }
        if isImage(url) {
            guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else {
                throw FileToolError("Couldn't open \(url.lastPathComponent) as an image.")
            }
            let document = PDFDocument()
            document.insert(page, at: 0)
            return document
        }
        let text = try await attributedText(of: url)
        guard text.length > 0 else { throw FileToolError("\(url.lastPathComponent) is empty.") }
        guard let data = pdfData(from: text), let document = PDFDocument(data: data), document.pageCount > 0 else {
            throw FileToolError("Couldn't lay out \(url.lastPathComponent).")
        }
        return document
    }

    static func attributedText(of url: URL) async throws -> NSAttributedString {
        guard let type = type(of: url) else { throw FileToolError("Unknown file type.") }

        if type.conforms(to: .plainText) || (type.conforms(to: .text) && !type.conforms(to: .html) && !type.conforms(to: .rtf)) {
            var encoding = String.Encoding.utf8
            guard let string = try? String(contentsOf: url, usedEncoding: &encoding)
                    ?? String(contentsOf: url, encoding: .isoLatin1) else {
                throw FileToolError("Couldn't read \(url.lastPathComponent) as text.")
            }
            return NSAttributedString(string: string, attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.black
            ])
        }

        let isHTML = type.conforms(to: .html)
        let load: @Sendable () throws -> NSAttributedString = {
            do { return try NSAttributedString(url: url, options: [:], documentAttributes: nil) }
            catch { throw FileToolError("Couldn't open \(url.lastPathComponent): \(error.localizedDescription)") }
        }
        // Web pages are read with WebKit, which only works on the main thread.
        return isHTML ? try await MainActor.run { try load() } : try load()
    }

    static var pageSize: CGSize {
        Locale.current.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595.28, height: 841.89)
    }

    /// A rich text laid out over as many pages as it needs, with a margin of three-quarters of an inch.
    static func pdfData(from text: NSAttributedString) -> Data? {
        let page = pageSize, margin: CGFloat = 54
        let content = CGSize(width: page.width - 2 * margin, height: page.height - 2 * margin)

        // Plain colours on white: a document with white text would otherwise vanish.
        let storage = NSTextStorage(attributedString: text)
        storage.beginEditing()
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let color = value as? NSColor, let rgb = color.usingColorSpace(.deviceRGB), rgb.brightnessComponent > 0.85,
               rgb.alphaComponent > 0 {
                storage.addAttribute(.foregroundColor, value: NSColor.black, range: range)
            }
        }
        storage.endEditing()

        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var pages: [(NSTextContainer, NSRange)] = []
        while pages.count < 3000 {
            let container = NSTextContainer(size: content)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let range = layout.glyphRange(for: container)
            if range.length == 0 { layout.removeTextContainer(at: layout.textContainers.count - 1); break }
            pages.append((container, range))
            if NSMaxRange(range) >= layout.numberOfGlyphs { break }
        }
        guard !pages.isEmpty else { return nil }

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: page)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return nil
        }
        for (_, range) in pages {
            context.beginPDFPage(nil)
            context.saveGState()
            // Text is drawn from the top left.
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            layout.drawBackground(forGlyphRange: range, at: CGPoint(x: margin, y: margin))
            layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: margin, y: margin))
            NSGraphicsContext.restoreGraphicsState()
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    // MARK: - Merging

    static func merge(_ urls: [URL], report: @escaping ProgressReport = { _ in }) async throws -> URL {
        guard urls.count >= 2 else { throw FileToolError("Pick at least two files to merge.") }
        if let unsupported = urls.first(where: { !canMerge($0) }) {
            throw FileToolError("\(unsupported.lastPathComponent) can't be put into a PDF.")
        }
        let merged = PDFDocument()
        for (index, url) in urls.enumerated() {
            let part = try await pdfDocument(for: url)
            for pageIndex in 0..<part.pageCount {
                if let page = part.page(at: pageIndex) { merged.insert(page, at: merged.pageCount) }
            }
            report(Double(index + 1) / Double(urls.count))
        }
        guard let first = urls.first else { throw FileToolError("Nothing to merge.") }
        let output = OutputName.unique(in: first.deletingLastPathComponent(), name: "Merged", ext: "pdf")
        guard merged.write(to: output) else { throw FileToolError("Couldn't save the merged PDF.") }
        return output
    }

    // MARK: - Translating

    /// Sends a batch of paragraphs and gets as many back, in order.
    typealias Translator = @Sendable ([String]) async throws -> [String]

    static func extractText(from url: URL) async throws -> String {
        if isPDF(url) {
            guard let document = PDFDocument(url: url) else { throw FileToolError("Couldn't open \(url.lastPathComponent).") }
            guard let text = document.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FileToolError("This PDF has no text to translate. It may be a scan: try reading its text first.")
            }
            return reflow(text)
        }
        guard canTranslate(url) else { throw FileToolError("Cutout can't read the text of this kind of file.") }
        return try await attributedText(of: url).string
    }

    /// PDF text comes broken at the end of every printed line. Lines are joined back into
    /// paragraphs, which are what is worth translating.
    static func reflow(_ text: String) -> String {
        var paragraphs: [String] = []
        var current = ""
        let enders: Set<Character> = [".", "!", "?", ":", ";", "”", "\"", "…", "。"]
        for rawLine in text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !current.isEmpty { paragraphs.append(current); current = "" }
                continue
            }
            if current.isEmpty {
                current = line
            } else if current.hasSuffix("-"), let next = line.first, next.isLowercase {
                // A word split across two lines.
                current.removeLast()
                current += line
            } else if let last = current.last, enders.contains(last), line.first?.isUppercase == true, current.count < 60 {
                // A short line that ends a sentence and a capital after it: a heading or list item.
                paragraphs.append(current)
                current = line
            } else {
                current += " " + line
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n\n")
    }

    /// Translates the paragraphs of a text in groups, keeping blank lines where they were.
    static func translate(_ text: String, batchSize: Int = 25, translator: Translator,
                          control: JobControl, report: @escaping ProgressReport) async throws -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let indexes = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        guard !indexes.isEmpty else { throw FileToolError("There is no text to translate.") }

        var result = lines
        var done = 0
        for start in stride(from: 0, to: indexes.count, by: batchSize) {
            try control.check()
            let batch = Array(indexes[start..<min(start + batchSize, indexes.count)])
            let translated = try await translator(batch.map { lines[$0] })
            guard translated.count == batch.count else { throw FileToolError("The translation came back incomplete.") }
            for (offset, index) in batch.enumerated() { result[index] = translated[offset] }
            done += batch.count
            report(Double(done) / Double(indexes.count))
        }
        return result.joined(separator: "\n")
    }

    /// Translates a document into a new file: text stays text, and everything else becomes a PDF.
    static func translateDocument(_ url: URL, languageName: String, translator: Translator,
                                  control: JobControl, report: @escaping ProgressReport) async throws -> URL {
        let text = try await extractText(from: url)
        let translated = try await translate(text, translator: translator, control: control, report: report)
        let isText = type(of: url)?.conforms(to: .plainText) == true

        if isText {
            let output = OutputName.beside(url, adding: languageName, ext: url.pathExtension.isEmpty ? "txt" : url.pathExtension)
            do { try translated.write(to: output, atomically: true, encoding: .utf8) }
            catch { throw FileToolError("Couldn't save the translation: \(error.localizedDescription)") }
            return output
        }
        let attributed = NSAttributedString(string: translated, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black
        ])
        guard let data = pdfData(from: attributed) else { throw FileToolError("Couldn't lay out the translation.") }
        let output = OutputName.beside(url, adding: languageName, ext: "pdf")
        do { try data.write(to: output, options: .atomic) }
        catch { throw FileToolError("Couldn't save the translation: \(error.localizedDescription)") }
        return output
    }
}
