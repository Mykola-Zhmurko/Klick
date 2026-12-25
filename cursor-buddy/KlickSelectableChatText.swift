import AppKit
import SwiftUI

struct KlickSelectableChatText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let textColor: NSColor
    let lineSpacing: CGFloat
    let onSelectionChange: (String) -> Void
    let onQuoteSelection: (String) -> Void

    static let containerHeight: CGFloat = 10_000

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
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(size: NSSize(width: 1, height: Self.containerHeight))
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        let view = KlickChatTextView(frame: .zero, textContainer: textContainer)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.font = font
        view.textColor = textColor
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
        // boundingRect returns zero height with CGFloat.greatestFiniteMagnitude as the height bound.
        let measureHeight = Self.containerHeight
        let natural = attributed.size()
        let naturalWidth: CGFloat = natural.width.isFinite && natural.width > 0 ? ceil(natural.width) + 1 : proposedWidth
        let width = max(1, min(proposedWidth, naturalWidth))
        let wrapped = attributed.boundingRect(
            with: NSSize(width: width, height: measureHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let fallbackHeight = ceil(font.ascender - font.descender + font.leading + lineSpacing)
        let measuredHeight = wrapped.height.isFinite && wrapped.height > 0 ? ceil(wrapped.height) : fallbackHeight
        return CGSize(width: width, height: measuredHeight + 3)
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
        if let container = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: container)
        }
        textView.needsDisplay = true
        textView.typingAttributes = attributes

        coordinator.appliedText = text
        coordinator.appliedFont = font
        coordinator.appliedColor = textColor
        coordinator.appliedLineSpacing = lineSpacing
        textView.updateReplyButton()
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
            if selected != lastReportedSelection {
                lastReportedSelection = selected
                let callback = parent.onSelectionChange
                Task { @MainActor in
                    callback(selected)
                }
            }
            (textView as? KlickChatTextView)?.updateReplyButton()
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

    private let replyButton = NSButton(frame: .zero)

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configureReplyButton()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureReplyButton()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let container = textContainer, newSize.width > 0 {
            container.size = NSSize(width: newSize.width, height: max(newSize.height, 10_000))
        }
        updateReplyButton()
    }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

    func updateReplyButton() {
        configureReplyButton()
        let range = selectedRange()
        let nsString = string as NSString
        guard range.length > 0,
              !string.isEmpty,
              range.location >= 0,
              range.location + range.length <= nsString.length,
              bounds.width > 0,
              bounds.height > 0,
              let window else {
            replyButton.isHidden = true
            return
        }

        let screenRect = firstRect(forCharacterRange: range, actualRange: nil)
        guard screenRect != .zero else {
            replyButton.isHidden = true
            return
        }

        let windowRect = window.convertFromScreen(screenRect)
        let selectionRect = convert(windowRect, from: nil)

        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let titleWidth = ("Reply" as NSString).size(withAttributes: [.font: font]).width
        let pillWidth = ceil(titleWidth) + 12 + 4 + 16
        let pillHeight: CGFloat = 24
        let edgeInset: CGFloat = 2

        var y = selectionRect.maxY + 4
        if y + pillHeight > bounds.height - edgeInset {
            y = max(selectionRect.minY - pillHeight - 4, edgeInset)
        }
        let maxX = max(edgeInset, bounds.width - pillWidth - edgeInset)
        let x = min(max(selectionRect.minX, edgeInset), maxX)

        replyButton.frame = NSRect(x: floor(x), y: floor(y), width: pillWidth, height: pillHeight)
        replyButton.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        replyButton.isHidden = false
    }

    private func configureReplyButton() {
        guard replyButton.superview == nil else { return }
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        replyButton.title = "Reply"
        replyButton.attributedTitle = NSAttributedString(
            string: "Reply",
            attributes: [
                .font: font,
                .foregroundColor: NSColor.white
            ]
        )
        if let symbol = NSImage(systemSymbolName: "arrowshape.turn.up.left", accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            replyButton.image = symbol.withSymbolConfiguration(config) ?? symbol
        }
        replyButton.imagePosition = .imageLeading
        replyButton.imageHugsTitle = true
        replyButton.font = font
        replyButton.contentTintColor = .white
        replyButton.alignment = .center
        replyButton.isBordered = false
        replyButton.focusRingType = .none
        replyButton.wantsLayer = true
        replyButton.layer?.cornerRadius = 11
        replyButton.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        replyButton.layer?.masksToBounds = false
        replyButton.layer?.shadowColor = NSColor.black.cgColor
        replyButton.layer?.shadowOpacity = 0.18
        replyButton.layer?.shadowRadius = 4
        replyButton.layer?.shadowOffset = CGSize(width: 0, height: -1)
        replyButton.toolTip = "Reply with the selected text"
        replyButton.setAccessibilityLabel("Reply with the selected text")
        replyButton.target = self
        replyButton.action = #selector(replyButtonClicked)
        replyButton.isHidden = true
        addSubview(replyButton)
    }

    @objc private func replyButtonClicked() {
        let selected = selectedTextForQuote()
        onQuoteSelection?(selected)
        replyButton.isHidden = true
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
