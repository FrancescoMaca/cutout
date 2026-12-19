//
//  FileActions.swift
//  Cutout
//
//  What can be done with a file or folder, by kind, and the jobs that do it.
//

import SwiftUI
import AppKit

@MainActor
struct FileActions {
    let jobs: FileJobCenter
    let shelf: ShelfManager

    // MARK: - Starting jobs

    /// One job over several files, with the bar covering all of them.
    private func batch(_ urls: [URL], title: String, symbol: String,
                       each: @escaping @Sendable (URL, JobControl, @escaping ProgressReport) async throws -> URL) {
        let label = urls.count == 1 ? "\(title) \(urls[0].lastPathComponent)" : "\(title) \(urls.count) files"
        jobs.start(label, symbol: symbol) { control, report in
            var made: [URL] = []
            for (index, url) in urls.enumerated() {
                try control.check()
                let share = 1 / Double(urls.count), base = Double(index) * share
                made.append(try await each(url, control) { value in report(value.map { base + $0 * share }) })
            }
            return .files(made)
        }
    }

    /// For tools that finish too quickly to have a bar of their own.
    private func quick(_ urls: [URL], title: String, symbol: String,
                       each: @escaping @Sendable (URL) throws -> URL) {
        batch(urls, title: title, symbol: symbol) { url, control, report in
            report(nil)
            return try each(url)
        }
    }

    // MARK: - Images

    func convertImages(_ urls: [URL], to format: ImageFormat) {
        quick(urls, title: "Converting to \(format.title):", symbol: "photo") { try ImageTools.convert($0, to: format) }
    }

    func resizeImages(_ urls: [URL], _ scale: ImageTools.Scale) {
        quick(urls, title: "Resizing", symbol: "arrow.up.left.and.arrow.down.right") { try ImageTools.shrink($0, scale: scale, quality: 0.9) }
    }

    func compressImages(_ urls: [URL], quality: Double) {
        quick(urls, title: "Compressing", symbol: "arrow.down.right.and.arrow.up.left") { try ImageTools.shrink($0, scale: nil, quality: quality) }
    }

    func removeMetadata(_ urls: [URL]) {
        quick(urls, title: "Removing metadata from", symbol: "location.slash") { try ImageTools.removeMetadata($0) }
    }

    func removeBackground(_ urls: [URL]) {
        quick(urls, title: "Removing the background of", symbol: "person.crop.rectangle") { try ImageTools.removeBackground($0) }
    }

    func recognizeText(_ url: URL) {
        jobs.start("Reading text in \(url.lastPathComponent)", symbol: "text.viewfinder") { _, report in
            report(nil)
            let text = try ImageTools.recognizeText(in: url)
            var result = FileReport(title: "Text in \(url.lastPathComponent)", text: text)
            result.save = { try ImageTools.saveText(text, besides: url) }
            result.saveTitle = "Save as .txt"
            return .report(result)
        }
    }

    // MARK: - Video and audio

    func convertVideos(_ urls: [URL], to format: VideoFormat, hevc: Bool = false) {
        batch(urls, title: "Converting to \(hevc ? "HEVC " : "")\(format.title):", symbol: "film") { url, control, report in
            try await MediaTools.convertVideo(url, to: format, hevc: hevc, control: control, report: report)
        }
    }

    func compressVideos(_ urls: [URL], _ level: VideoCompression) {
        batch(urls, title: "Compressing", symbol: "film") { url, control, report in
            try await MediaTools.compressVideo(url, level: level, control: control, report: report)
        }
    }

    func extractAudio(_ urls: [URL], as format: AudioFormat) {
        batch(urls, title: "Extracting audio from", symbol: "waveform") { url, control, report in
            try await MediaTools.extractAudio(url, as: format, control: control, report: report)
        }
    }

    func convertAudio(_ urls: [URL], to format: AudioFormat) {
        batch(urls, title: "Converting to \(format.title):", symbol: "waveform") { url, control, report in
            try await MediaTools.convertAudio(url, to: format, control: control, report: report)
        }
    }

    func showMediaInfo(_ url: URL) {
        jobs.start("Reading \(url.lastPathComponent)", symbol: "info.circle") { _, report in
            report(nil)
            let info = try await MediaTools.inspect(url)
            return .report(FileReport(title: url.lastPathComponent, text: info.text))
        }
    }

    // MARK: - Documents

    func convertToPDF(_ urls: [URL]) {
        batch(urls, title: "Making a PDF of", symbol: "doc.richtext") { url, _, report in
            report(nil)
            return try await DocumentTools.toPDF(url)
        }
    }

    func merge(_ urls: [URL]) {
        jobs.start("Merging \(urls.count) files into one PDF", symbol: "doc.on.doc") { _, report in
            .files([try await DocumentTools.merge(urls, report: report)])
        }
    }

    func translate(_ urls: [URL], to language: (code: String, name: String)) {
        guard #available(macOS 15.0, *) else { return }
        batch(urls, title: "Translating", symbol: "translate") { url, control, report in
            try await DocumentTranslationRunner.translate(url, to: language, control: control, report: report)
        }
    }

    // MARK: - Folders

    func analyzeDiskUsage(_ folder: URL) {
        jobs.start("Measuring \(folder.lastPathComponent)", symbol: "chart.pie") { control, report in
            let usage = try FolderTools.diskUsage(of: folder, control: control, report: report)
            return .report(FileReport(title: "Disk usage of \(folder.lastPathComponent)", text: usage.text))
        }
    }

    func findDuplicates(_ folder: URL) {
        jobs.start("Looking for duplicates in \(folder.lastPathComponent)", symbol: "square.on.square") { control, report in
            let found = try FolderTools.findDuplicates(in: folder, control: control, report: report)
            var result = FileReport(title: "Duplicates in \(folder.lastPathComponent)", text: found.text)
            result.duplicates = found
            return .report(result)
        }
    }

    func compress(_ folders: [URL]) {
        batch(folders, title: "Compressing", symbol: "doc.zipper") { folder, control, report in
            try FolderTools.compress(folder, control: control, report: report)
        }
    }

    func encrypt(_ folder: URL) {
        guard let password = PasswordPrompt.ask(for: folder.lastPathComponent) else { return }
        jobs.start("Encrypting \(folder.lastPathComponent)", symbol: "lock.doc") { control, report in
            .files([try FolderTools.encrypt(folder, password: password, control: control, report: report)])
        }
    }

    func directoryTree(_ folder: URL) {
        jobs.start("Mapping \(folder.lastPathComponent)", symbol: "list.bullet.indent") { control, report in
            report(nil)
            let tree = try FolderTools.directoryTree(of: folder, control: control)
            var result = FileReport(title: "Tree of \(folder.lastPathComponent)", text: tree)
            result.save = { try FolderTools.saveTree(tree, for: folder) }
            result.saveTitle = "Save as .txt"
            return .report(result)
        }
    }

    func openInTerminal(_ folder: URL) {
        guard let terminal = FolderTools.terminalURL else { return }
        FolderTools.open(folder, with: terminal)
    }

    func openInCode(_ folder: URL) {
        guard let code = FolderTools.visualStudioCodeURL() else { return }
        FolderTools.open(folder, with: code)
    }
}

/// Asks for a password twice, as a lost one can't be got back.
@MainActor
enum PasswordPrompt {
    static func ask(for name: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Encrypt “\(name)”"
        alert.informativeText = "Cutout makes an encrypted disk image next to the folder. There is no way to get the files back without the password, and Cutout doesn't keep it."
        alert.addButton(withTitle: "Encrypt")
        alert.addButton(withTitle: "Cancel")

        let first = NSSecureTextField(frame: NSRect(x: 0, y: 28, width: 260, height: 24))
        first.placeholderString = "Password"
        let second = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        second.placeholderString = "Password again"
        let stack = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        stack.addSubview(first)
        stack.addSubview(second)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = first

        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            if first.stringValue.isEmpty {
                alert.informativeText = "Choose a password first."
            } else if first.stringValue != second.stringValue {
                alert.informativeText = "The two passwords are different. Type them again."
            } else {
                return first.stringValue
            }
        }
        return nil
    }
}
