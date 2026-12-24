import AppKit
import SwiftUI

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
    var textColor: NSColor = .labelColor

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
        textView.textColor = textColor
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
        textView.textColor = textColor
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
