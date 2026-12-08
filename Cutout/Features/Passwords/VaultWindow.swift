import AppKit
import SwiftUI
import Combine

/// The password window. Cutout has no Edit menu, so it handles the editing shortcuts itself.
final class VaultWindow: NSWindow {
    /// Called on typing, clicking and scrolling, which holds off auto-lock.
    var onUse: () -> Void = {}

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel:
            onUse()
        default:
            break
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }

        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }

        if flags == [.command, .shift], key == "z" {
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
        }
        guard flags == .command else { return false }
        switch key {
        case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
        case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
        case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        case "z": return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
        case "w":
            performClose(nil)
            return true
        default: return false
        }
    }
}

/// A text view for private text. What it copies is hidden from clipboard managers, and nothing
/// sends its contents to spelling, lookup, writing or other system services.
final class SecureTextView: NSTextView {
    override func copy(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        super.copy(sender)
        SecureClipboard.shared.protectCurrentContents()
    }

    override func cut(_ sender: Any?) {
        guard isEditable, selectedRange().length > 0 else { return }
        super.cut(sender)
        SecureClipboard.shared.protectCurrentContents()
    }

    /// Only editing commands: no Look Up, Search, Translate, Share or Services.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if isEditable {
            menu.addItem(withTitle: "Cut", action: #selector(cut(_:)), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
        if isEditable {
            menu.addItem(withTitle: "Paste", action: #selector(paste(_:)), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Select All", action: #selector(selectAll(_:)), keyEquivalent: "")
        menu.allowsContextMenuPlugIns = false
        return menu
    }

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?,
                                 returnType: NSPasteboard.PasteboardType?) -> Any? {
        nil
    }

    override func quickLook(with event: NSEvent) {}

    override func becomeFirstResponder() -> Bool {
        turnOffTextServices()
        return super.becomeFirstResponder()
    }

    func turnOffTextServices() {
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        smartInsertDeleteEnabled = false
        inlinePredictionType = .no
        if #available(macOS 15.0, *) {
            writingToolsBehavior = .none
        }
    }
}

/// Private notes, in a plain text view with the system's text services turned off.
struct SecureNoteView: NSViewRepresentable {
    @Binding var text: String
    var isEditable = true

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let textView = SecureTextView(frame: .zero)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 4, height: 7)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.turnOffTextServices()
        textView.string = text
        textView.delegate = context.coordinator
        textView.setAccessibilityLabel("Notes")

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable
        if textView.string != text { textView.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}

@MainActor
final class VaultWindowController: NSObject, NSWindowDelegate {
    private let manager: VaultManager
    private let settings: SettingsManager
    private var window: VaultWindow?
    private var lockWatcher: AnyCancellable?

    private static let browserSize = NSSize(width: 760, height: 540)
    private static let browserFrameName = "CutoutVaultWindow"

    private lazy var fieldEditor: SecureTextView = {
        let editor = SecureTextView(frame: .zero)
        editor.isFieldEditor = true
        editor.turnOffTextServices()
        return editor
    }()

    init(manager: VaultManager, settings: SettingsManager) {
        self.manager = manager
        self.settings = settings
        super.init()
        lockWatcher = manager.$phase
            .removeDuplicates()
            .dropFirst()
            .filter { $0 != .unlocked }
            .sink { [weak self] _ in self?.forgetTypedText() }
    }

    /// Text editors keep what was last typed and its undo history, so empty them on locking.
    private func forgetTypedText() {
        guard let window else { return }
        window.makeFirstResponder(nil)
        fieldEditor.string = ""
        fieldEditor.undoManager?.removeAllActions()
        window.undoManager?.removeAllActions()
    }

    func show() {
        manager.refresh()
        manager.noteActivity()
        if window == nil {
            window = makeWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> VaultWindow {
        let window = VaultWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                 backing: .buffered, defer: false)
        window.title = "Passwords"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        // Asks screen capture to leave the window out. Newer capture tools can ignore this.
        window.sharingType = .none
        window.delegate = self
        window.contentMinSize = NSSize(width: 660, height: 480)
        window.onUse = { [weak manager] in manager?.noteActivity() }

        let content = NSHostingController(rootView: VaultRootView(manager: manager, settings: settings))
        content.sizingOptions = []
        window.contentViewController = content
        window.setContentSize(Self.browserSize)
        window.center()
        window.setFrameUsingName(Self.browserFrameName)
        window.setFrameAutosaveName(Self.browserFrameName)
        return window
    }

    /// Ordinary text fields edit through our text view. Password fields keep the system's own,
    /// which already blocks copying and turns on secure keyboard input.
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        if client is NSSecureTextField { return nil }
        return fieldEditor
    }

    /// Closing abandons anything under way. The window is kept, so what was typed has to be cleared.
    func windowWillClose(_ notification: Notification) {
        manager.cancelKeyRequest()
        forgetTypedText()
    }
}
