//
//  ShelfViews.swift
//  Cutout
//
//  The shelf's files as the island shows them: a strip under the closed island and the hover
//  preview, the bigger grid on the Shelf page, the menu of what can be done with each file,
//  and the bar for a job at work.
//

import SwiftUI
import AppKit
import QuickLookThumbnailing

/// What the shelf needs in room, which the island's layout adds up.
enum ShelfMetrics {
    static let cellWidth: CGFloat = 64
    static let cellHeight: CGFloat = 64
    static let cellSpacing: CGFloat = 4
    static let stripWidth: CGFloat = 360
    static let jobHeight: CGFloat = 38

    static let pageCellWidth: CGFloat = 76
    static let pageCellHeight: CGFloat = 84

    static func pageFilesHeight(rows: Int) -> CGFloat {
        CGFloat(rows) * pageCellHeight + CGFloat(max(rows - 1, 0)) * cellSpacing + 12
    }
}

// MARK: - Icons

/// The file's own preview where macOS has one, and its Finder icon until then or when it doesn't.
struct ShelfThumbnail: View {
    let url: URL
    let side: CGFloat
    @State private var image: NSImage?

    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
            .task(id: url) {
                let key = "\(url.path)@\(Int(side))" as NSString
                if let cached = Self.cache.object(forKey: key) { image = cached; return }
                let request = QLThumbnailGenerator.Request(
                    fileAt: url, size: CGSize(width: side, height: side),
                    scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
                if let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                    Self.cache.setObject(thumbnail.nsImage, forKey: key)
                    image = thumbnail.nsImage
                }
            }
    }
}

// MARK: - Items

struct ShelfCell: View {
    let item: ShelfItem
    @ObservedObject var shelf: ShelfManager
    let actions: FileActions

    @State private var isHovered = false

    private var isSelected: Bool { shelf.selection.contains(item.id) }

    var body: some View {
        VStack(spacing: 4) {
            ShelfThumbnail(url: item.url, side: 44)
            Text(item.name)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(height: 26, alignment: .top)
        }
        .frame(width: ShelfMetrics.pageCellWidth, height: ShelfMetrics.pageCellHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.18 : (isHovered ? 0.09 : 0)))
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Button { shelf.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("Remove from shelf (keeps the file)")
                .padding(2)
            }
        }
        .overlay(alignment: .topLeading) {
            if isHovered {
                Menu {
                    FileActionsMenu(urls: shelf.targets(for: item), actions: actions, shelf: shelf)
                } label: {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("What can be done with this")
                .padding(2)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        // One handler for both clicks, so a selection is instant: waiting to see whether a
        // second click follows is what made it feel slow.
        .onTapGesture {
            let event = NSApp.currentEvent
            // The shelf is typed into: ⌘A, ⌘C and so on need the island to be the key window.
            event?.window?.makeKey()
            if (event?.clickCount ?? 1) >= 2 {
                shelf.open(item)
            } else {
                shelf.click(item, modifiers: event?.modifierFlags ?? [])
            }
        }
        .onDrag {
            // Dragging a file that isn't picked picks it, as in Finder.
            if !isSelected { shelf.click(item, modifiers: []) }
            return NSItemProvider(contentsOf: item.url) ?? NSItemProvider()
        }
        .contextMenu {
            FileActionsMenu(urls: shelf.targets(for: item), actions: actions, shelf: shelf)
        }
        .help("\(item.name). Click to select, ⇧ for a range, ⌘ to add, double-click to open, drag to move it into an app.")
    }
}

private struct CellFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The files in as many rows as are wanted, scrolling sideways. Dragging over the empty part
/// draws a box that picks whatever it touches.
struct ShelfGrid: View {
    @ObservedObject var shelf: ShelfManager
    let actions: FileActions
    let rows: Int

    @State private var frames: [String: CGRect] = [:]
    @State private var box: CGRect?
    @State private var selectionBeforeBox: Set<String> = []

    private static let space = "shelfContent"

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(
                    rows: Array(repeating: GridItem(.fixed(ShelfMetrics.pageCellHeight), spacing: ShelfMetrics.cellSpacing),
                                count: max(rows, 1)),
                    spacing: ShelfMetrics.cellSpacing
                ) {
                    ForEach(shelf.items) { item in
                        ShelfCell(item: item, shelf: shelf, actions: actions)
                            .background {
                                GeometryReader { cell in
                                    Color.clear.preference(key: CellFrames.self,
                                                           value: [item.id: cell.frame(in: .named(Self.space))])
                                }
                            }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                // At least as wide as the view, so there is empty space to drag a box in.
                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .topLeading)
                .background { boxGesture }
                .overlay(alignment: .topLeading) { boxShape }
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(CellFrames.self) { frames = $0 }
            }
        }
    }

    private var boxGesture: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
                NSApp.currentEvent?.window?.makeKey()
                if !(NSApp.currentEvent?.modifierFlags.contains(.command) ?? false) { shelf.clearSelection() }
            }
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        if box == nil {
                            NSApp.currentEvent?.window?.makeKey()
                            // With ⇧ or ⌘ held, the box adds to what was picked.
                            let extends = NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty == false
                            selectionBeforeBox = extends ? shelf.selection : []
                        }
                        let rect = CGRect(
                            x: min(value.startLocation.x, value.location.x), y: min(value.startLocation.y, value.location.y),
                            width: abs(value.location.x - value.startLocation.x),
                            height: abs(value.location.y - value.startLocation.y))
                        box = rect
                        let touched = Set(frames.filter { $0.value.intersects(rect) }.keys)
                        shelf.setSelection(selectionBeforeBox.union(touched))
                    }
                    .onEnded { _ in box = nil }
            )
    }

    @ViewBuilder
    private var boxShape: some View {
        if let box {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.accentColor.opacity(0.18))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
        }
    }
}

/// A file tool's bar under the closed island and the hover preview.
struct JobStripView: View {
    @ObservedObject var jobs: FileJobCenter
    let onOpenShelf: () -> Void

    var body: some View {
        if let job = jobs.visible {
            JobRow(job: job, jobs: jobs, onOpenShelf: onOpenShelf)
                .foregroundStyle(.white)
        }
    }
}

// MARK: - Jobs

/// A job's bar while it works, and what it made once it is done.
struct JobRow: View {
    let job: FileJobState
    @ObservedObject var jobs: FileJobCenter
    let onOpenShelf: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if job.isRunning {
                    ProgressBar(value: job.progress)
                        .frame(height: 4)
                }
            }

            if job.isRunning, let progress = job.progress {
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var headline: String {
        switch job.phase {
        case .running: return job.title
        case .finished:
            switch job.outcome {
            case .files(let urls)?:
                return urls.count == 1 ? "Saved \(urls[0].lastPathComponent)" : "Saved \(urls.count) files"
            case .report(let report)?: return report.title
            case nil: return "Done"
            }
        case .failed(let message): return message
        case .cancelled: return "Cancelled"
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch job.phase {
        case .running:
            Image(systemName: job.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        case .finished:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "xmark.circle")
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch job.phase {
        case .running:
            smallButton("xmark", help: "Cancel") { jobs.cancel(job.id) }
        case .finished:
            switch job.outcome {
            case .files(let urls)?:
                smallButton("folder", help: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            case .report?:
                smallButton("doc.text.magnifyingglass", help: "Read it") { onOpenShelf() }
            case nil: EmptyView()
            }
            smallButton("xmark", help: "Dismiss") { jobs.dismiss(job.id) }
        case .failed, .cancelled:
            smallButton("xmark", help: "Dismiss") { jobs.dismiss(job.id) }
        }
    }

    private func smallButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
                .background(.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A bar that fills as the work goes, or keeps sweeping when the length of the work isn't known.
struct ProgressBar: View {
    let value: Double?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                if let value {
                    Capsule()
                        .fill(.white.opacity(0.9))
                        .frame(width: max(4, proxy.size.width * min(max(value, 0), 1)))
                        .animation(.easeOut(duration: 0.15), value: value)
                } else {
                    TimelineView(.animation) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                        let width = proxy.size.width * 0.35
                        Capsule()
                            .fill(.white.opacity(0.9))
                            .frame(width: width)
                            .offset(x: (proxy.size.width + width) * phase - width)
                    }
                    .clipShape(Capsule())
                }
            }
        }
    }
}

// MARK: - Menu

/// What can be done with the chosen files, by what they are.
struct FileActionsMenu: View {
    let urls: [URL]
    let actions: FileActions
    let shelf: ShelfManager

    private var kind: FileKind? {
        let kinds = Set(urls.map(FileKind.of))
        return kinds.count == 1 ? kinds.first : nil
    }

    var body: some View {
        if let first = urls.first {
            switch kind {
            case .image?: imageTools
            case .video?: videoTools
            case .audio?: audioTools
            case .document?: documentTools
            case .folder?: folderTools(first)
            default: mixedTools
            }
            Divider()
            commonTools(first)
        }
    }

    // MARK: Images

    @ViewBuilder
    private var imageTools: some View {
        Menu("Convert to") {
            ForEach(ImageFormat.allCases.filter { $0 != .webp || WebPEncoder.isAvailable }, id: \.self) { format in
                Button(format.title) { actions.convertImages(urls, to: format) }
            }
        }
        Menu("Resize") {
            ForEach([75, 50, 25], id: \.self) { percent in
                Button("\(percent)%") { actions.resizeImages(urls, .percent(percent)) }
            }
            Divider()
            ForEach([3840, 1920, 1280, 800], id: \.self) { side in
                Button("Longest side \(side) px") { actions.resizeImages(urls, .longestSide(side)) }
            }
        }
        Menu("Compress") {
            Button("Light (quality 85%)") { actions.compressImages(urls, quality: 0.85) }
            Button("Medium (quality 70%)") { actions.compressImages(urls, quality: 0.7) }
            Button("Strong (quality 50%)") { actions.compressImages(urls, quality: 0.5) }
        }
        Button("Remove metadata (EXIF, location)") { actions.removeMetadata(urls) }
        Button("Remove background") { actions.removeBackground(urls) }
        if urls.count == 1, let url = urls.first {
            Button("Extract text (OCR)") { actions.recognizeText(url) }
        }
        if urls.allSatisfy(DocumentTools.canMerge) {
            Divider()
            Button("Make a PDF") { actions.convertToPDF(urls) }
            if urls.count > 1 { Button("Merge into one PDF") { actions.merge(urls) } }
        }
    }

    // MARK: Video and audio

    @ViewBuilder
    private var videoTools: some View {
        Menu("Convert to") {
            ForEach(VideoFormat.allCases, id: \.self) { format in
                Button(format.title) { actions.convertVideos(urls, to: format) }
            }
            Divider()
            Button("HEVC in MP4 (smaller)") { actions.convertVideos(urls, to: .mp4, hevc: true) }
        }
        Menu("Extract audio") {
            ForEach(AudioFormat.allCases, id: \.self) { format in
                Button(format.title) { actions.extractAudio(urls, as: format) }
            }
        }
        Menu("Compress video") {
            ForEach(VideoCompression.allCases, id: \.self) { level in
                Button(level.title) { actions.compressVideos(urls, level) }
            }
        }
        if urls.count == 1, let url = urls.first {
            Button("Show info (codec, bitrate, HDR…)") { actions.showMediaInfo(url) }
        }
    }

    @ViewBuilder
    private var audioTools: some View {
        Menu("Convert to") {
            ForEach(AudioFormat.allCases, id: \.self) { format in
                Button(format.title) { actions.convertAudio(urls, to: format) }
            }
        }
        if urls.count == 1, let url = urls.first {
            Button("Show info (codec, bitrate…)") { actions.showMediaInfo(url) }
        }
    }

    // MARK: Documents

    @ViewBuilder
    private var documentTools: some View {
        if urls.allSatisfy(DocumentTools.canConvertToPDF) {
            Button("Convert to PDF") { actions.convertToPDF(urls) }
        }
        if urls.count > 1, urls.allSatisfy(DocumentTools.canMerge) {
            Button("Merge into one PDF") { actions.merge(urls) }
        }
        if LyricsTranslation.isAvailable, urls.allSatisfy(DocumentTools.canTranslate) {
            Menu("Translate to") {
                ForEach(LyricsTranslation.languages, id: \.code) { language in
                    Button(language.name) { actions.translate(urls, to: language) }
                }
            }
        }
    }

    // MARK: Folders

    @ViewBuilder
    private func folderTools(_ folder: URL) -> some View {
        if urls.count == 1 {
            Button("Analyze disk usage") { actions.analyzeDiskUsage(folder) }
            Button("Find duplicate files") { actions.findDuplicates(folder) }
            Button("Generate directory tree") { actions.directoryTree(folder) }
            Divider()
        }
        Button("Compress to ZIP") { actions.compress(urls) }
        if urls.count == 1 {
            Button("Encrypt contents…") { actions.encrypt(folder) }
            Divider()
            if FolderTools.terminalURL != nil {
                Button("Open in Terminal") { actions.openInTerminal(folder) }
            }
            if FolderTools.visualStudioCodeURL() != nil {
                Button("Open in VS Code") { actions.openInCode(folder) }
            }
        }
    }

    @ViewBuilder
    private var mixedTools: some View {
        if urls.count > 1, urls.allSatisfy(DocumentTools.canMerge) {
            Button("Merge into one PDF") { actions.merge(urls) }
        }
    }

    // MARK: Everyone

    @ViewBuilder
    private func commonTools(_ first: URL) -> some View {
        if urls.count == 1 {
            Button("Open") { NSWorkspace.shared.open(first) }
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        Button("AirDrop") { shelf.airDrop(urls) }
        Button("Remove from shelf") { shelf.removeURLs(urls) }
    }
}

// MARK: - Reports

/// What a job found: text to read, copy or save, and for duplicates the sets to clear up.
struct FileReportView: View {
    let report: FileReport
    @ObservedObject var jobs: FileJobCenter
    @State private var savedAs: URL?
    @State private var copied = false
    @State private var problem: String?
    @State private var trashed: Set<Int> = []

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(report.title)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                PanelChip(title: copied ? "Copied" : "Copy", isSelected: copied) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report.text, forType: .string)
                    copied = true
                }
                if let save = report.save {
                    PanelChip(title: savedAs == nil ? report.saveTitle : "Saved", isSelected: savedAs != nil) {
                        do {
                            let url = try save()
                            savedAs = url
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        } catch { problem = error.localizedDescription }
                    }
                }
                Button { jobs.report = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            if let problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(.orange).padding(.horizontal, 12)
            }

            if let found = report.duplicates, !found.groups.isEmpty {
                duplicateList(found)
            } else {
                ScrollView {
                    Text(report.text)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }
        }
    }

    private func duplicateList(_ found: DuplicateReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(found.groups.count) sets, \(ByteText.string(found.wasted)) could be freed. The oldest copy of each is kept.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                ForEach(Array(found.groups.enumerated()), id: \.offset) { index, group in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("\(group.files.count) × \(ByteText.string(group.size))")
                                .font(.system(size: 11, weight: .semibold))
                            Spacer()
                            if trashed.contains(index) {
                                Text("In the Trash").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                            } else {
                                Button("Trash \(group.files.count - 1) extra") {
                                    do {
                                        try FolderTools.trashExtras(of: group)
                                        trashed.insert(index)
                                    } catch { problem = error.localizedDescription }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.white.opacity(0.14), in: Capsule())
                            }
                        }
                        ForEach(group.files, id: \.self) { file in
                            Text(file.path)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(file == group.files.first ? 0.85 : 0.55))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .onTapGesture { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                .help("Show in Finder")
                        }
                    }
                    .padding(8)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }
}
