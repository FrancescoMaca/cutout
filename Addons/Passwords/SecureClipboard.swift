import AppKit

/// Copies secrets so that clipboard managers (Cutout's own included) skip them, so they stay
/// off Universal Clipboard, and so they're removed again shortly afterwards.
final class SecureClipboard {
    static let shared = SecureClipboard()

    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// How long a copied secret stays on the clipboard.
    var lifetime: TimeInterval = 30

    private var ownedChange: Int?
    private var clearTask: Task<Void, Never>?

    private init() {}

    func copy(_ secret: String) {
        guard !secret.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setString(secret, forType: .string)
        item.setString("", forType: Self.concealed)
        item.setString("", forType: Self.transient)
        pasteboard.writeObjects([item])
        ownedChange = pasteboard.changeCount

        clearTask?.cancel()
        let delay = lifetime
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.clearIfOurs()
        }
    }

    /// Marks text the system just copied from a vault field, such as with ⌘C.
    func protectCurrentContents() {
        guard NSPasteboard.general.changeCount != ownedChange,
              let text = NSPasteboard.general.string(forType: .string) else { return }
        copy(text)
    }

    /// Empties the clipboard, but only if it still holds what Cutout put there.
    func clearIfOurs() {
        clearTask?.cancel()
        clearTask = nil
        guard let owned = ownedChange else { return }
        ownedChange = nil
        if NSPasteboard.general.changeCount == owned {
            NSPasteboard.general.clearContents()
        }
    }
}
