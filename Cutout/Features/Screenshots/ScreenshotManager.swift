import AppKit
import Combine
import Darwin
import QuickLookThumbnailing

struct ScreenshotItem: Identifiable, Equatable {
    let url: URL
    let date: Date

    /// Taken to the clipboard rather than a file, and saved by Cutout, which also removes it.
    var isFromClipboard = false

    var id: String { url.path }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// The last change to the pasteboard that Cutout made itself, so that it isn't taken for a screenshot.
enum OwnPasteboardWrite {
    @MainActor static var changeCount = -1
}

/// Watches the macOS screenshot folder. Files are only read, never moved or deleted.
@MainActor
final class ScreenshotManager: ObservableObject {
    @Published private(set) var items: [ScreenshotItem] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    @Published private(set) var errorMessage: String?

    let captured = PassthroughSubject<ScreenshotItem, Never>()

    private let settings: SettingsManager
    private var source: DispatchSourceFileSystemObject?
    private var scanTask: Task<Void, Never>?
    private var seenPaths = Set<String>()
    private var cancellables = Set<AnyCancellable>()
    private var isRunning = false
    private var pasteboardTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var expiryTask: Task<Void, Never>?

    private let maxItems = 20
    private let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "pdf", "mov", "mp4"]

    init(settings: SettingsManager) {
        self.settings = settings

        settings.$clipboardScreenshotMinutes
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.removeExpired() }
            .store(in: &cancellables)

        settings.$screenshotFolderPath
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isRunning else { return }
                self.stop()
                self.start()
            }
            .store(in: &cancellables)
    }

    var folderURL: URL {
        if !settings.screenshotFolderPath.isEmpty {
            return URL(fileURLWithPath: settings.screenshotFolderPath, isDirectory: true)
        }

        let systemSetting = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString)
        if let path = systemSetting as? String, !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }

        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        seenPaths.removeAll()
        items = []
        errorMessage = nil

        watchPasteboard()
        removeExpired()
        let kept = savedScreenshots()

        guard let existing = candidates() else {
            items = kept
            kept.forEach(loadThumbnail)
            return
        }

        // Show recent screenshots right away, without announcing them.
        seenPaths = Set(existing.map(\.url.path))
        items = existing
            .filter { isScreenshot($0.url) }
            .sorted { $0.date > $1.date }
            .prefix(8)
            .map { $0 }
        items = (items + kept).sorted { $0.date > $1.date }
        items.forEach(loadThumbnail)

        watch()
    }

    func stop() {
        isRunning = false
        pasteboardTimer?.invalidate()
        pasteboardTimer = nil
        expiryTask?.cancel()
        expiryTask = nil
        scanTask?.cancel()
        scanTask = nil
        source?.cancel()
        source = nil
    }

    private func watch() {
        let descriptor = Darwin.open(folderURL.path, O_EVTONLY)
        guard descriptor >= 0 else {
            errorMessage = "Cannot watch \(folderURL.lastPathComponent)."
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleScan() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    private func scheduleScan() {
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            // screencapture writes a hidden temp file first, then renames it and adds metadata.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.scan()
        }
    }

    private func scan() {
        guard let found = candidates() else { return }

        let fresh = found
            .filter { !seenPaths.contains($0.url.path) && isScreenshot($0.url) }
            .sorted { $0.date < $1.date }

        for item in fresh {
            seenPaths.insert(item.url.path)
            items.removeAll { $0.id == item.id }
            items.insert(item, at: 0)
            loadThumbnail(item)
        }

        let present = Set(found.map(\.url.path))
        // Those saved from the clipboard live in another folder, and go by their own timer.
        items = Array(items.filter { $0.isFromClipboard || present.contains($0.url.path) }.prefix(maxItems))

        if let newest = fresh.last, Date().timeIntervalSince(newest.date) < 60 {
            captured.send(newest)
        }
    }

    private func candidates() -> [ScreenshotItem]? {
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: folderURL, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
            )
            errorMessage = nil
            return urls.compactMap { url in
                guard allowedExtensions.contains(url.pathExtension.lowercased()) else { return nil }
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                return ScreenshotItem(url: url, date: date ?? .distantPast)
            }
        } catch {
            errorMessage = "Cutout cannot read \(folderURL.lastPathComponent). Allow access in System Settings, Privacy & Security, Files and Folders."
            return nil
        }
    }

    private func isScreenshot(_ url: URL) -> Bool {
        // macOS tags its own captures with this attribute, whatever language the file name is in.
        if getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0 {
            return true
        }
        let name = url.lastPathComponent
        return ["Screenshot", "Screen Shot", "Screen Recording", "CleanShot"].contains { name.hasPrefix($0) }
    }

    /// Announces an image from the Testing page without adding it to the list.
    func announceTest(_ item: ScreenshotItem) {
        loadThumbnail(item)
        captured.send(item)
    }

    private func loadThumbnail(_ item: ScreenshotItem) {
        let request = QLThumbnailGenerator.Request(
            fileAt: item.url, size: CGSize(width: 140, height: 90), scale: 2, representationTypes: .thumbnail
        )
        Task { [weak self] in
            guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
            self?.thumbnails[item.id] = result.nsImage
        }
    }

    // MARK: - Screenshots copied to the clipboard

    /// Cutout's own folder, so that clearing it out can never touch anyone's files.
    nonisolated static let savedFolder = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Cutout", isDirectory: true)
        .appendingPathComponent("Clipboard Screenshots", isDirectory: true)

    private func watchPasteboard() {
        guard pasteboardTimer == nil else { return }
        // Whatever is on the pasteboard now was copied before Cutout looked.
        lastChangeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPasteboard() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        pasteboardTimer = timer
    }

    private func pollPasteboard() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        guard settings.saveClipboardScreenshots, pasteboard.changeCount != OwnPasteboardWrite.changeCount,
              // macOS puts a screenshot on the pasteboard as a single PNG and nothing else. Images
              // copied from a web page or a document come with other forms or a link.
              let pasteboardItems = pasteboard.pasteboardItems, pasteboardItems.count == 1,
              pasteboardItems[0].types == [.png],
              let data = pasteboardItems[0].data(forType: .png),
              NSBitmapImageRep(data: data) != nil, data.count <= 60_000_000 else { return }

        let date = Date()
        let url = Self.savedFolder.appendingPathComponent(Self.fileName(for: date))
        Task { [weak self] in
            let saved = await Task.detached(priority: .utility) { () -> Bool in
                do {
                    try FileManager.default.createDirectory(at: Self.savedFolder, withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                    return true
                } catch {
                    return false
                }
            }.value
            guard saved, let self else { return }
            var item = ScreenshotItem(url: url, date: date)
            item.isFromClipboard = true
            self.items.insert(item, at: 0)
            self.items = Array(self.items.prefix(self.maxItems))
            self.loadThumbnail(item)
            self.captured.send(item)
            self.scheduleExpiry()
        }
    }

    private static func fileName(for date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Clipboard Screenshot \(format.string(from: date)).png"
    }

    private func savedScreenshots() -> [ScreenshotItem] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: Self.savedFolder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        return urls.filter { $0.pathExtension == "png" }.map { url in
            var item = ScreenshotItem(url: url, date: Self.created(url))
            item.isFromClipboard = true
            return item
        }
        .sorted { $0.date > $1.date }
    }

    private static func created(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
    }

    /// Deletes what has been kept for long enough, and sets a timer for the next one.
    private func removeExpired() {
        let minutes = settings.clipboardScreenshotMinutes
        if minutes > 0 {
            let limit = Date().addingTimeInterval(-Double(minutes) * 60)
            for item in savedScreenshots() where item.date <= limit {
                try? FileManager.default.removeItem(at: item.url)
                items.removeAll { $0.id == item.id }
                thumbnails[item.id] = nil
            }
        }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        let minutes = settings.clipboardScreenshotMinutes
        guard minutes > 0, let oldest = savedScreenshots().last else { return }
        let wait = max(oldest.date.addingTimeInterval(Double(minutes) * 60).timeIntervalSinceNow, 1) + 0.5
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.removeExpired()
        }
    }

    // MARK: - Actions

    func copy(_ item: ScreenshotItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([item.url as NSURL])
    }

    func open(_ item: ScreenshotItem) {
        NSWorkspace.shared.open(item.url)
    }

    func reveal(_ item: ScreenshotItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// Removes the entry from the island. The file stays on disk, unless Cutout saved it.
    func dismiss(_ item: ScreenshotItem) {
        if item.isFromClipboard { try? FileManager.default.removeItem(at: item.url) }
        items.removeAll { $0.id == item.id }
        thumbnails[item.id] = nil
    }
}
