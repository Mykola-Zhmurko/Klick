import AppKit
import SwiftUI

struct KlickSelectableChatText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let textColor: NSColor
    let lineSpacing: CGFloat
    let onSelectionChange: (String) -> Void
    let onQuoteSelection: (String) -> Void

    static var selectionAttributes: [NSAttributedString.Key: Any] {
        [
            .backgroundColor: KlickSelectionHighlight.color,
            .foregroundColor: NSColor.white
        ]
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> KlickChatTextView {
        let view = KlickChatTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isAutomaticLinkDetectionEnabled = false
        view.usesFindBar = false
        view.selectedTextAttributes = Self.selectionAttributes
        view.delegate = context.coordinator
        view.onQuoteSelection = { [weak coordinator = context.coordinator] selectedText in
            coordinator?.quoteSelection(selectedText)
        }
        applyTextIfNeeded(to: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: KlickChatTextView, context: Context) {
        context.coordinator.parent = self
        nsView.onQuoteSelection = { [weak coordinator = context.coordinator] selectedText in
            coordinator?.quoteSelection(selectedText)
        }
        applyTextIfNeeded(to: nsView, coordinator: context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: KlickChatTextView, context: Context) -> CGSize? {
        guard let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 else {
            return nil
        }
        let attributed = NSAttributedString(string: text, attributes: messageAttributes())
        let natural = attributed.boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let width = min(proposedWidth, ceil(natural.width) + 1)
        let wrapped = attributed.boundingRect(
            with: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let height = ceil(wrapped.height) + 3
        return CGSize(width: width, height: height)
    }

    private func applyTextIfNeeded(to textView: KlickChatTextView, coordinator: Coordinator) {
        let needsUpdate = coordinator.appliedText != text
            || coordinator.appliedFont != font
            || coordinator.appliedColor != textColor
            || coordinator.appliedLineSpacing != lineSpacing
        guard needsUpdate else { return }

        let attributes = messageAttributes()
        let attributed = NSAttributedString(string: text, attributes: attributes)
        textView.textStorage?.setAttributedString(attributed)
        textView.typingAttributes = attributes

        coordinator.appliedText = text
        coordinator.appliedFont = font
        coordinator.appliedColor = textColor
        coordinator.appliedLineSpacing = lineSpacing
    }

    private func messageAttributes() -> [NSAttributedString.Key: Any] {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.lineBreakMode = .byWordWrapping
        return [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle
        ]
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: KlickSelectableChatText
        var appliedText: String?
        var appliedFont: NSFont?
        var appliedColor: NSColor?
        var appliedLineSpacing: CGFloat?
        private var lastReportedSelection = ""

        init(parent: KlickSelectableChatText) {
            self.parent = parent
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let selected: String
            let range = textView.selectedRange()
            let nsString = textView.string as NSString
            if range.length > 0,
               range.location >= 0,
               range.location + range.length <= nsString.length {
                selected = nsString.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                selected = ""
            }
            guard selected != lastReportedSelection else { return }
            lastReportedSelection = selected
            let callback = parent.onSelectionChange
            Task { @MainActor in
                callback(selected)
            }
        }

        func quoteSelection(_ explicitText: String? = nil) {
            let candidate = (explicitText ?? lastReportedSelection).trimmingCharacters(in: .whitespacesAndNewlines)
            let quoted = candidate.isEmpty ? parent.text : candidate
            parent.onQuoteSelection(quoted)
        }

        func resetReportedSelection() {
            lastReportedSelection = ""
        }
    }
}

final class KlickChatTextView: NSTextView {
    var onQuoteSelection: ((String) -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard selectedRange().length > 0 else { return menu }
        let resolvedMenu = menu ?? NSMenu()
        let quoteItem = NSMenuItem(
            title: "Quote in new request",
            action: #selector(quoteSelectionFromContextMenu(_:)),
            keyEquivalent: ""
        )
        quoteItem.target = self
        resolvedMenu.insertItem(quoteItem, at: 0)
        resolvedMenu.insertItem(.separator(), at: 1)
        return resolvedMenu
    }

    func selectedTextForQuote() -> String {
        let nsString = string as NSString
        let range = selectedRange()
        guard range.length > 0,
              range.location >= 0,
              range.location + range.length <= nsString.length else {
            return string
        }
        let selected = nsString.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        return selected.isEmpty ? string : selected
    }

    @objc private func quoteSelectionFromContextMenu(_ sender: Any?) {
        onQuoteSelection?(selectedTextForQuote())
    }
}

extension OpenClickyResponseCaptionFont {
    func nsFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if let fontName, let named = NSFont(name: fontName, size: size) {
            if weight.rawValue >= NSFont.Weight.semibold.rawValue {
                return NSFontManager.shared.convert(named, toHaveTrait: .boldFontMask)
            }
            return named
        }
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let design: NSFontDescriptor.SystemDesign
        switch self {
        case .systemSerif:
            design = .serif
        case .systemMonospaced:
            design = .monospaced
        default:
            design = .rounded
        }
        if let descriptor = base.fontDescriptor.withDesign(design),
           let designed = NSFont(descriptor: descriptor, size: size) {
            return designed
        }
        return base
    }
}
