import AppKit
import SwiftUI
import OCCore
import UniformTypeIdentifiers

struct KlickAgentLiveActivity: Equatable {
    var isActive = false
    var runningCount = 0
    var primaryTitle: String?
    var detail: String?
    var phaseLabel: String?

    var headline: String {
        if runningCount > 1 { return "\(runningCount) agents working" }
        let title = primaryTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        return isActive ? "Agent working" : ""
    }

    var subtitle: String {
        let phase = phaseLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !phase.isEmpty {
            return phase
        }
        return runningCount > 1 ? "\(runningCount) agents active" : "Agent active"
    }
}

struct KlickNotchContextAction: Equatable, Identifiable {
    var id: String { title }
    var title: String
    var systemImage: String
    var prompt: String
}

struct KlickNotchContextSuggestion: Equatable {
    enum Source: Equatable {
        case app
        case selection
    }

    var source: Source
    var title: String
    var subtitle: String
    var appIcon: NSImage?
    var appName: String
    var actions: [KlickNotchContextAction]
    var primaryPrompt: String

    static func == (lhs: KlickNotchContextSuggestion, rhs: KlickNotchContextSuggestion) -> Bool {
        lhs.source == rhs.source
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.appName == rhs.appName
            && lhs.actions == rhs.actions
            && lhs.primaryPrompt == rhs.primaryPrompt
    }
}

/// Makes OpenClicky able to receive keystrokes: a hidden or inactive app
/// leaves its windows visible but dead to keyboard input.
@MainActor
enum KlickInputActivation {
    static func restore() {
        KlickInputFocusReturn.rememberForeignFrontmostApp()
        let wasHidden = NSApp.isHidden
        if wasHidden {
            NSApp.unhide(nil)
        }
        KlickSelfActivation.activateFromInside("restore_input_activation")
        print("[OpenClicky][Input] restored activation (hidden: \(wasHidden))")
    }
}

enum KlickInputFocusReturn {
    struct PendingApp {
        let bundleIdentifier: String
        let name: String
        let pid: pid_t
    }

    struct ContextApp {
        let bundleIdentifier: String?
        let name: String?
        let pid: pid_t?
    }

    private(set) static var pendingApp: PendingApp?
    /// The app that was frontmost before Klick took focus; survives `clear()`.
    private(set) static var returnApp: PendingApp?

    /// While the guided tour runs Klick keeps the focus: a tour step that closes
    /// its own notch or window must not hand the user over to another app.
    private static var isKlickTourRunning: Bool {
        CompanionAppDelegate.shared?.isKlickTourActive == true
    }

    /// Forgets every remembered return target when the guided tour starts or ends,
    /// so an app visited during the tour never pulls focus back.
    static func resetForKlickTour() {
        pendingApp = nil
        returnApp = nil
    }

    /// Called right before Klick activates itself only to take input. Only a
    /// foreign frontmost app is remembered; when Klick is already front (the
    /// submit path calls restore() again) the remembered app stays.
    static func rememberForeignFrontmostApp() {
        guard !isKlickTourRunning else { return }
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundleIdentifier = front.bundleIdentifier,
              bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        let remembered = PendingApp(
            bundleIdentifier: bundleIdentifier,
            name: front.localizedName ?? bundleIdentifier,
            pid: front.processIdentifier
        )
        pendingApp = remembered
        returnApp = remembered
    }

    /// Notes that a foreign app is now frontmost.
    static func noteForeignAppActive(bundleIdentifier: String, name: String, pid: pid_t) {
        guard bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        guard !isKlickTourRunning else { return }
        pendingApp = nil
        returnApp = PendingApp(
            bundleIdentifier: bundleIdentifier,
            name: name,
            pid: pid
        )
    }

    /// The user opened Klick's own window; commands now target Klick itself.
    static func clear() {
        pendingApp = nil
    }

    /// App the current turn belongs to: a foreign frontmost app wins; while
    /// Klick is front only because its input UI took focus, the remembered
    /// foreign app is used.
    static var contextApp: ContextApp {
        let front = NSWorkspace.shared.frontmostApplication
        let ownBundleIdentifier = Bundle.main.bundleIdentifier
        if let front, let frontBundleIdentifier = front.bundleIdentifier,
           frontBundleIdentifier != ownBundleIdentifier {
            return ContextApp(
                bundleIdentifier: frontBundleIdentifier,
                name: front.localizedName,
                pid: front.processIdentifier
            )
        }
        if let pending = pendingApp,
           let app = NSRunningApplication(processIdentifier: pending.pid) {
            return ContextApp(
                bundleIdentifier: pending.bundleIdentifier,
                name: app.localizedName ?? pending.name,
                pid: pending.pid
            )
        }
        return ContextApp(
            bundleIdentifier: front?.bundleIdentifier,
            name: front?.localizedName,
            pid: front?.processIdentifier
        )
    }

    /// Gives focus back to the remembered app when Klick is front only for input.
    static func restorePreviousAppIfNeeded() {
        guard !isKlickTourRunning else { return }
        guard let target = pendingApp ?? returnApp else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.bundleIdentifier != Bundle.main.bundleIdentifier {
            pendingApp = nil
            return
        }
        guard let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated else {
            pendingApp = nil
            if returnApp?.pid == target.pid {
                returnApp = nil
            }
            return
        }
        app.activate(options: [.activateIgnoringOtherApps])
        returnApp = nil
        print("[OpenClicky][Input] returned focus to previous app (\(target.name))")
        KlickMessageLogStore.shared.append(
            lane: "input",
            direction: "internal",
            event: "input.focus_returned_to_previous_app",
            fields: [
                "appName": target.name,
                "bundleIdentifier": target.bundleIdentifier,
                "pid": Int(target.pid)
            ]
        )
    }
}

#if canImport(DynamicNotchKit)
import DynamicNotchKit
import Combine

private enum KlickNotchInputMethod: String {
    case agent
    case screen
    case skills

    var placeholder: String {
        switch self {
        case .agent: return "Describe the agent task…"
        case .screen: return "What should Klick check on screen?"
        case .skills: return "What workflow needs a skill?"
        }
    }
}

@MainActor
private final class KlickDynamicNotchKitModel: ObservableObject {
    enum Mode {
        case collapsed
        case voice(KlickNotchVoicePhase)
    }

    @Published var mode: Mode = .collapsed {
        didSet {
            let wasDoingSomething = Self.isDoingSomething(mode: oldValue, hasRunningAgentWork: hasRunningAgentWork)
            if isDoingSomething {
                cancelIdleCollapseTimer()
            } else if wasDoingSomething {
                noteNotchActivity(reason: "mode_idle")
            }
        }
    }
    @Published var foregroundAppIcon: NSImage?
    @Published var foregroundAppName = "Current app"
    @Published var agentLiveActivity = KlickAgentLiveActivity() {
        didSet {
            let wasDoingSomething = Self.isDoingSomething(mode: mode, hasRunningAgentWork: oldValue.isActive)
            if isDoingSomething {
                cancelIdleCollapseTimer()
            } else if wasDoingSomething {
                noteNotchActivity(reason: "agent_idle")
            }
        }
    }
    var hasRunningAgentWork: Bool { agentLiveActivity.isActive }
    var isDoingSomething: Bool {
        Self.isDoingSomething(mode: mode, hasRunningAgentWork: hasRunningAgentWork)
    }

    private static func isDoingSomething(mode: Mode, hasRunningAgentWork: Bool) -> Bool {
        switch mode {
        case .collapsed:
            return hasRunningAgentWork
        case .voice(let phase):
            return phase != .idle
        }
    }
    var activityAccentColor: NSColor {
        switch mode {
        case .collapsed:
            return hasRunningAgentWork ? .systemIndigo : accentColor
        case .voice(let phase):
            switch phase {
            case .idle: return accentColor
            case .listening: return .systemCyan
            case .processing: return .systemPurple
            case .responding: return .systemOrange
            }
        }
    }
    var compactActivityTitle: String? {
        switch mode {
        case .collapsed:
            guard hasRunningAgentWork else { return nil }
            let headline = agentLiveActivity.headline.trimmingCharacters(in: .whitespacesAndNewlines)
            return headline.isEmpty ? "Working" : headline
        case .voice(let phase):
            switch phase {
            case .idle: return nil
            case .listening: return "Listening"
            case .processing: return "Thinking"
            case .responding: return "Speaking"
            }
        }
    }
    @Published var accentColor = NSColor(calibratedRed: 0.20, green: 0.50, blue: 1.00, alpha: 1.0)
    @Published var theme: ClickyTheme = .current
    @Published var audioPowerLevel: CGFloat = 0
    var openMainPanel: () -> Void = {}
    var openNotch: () -> Void = {}
    var closeNotch: () -> Void = {}

    // Notch text-input surface (shift+shift "Ask Clicky" prompt). The input row
    // lives inside the expanded notch view; these drive its draft state.
    @Published var draftText: String = "" {
        didSet {
            if draftText != oldValue {
                noteNotchActivity(reason: "draft_text")
            }
        }
    }
    @Published var draftAttachments: [URL] = [] {
        didSet {
            if draftAttachments != oldValue {
                noteNotchActivity(reason: "draft_attachments")
            }
        }
    }
    @Published var isDropTargeted = false {
        didSet {
            guard isDropTargeted != oldValue else { return }
            noteNotchActivity(reason: isDropTargeted ? "drop_targeted" : "drop_ended")
        }
    }
    @Published var isInputFocused = false {
        didSet {
            if isInputFocused, !oldValue {
                noteNotchActivity(reason: "input_focus")
            }
        }
    }
    @Published var isNotchHovered = false {
        didSet {
            if isNotchHovered, !oldValue {
                noteNotchActivity(reason: "hover")
            }
        }
    }
    @Published var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            if isExpanded {
                noteNotchActivity(reason: "expanded")
            } else {
                cancelIdleCollapseTimer()
            }
        }
    }
    /// Holds the expanded notch open while the guided tour points at its controls.
    var keepsInputOpenForTour = false {
        didSet {
            guard keepsInputOpenForTour != oldValue else { return }
            if keepsInputOpenForTour {
                cancelIdleCollapseTimer()
            } else {
                noteNotchActivity(reason: "tour_ended")
            }
        }
    }
    @Published var contextSuggestion: KlickNotchContextSuggestion? {
        didSet {
            if contextSuggestion != nil {
                cancelIdleCollapseTimer()
            } else if oldValue != nil {
                noteNotchActivity(reason: "context_suggestion_cleared")
            }
        }
    }
    @Published var selectedInputMethod: KlickNotchInputMethod?
    var hidesWhenClosed = false
    var onHiddenWhenClosed: (() -> Void)?
    /// Bumped to ask the expanded input row to take keyboard focus.
    @Published var inputFocusRequest = 0 {
        didSet {
            if inputFocusRequest != oldValue {
                noteNotchActivity(reason: "focus_request")
            }
        }
    }
    /// nil means no caller wired a submit handler; the input row reports
    /// that instead of silently dropping the prompt.
    var submitText: ((String) -> Void)?
    /// Activates OpenClicky, keys the notch panel, then focuses the field.
    /// Set by the bridge; used for every explicit interaction with the input.
    var focusInput: () -> Void = {}
    /// One-line status (blocked input, voice errors) shown in the notch.
    @Published var inlineMessage: String? {
        didSet {
            if inlineMessage != nil {
                cancelIdleCollapseTimer()
            } else if oldValue != nil {
                noteNotchActivity(reason: "inline_message_cleared")
            }
        }
    }
    private var inlineMessageClearTask: Task<Void, Never>?

    private static let notchIdleCollapseNanoseconds: UInt64 = 6_000_000_000
    private var idleCollapseTask: Task<Void, Never>?
    private var lastActivityAt: Date = .distantPast
    private var idleCollapseGeneration: UInt64 = 0
    /// Size of the visible expanded notch content in points, measured by the expanded view.
    var expandedContentSize: CGSize = .zero

    private var canAutoCollapseNotch: Bool {
        isExpanded
            && !keepsInputOpenForTour
            && !isDoingSomething
            && contextSuggestion == nil
            && inlineMessage == nil
            && !hasDraftContent
            && !isDropTargeted
    }

    private func cancelIdleCollapseTimer() {
        idleCollapseTask?.cancel()
        idleCollapseTask = nil
    }

    func noteNotchActivity(reason: String) {
        cancelIdleCollapseTimer()
        let activityTime = Date()
        lastActivityAt = activityTime
        idleCollapseGeneration &+= 1
        let generation = idleCollapseGeneration
        guard canAutoCollapseNotch else { return }
        idleCollapseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.notchIdleCollapseNanoseconds)
            guard !Task.isCancelled, let self else { return }
            guard self.idleCollapseGeneration == generation,
                  self.lastActivityAt == activityTime,
                  self.canAutoCollapseNotch else {
                return
            }
            self.idleCollapseTask = nil
            print("[OpenClicky][Notch] idle auto-collapse after 6s (reason: \(reason))")
            self.isInputFocused = false
            self.closeNotch()
        }
    }

    var hasDraftContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    var inputPlaceholder: String {
        selectedInputMethod?.placeholder ?? "Ask Klick…"
    }

    func showInlineMessage(_ message: String) {
        inlineMessage = message
        inlineMessageClearTask?.cancel()
        inlineMessageClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.inlineMessage = nil
        }
    }

    func toggleInputMethod(_ method: KlickNotchInputMethod) {
        selectedInputMethod = selectedInputMethod == method ? nil : method
        isInputFocused = true
        focusInput()
    }

    func promptForSelectedInputMethod(_ instruction: String) -> String {
        switch selectedInputMethod {
        case .agent:
            return """
            Start a Klick background agent for the following instruction. Use the current screen as context when relevant.

            User instruction: \(instruction)
            """
        case .screen:
            return """
            Use Klick's current screen context to answer the following instruction. Inspect what is visibly present and do not infer unseen UI.

            User instruction: \(instruction)
            """
        case .skills:
            return """
            \(skillQuickPrompt())

            User instruction: \(instruction)
            """
        case nil:
            return instruction
        }
    }

    /// Collapse the notch only when the pointer has left it and the input is
    /// not being typed into — keeps the notch open while the user types.
    func closeNotchIfIdle() {
        guard !isNotchHovered, !isInputFocused, !isDropTargeted, !keepsInputOpenForTour else { return }
        closeNotch()
    }

    func runContextAction(_ prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let submitText else {
            print("[OpenClicky][Input] submit dropped: submitText not wired (chars: \(trimmed.count))")
            showInlineMessage("Input not connected")
            return
        }
        contextSuggestion = nil
        submitText(trimmed)
        closeNotch()
    }

    func skillQuickPrompt() -> String {
        let activeName = foregroundAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        var appNames: [String] = []
        var seen: Set<String> = []

        func append(_ name: String) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "Current app" else { return }
            let key = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            appNames.append(trimmed)
        }

        append(activeName)
        for app in KlickApplicationUsageLogStore.shared.recentApplications(limit: 4) {
            append(app.name)
        }

        guard !appNames.isEmpty else { return KlickQuickActionPrompts.skills }
        return """
        \(KlickQuickActionPrompts.skills)

        Klick recent app context: \(appNames.joined(separator: ", ")).
        Use the current screen first, then these last few apps as workflow context. Do not overfit to only the immediately previous app.
        """
    }
    

    func dismissContextSuggestion() {
        contextSuggestion = nil
        closeNotchIfIdle()
    }

    func acceptDroppedAttachmentProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let url = Self.url(from: item) else { return }
                    Task { @MainActor [weak self = self] in
                        self?.appendDraftAttachment(url)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    guard let url = Self.url(from: item) else { return }
                    Task { @MainActor [weak self = self] in
                        self?.appendDraftAttachment(url)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let url = Self.persistClipboardImage(data) else { return }
                    Task { @MainActor [weak self = self] in
                        self?.appendDraftAttachment(url)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    guard let data, let url = Self.persistClipboardImage(data) else { return }
                    Task { @MainActor [weak self = self] in
                        self?.appendDraftAttachment(url)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier) { data, _ in
                    guard let data, let url = Self.persistClipboardImage(data) else { return }
                    Task { @MainActor [weak self = self] in
                        self?.appendDraftAttachment(url)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.tiff.identifier) { data, _ in
                    guard let data, let url = Self.persistClipboardImage(data) else { return }
                    Task { @MainActor [weak self = self] in
                        self?.appendDraftAttachment(url)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    guard let url = Self.fileURL(fromTextItem: item) else { return }
                    Task { @MainActor [weak self = self] in
                        self?.appendDraftAttachment(url)
                    }
                }
            }
        }
        return accepted
    }

    func acceptPasteboardAttachments(_ pasteboard: NSPasteboard = .general) -> Bool {
        let attachments = Self.attachmentURLs(from: pasteboard)
        guard !attachments.isEmpty else { return false }
        for url in attachments {
            appendDraftAttachment(url)
        }
        return true
    }

    private func appendDraftAttachment(_ url: URL) {
        let standardized = url.standardizedFileURL
        guard !draftAttachments.contains(standardized) else { return }
        draftAttachments.append(standardized)
        isInputFocused = true
        openNotch()
    }

    func scrubDroppedFileTextFromDraft() {
        guard !draftText.isEmpty, !draftAttachments.isEmpty else { return }
        var scrubbedText = draftText
        for attachment in draftAttachments {
            for fragment in Self.promptPathFragments(for: attachment) where !fragment.isEmpty {
                scrubbedText = scrubbedText.replacingOccurrences(of: fragment, with: "")
            }
        }
        let normalized = Self.normalizedPromptAfterDroppingPathText(scrubbedText)
        if normalized != draftText {
            draftText = normalized
        }
    }

    nonisolated private static func attachmentURLs(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()

        func append(_ url: URL) {
            let standardized = url.standardizedFileURL
            let key = standardized.path
            guard !seen.contains(key) else { return }
            seen.insert(key)
            urls.append(standardized)
        }

        if let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in fileURLs where url.isFileURL {
                append(url)
            }
        }

        for item in pasteboard.pasteboardItems ?? [] {
            if let fileURLString = item.string(forType: .fileURL),
               let url = URL(string: fileURLString),
               url.isFileURL {
                append(url)
            }
            if let pathString = item.string(forType: .string), let url = fileURLFromClipboardString(pathString) {
                append(url)
            }
            if let data = item.data(forType: .png) ?? item.data(forType: .tiff),
               let url = persistClipboardImage(data) {
                append(url)
            }
        }

        return urls
    }

    nonisolated private static func fileURLFromClipboardString(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("\n") == false else { return nil }
        if let url = URL(string: trimmed), url.isFileURL {
            return url.standardizedFileURL
        }
        let expandedPath: String
        if trimmed.hasPrefix("~/") {
            expandedPath = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(String(trimmed.dropFirst(2)))
                .path
        } else {
            expandedPath = trimmed
        }
        var isDirectory: ObjCBool = false
        guard expandedPath.hasPrefix("/"), FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDirectory) else {
            return nil
        }
        return URL(fileURLWithPath: expandedPath, isDirectory: isDirectory.boolValue).standardizedFileURL
    }

    nonisolated private static func fileURL(fromTextItem item: NSSecureCoding?) -> URL? {
        if let string = item as? String {
            return fileURLFromClipboardString(string)
        }
        if let data = item as? Data,
           let string = String(data: data, encoding: .utf8) {
            return fileURLFromClipboardString(string)
        }
        if let attributed = item as? NSAttributedString {
            return fileURLFromClipboardString(attributed.string)
        }
        return nil
    }

    nonisolated private static func promptPathFragments(for url: URL) -> [String] {
        let standardized = url.standardizedFileURL
        var fragments: [String] = [standardized.path, standardized.absoluteString]
        if let decodedPath = standardized.path.removingPercentEncoding, decodedPath != standardized.path {
            fragments.append(decodedPath)
        }
        if let decodedAbsoluteString = standardized.absoluteString.removingPercentEncoding,
           decodedAbsoluteString != standardized.absoluteString {
            fragments.append(decodedAbsoluteString)
        }
        return Array(Set(fragments))
    }

    nonisolated private static func normalizedPromptAfterDroppingPathText(_ text: String) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    nonisolated private static func persistClipboardImage(_ data: Data) -> URL? {
        let directory = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenClicky/AgentMode/DroppedAttachments", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("notch-paste-\(UUID().uuidString).png", isDirectory: false)
            let pngData = pngImageData(from: data) ?? data
            try pngData.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    nonisolated private static func pngImageData(from data: Data) -> Data? {
        guard let image = NSImage(data: data),
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }

    nonisolated private static func url(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL {
            return url
        }
        if let data = item as? Data {
            return URL(dataRepresentation: data, relativeTo: nil)
        }
        if let string = item as? String {
            return URL(string: string)
        }
        return nil
    }
}

@MainActor
final class KlickDynamicNotchKitBridge {
    private enum PresentationState {
        case hidden
        case compact
        case expanded
    }

    private let model = KlickDynamicNotchKitModel()

    var notchDraftTextSnapshot: String { model.draftText }
    private var targetScreen: NSScreen?
    private var presentationState: PresentationState = .hidden
    private var presentationScreenID: CGDirectDisplayID?
    private var notchClickOutsideGlobalMonitor: Any?
    private var notchClickOutsideLocalMonitor: Any?

    var notchWindow: NSWindow? { notch.windowController?.window }
    var isNotchWindowVisible: Bool { notch.windowController?.window?.isVisible == true }
    private lazy var notch: DynamicNotch<KlickDynamicNotchKitExpandedView, KlickDynamicNotchKitCompactLeadingView, KlickDynamicNotchKitCompactTrailingView> = {
        let notch = DynamicNotch(
            // Visual highlight only on hover: omit `.hapticFeedback` (which
            // triggers an NSHapticFeedbackManager trackpad click on hover) and
            // `.keepVisible` (which blocks hide() while the pointer is over it).
            hoverBehavior: [.increaseShadow],
            style: .notch(topCornerRadius: 13, bottomCornerRadius: 20)
        ) {
            KlickDynamicNotchKitExpandedView(model: self.model)
        } compactLeading: {
            KlickDynamicNotchKitCompactLeadingView(model: self.model)
        } compactTrailing: {
            KlickDynamicNotchKitCompactTrailingView(model: self.model)
        }
        print("[OpenClicky][Hover] DynamicNotch hoverBehavior set to visual highlight only (no haptic feedback)")
        notch.transitionConfiguration.skipIntermediateHides = true
        model.focusInput = { [weak self] in
            self?.focusNotchInput(source: "click")
        }
        model.openNotch = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.model.isExpanded = true
                guard let screen = self.currentTargetScreen() else { return }
                Task { await self.expandNotch(on: screen) }
            }
        }
        model.closeNotch = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.model.keepsInputOpenForTour = false
                self.model.isExpanded = false
                if self.model.hidesWhenClosed, !self.model.isDoingSomething {
                    Task {
                        await self.hideNotchIfNeeded()
                        self.model.onHiddenWhenClosed?()
                    }
                } else if let screen = self.currentTargetScreen() {
                    Task { await self.compactNotch(on: screen) }
                }
                KlickInputFocusReturn.restorePreviousAppIfNeeded()
            }
        }
        return notch
    }()

    private func currentTargetScreen() -> NSScreen? {
        targetScreen
            ?? notch.windowController?.window?.screen
            ?? NSScreen.openClickyActiveInteractionScreen()
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    /// The notch panel is a non-activating panel ordered front without
    /// activation, so keystrokes go to the app behind it until OpenClicky is
    /// active and the panel is key. Only call this for explicit interaction
    /// (click, shortcut, menu) — never for hover.
    func focusNotchInput(source: String) {
        print("[OpenClicky][Input] focus requested (source: \(source))")
        KlickInputActivation.restore()
        keyNotchWindowAndFocusField()
    }

    private func keyNotchWindowAndFocusField() {
        notch.windowController?.window?.makeKeyAndOrderFront(nil)
        model.inputFocusRequest &+= 1
    }

    /// Shows a one-line status in the expanded notch without taking focus.
    func showInlineMessage(_ message: String) {
        model.showInlineMessage(message)
    }

    /// Tracks whether a bounded hide already resumed its continuation, so the
    /// late loser of the hide-vs-timeout race becomes a no-op.
    @MainActor
    private final class HideRaceState {
        private var resumed = false
        func tryResume() -> Bool {
            if resumed { return false }
            resumed = true
            return true
        }
    }

    /// DynamicNotchKit's `hide()` resumes its continuation from the close
    /// animation task, and a newer show/hide cancels that task — the
    /// continuation then never resumes ("hide() leaked its continuation") and
    /// anything awaiting it suspends forever. Race the hide against a timeout
    /// with unstructured tasks (structured concurrency would still block on
    /// the wedged child at scope exit) so the bridge's state machine always
    /// makes progress; a timed-out hide is corrected by the next expand or
    /// compact.
    private func hideNotchBounded() async {
        let notch = self.notch
        let race = HideRaceState()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Task { @MainActor in
                await notch.hide()
                if race.tryResume() { continuation.resume() }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if race.tryResume() { continuation.resume() }
            }
        }
    }

    /// The library keeps its own state (.compact/.expanded) and returns early
    /// when that state already matches, so a window that was ordered out or
    /// moved to another screen can never come back through compact()/expand().
    /// Repair that here before applying a presentation.
    private func repairPresentationIfWindowBroken(expected: PresentationState, on screen: NSScreen) async {
        guard presentationState == expected else { return }
        guard let window = notch.windowController?.window else {
            presentationState = .hidden
            presentationScreenID = nil
            return
        }
        let onExpectedScreen = window.screen?.displayID == screen.displayID
        if !window.isVisible, onExpectedScreen {
            window.alphaValue = 1
            window.orderFrontRegardless()
            return
        }
        guard !window.isVisible || !onExpectedScreen else { return }
        await hideNotchBounded()
        presentationState = .hidden
        presentationScreenID = nil
    }

    private func prepareNotchForPresentation(on screen: NSScreen) async {
        targetScreen = screen
        if let currentScreen = notch.windowController?.window?.screen,
           currentScreen.displayID != screen.displayID {
            await hideNotchBounded()
            presentationState = .hidden
            presentationScreenID = nil
        }
    }

    private func shouldApplyPresentation(_ state: PresentationState, on screen: NSScreen) -> Bool {
        presentationState != state || presentationScreenID != screen.displayID
    }

    private func installNotchClickOutsideMonitors() {
        removeNotchClickOutsideMonitors()
        notchClickOutsideGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleNotchClickOutside()
            }
        }
        notchClickOutsideLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleNotchClickOutside()
            }
            return event
        }
    }

    private func removeNotchClickOutsideMonitors() {
        if let monitor = notchClickOutsideGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            notchClickOutsideGlobalMonitor = nil
        }
        if let monitor = notchClickOutsideLocalMonitor {
            NSEvent.removeMonitor(monitor)
            notchClickOutsideLocalMonitor = nil
        }
    }

    /// DynamicNotchKit sizes its panel to half the screen while only the
    /// top-center card is visible, so "inside the notch" must be measured
    /// from the rendered card instead of the panel frame.
    private func expandedNotchCardRect() -> NSRect? {
        guard let window = notch.windowController?.window,
              let screen = window.screen ?? targetScreen,
              model.expandedContentSize.width > 0,
              model.expandedContentSize.height > 0 else { return nil }
        let notchHeight = screen.safeAreaInsets.top > 0
            ? screen.safeAreaInsets.top
            : screen.frame.maxY - screen.visibleFrame.maxY
        let horizontalInset: CGFloat = 15 + 13
        let width = model.expandedContentSize.width + horizontalInset * 2
        let height = model.expandedContentSize.height + notchHeight + 15
        return NSRect(
            x: screen.frame.midX - width / 2,
            y: screen.frame.maxY - height,
            width: width,
            height: height
        )
    }

    private func handleNotchClickOutside() {
        guard model.isExpanded else { return }
        if KlickTourOverlayWindowManager.shared.isShowing { return }
        if model.keepsInputOpenForTour { return }
        guard notch.windowController?.window?.isVisible == true else { return }
        guard let cardRect = expandedNotchCardRect() else { return }
        let clickLocation = NSEvent.mouseLocation
        if cardRect.contains(clickLocation) { return }
        model.isInputFocused = false
        print("[OpenClicky][Notch] outside click closes expanded notch")
        model.closeNotch()
    }

    private func expandNotch(on screen: NSScreen) async {
        await prepareNotchForPresentation(on: screen)
        await repairPresentationIfWindowBroken(expected: .expanded, on: screen)
        installNotchClickOutsideMonitors()
        guard shouldApplyPresentation(.expanded, on: screen) else { return }
        await notch.expand(on: screen)
        presentationState = .expanded
        presentationScreenID = screen.displayID
    }

    private func compactNotch(on screen: NSScreen) async {
        removeNotchClickOutsideMonitors()
        await prepareNotchForPresentation(on: screen)
        await repairPresentationIfWindowBroken(expected: .compact, on: screen)
        guard shouldApplyPresentation(.compact, on: screen) else { return }
        await notch.compact(on: screen)
        presentationState = .compact
        presentationScreenID = screen.displayID
    }

    func showCollapsed(
        on screen: NSScreen,
        accentColor: NSColor,
        foregroundAppIcon: NSImage?,
        foregroundAppName: String,
        hasRunningAgentWork: Bool,
        agentLiveActivity: KlickAgentLiveActivity? = nil,
        openMainPanel: @escaping () -> Void,
        submitText: ((String) -> Void)? = nil,
        opensExpanded: Bool = false
    ) {
        let liveActivity = agentLiveActivity ?? KlickAgentLiveActivity()
        model.hidesWhenClosed = false
        model.onHiddenWhenClosed = nil
        model.mode = .collapsed
        model.contextSuggestion = nil
        model.accentColor = accentColor
        model.theme = .current
        model.foregroundAppIcon = foregroundAppIcon
        model.foregroundAppName = foregroundAppName
        model.agentLiveActivity = liveActivity.isActive ? liveActivity : KlickAgentLiveActivity(isActive: hasRunningAgentWork, runningCount: hasRunningAgentWork ? 1 : 0)
        model.openMainPanel = openMainPanel
        model.submitText = submitText
        Task {
            let shouldShowExpanded = opensExpanded || model.isExpanded || model.keepsInputOpenForTour || model.isInputFocused || model.hasDraftContent || model.inlineMessage != nil
            if shouldShowExpanded {
                model.isExpanded = true
                await expandNotch(on: screen)
            } else {
                model.isExpanded = false
                await compactNotch(on: screen)
            }
        }
    }

    func showVoice(
        _ phase: KlickNotchVoicePhase,
        audioPowerLevel: CGFloat,
        on screen: NSScreen,
        accentColor: NSColor,
        foregroundAppIcon: NSImage?,
        foregroundAppName: String,
        openMainPanel: @escaping () -> Void,
        submitText: ((String) -> Void)? = nil,
        opensExpanded: Bool = false
    ) {
        model.hidesWhenClosed = false
        model.onHiddenWhenClosed = nil
        model.mode = .voice(phase)
        model.contextSuggestion = nil
        model.accentColor = accentColor
        model.theme = .current
        model.foregroundAppIcon = foregroundAppIcon
        model.foregroundAppName = foregroundAppName
        model.audioPowerLevel = audioPowerLevel
        model.openMainPanel = openMainPanel
        model.submitText = submitText
        Task {
            // Voice state can update many times while OpenClicky is thinking or
            // speaking. Preserve a user-expanded notch across those refreshes
            // instead of immediately compacting it again on the next status tick.
            let shouldShowExpanded = opensExpanded || model.isExpanded || model.keepsInputOpenForTour || model.isInputFocused || model.hasDraftContent
            model.isExpanded = shouldShowExpanded
            if shouldShowExpanded {
                await expandNotch(on: screen)
            } else {
                await compactNotch(on: screen)
            }
        }
    }

    /// Expands the notch and routes keyboard focus into the in-notch "Ask
    /// Clicky" input. Used by the shift+shift shortcut.
    func showTextInput(
        on screen: NSScreen,
        accentColor: NSColor,
        foregroundAppIcon: NSImage?,
        foregroundAppName: String,
        submitText: ((String) -> Void)?,
        openMainPanel: @escaping () -> Void = {},
        hidesWhenClosed: Bool = false,
        focusesInput: Bool = true,
        focusSource: String = "shortcut",
        keepsInputOpenForTour: Bool = false,
        onHiddenWhenClosed: (() -> Void)? = nil
    ) {
        if focusesInput {
            // Activate before presenting: windows of a hidden app stay dead.
            focusNotchInput(source: focusSource)
        }
        model.hidesWhenClosed = hidesWhenClosed
        model.onHiddenWhenClosed = hidesWhenClosed ? onHiddenWhenClosed : nil
        model.keepsInputOpenForTour = keepsInputOpenForTour
        model.contextSuggestion = nil
        model.accentColor = accentColor
        model.theme = .current
        model.foregroundAppIcon = foregroundAppIcon
        model.foregroundAppName = foregroundAppName
        model.submitText = submitText
        model.openMainPanel = openMainPanel
        model.isExpanded = true
        Task {
            await expandNotch(on: screen)
            guard focusesInput else { return }
            // Let SwiftUI lay out the expanded view before requesting focus.
            try? await Task.sleep(nanoseconds: 120_000_000)
            keyNotchWindowAndFocusField()
        }
    }

    /// Holds or releases the tour lock keeping the expanded notch open.
    func setTourKeepsInputOpen(_ keepsOpen: Bool) {
        model.keepsInputOpenForTour = keepsOpen
        if !keepsOpen {
            model.closeNotchIfIdle()
        }
    }

    func showContextSuggestion(
        _ suggestion: KlickNotchContextSuggestion,
        on screen: NSScreen,
        accentColor: NSColor,
        foregroundAppIcon: NSImage?,
        foregroundAppName: String,
        submitText: @escaping (String) -> Void
    ) {
        model.hidesWhenClosed = false
        model.mode = .collapsed
        model.contextSuggestion = nil
        model.accentColor = accentColor
        model.theme = .current
        model.foregroundAppIcon = foregroundAppIcon
        model.foregroundAppName = foregroundAppName
        model.submitText = submitText
        model.contextSuggestion = suggestion
        model.isExpanded = true
        Task { await expandNotch(on: screen) }
    }

    func updateAudioPowerLevel(_ audioPowerLevel: CGFloat) {
        model.audioPowerLevel = audioPowerLevel
    }

    func updateForegroundApp(icon: NSImage?, name: String) {
        model.foregroundAppIcon = icon
        model.foregroundAppName = name
    }

    func updateTheme(accentColor: NSColor, theme: ClickyTheme) {
        model.accentColor = accentColor
        model.theme = theme
    }

    func updateAgentLiveActivity(_ activity: KlickAgentLiveActivity) {
        model.agentLiveActivity = activity
    }

    func open(on screen: NSScreen) {
        model.isExpanded = true
        Task { await expandNotch(on: screen) }
    }

    func close(on screen: NSScreen) {
        model.isExpanded = false
        Task { await compactNotch(on: screen) }
    }

    private func hideNotchIfNeeded() async {
        removeNotchClickOutsideMonitors()
        guard presentationState != .hidden || notch.windowController?.window?.isVisible == true else { return }
        await hideNotchBounded()
        presentationState = .hidden
        presentationScreenID = nil
    }

    func hide() {
        model.contextSuggestion = nil
        model.keepsInputOpenForTour = false
        model.isExpanded = false
        Task { await hideNotchIfNeeded() }
    }
}

private struct KlickDynamicNotchKitCompactLeadingView: View {
    @ObservedObject var model: KlickDynamicNotchKitModel

    var body: some View {
        HStack(spacing: 8) {
            compactAppIcon
            if let appName = compactAppName {
                Text(appName)
                    .clickyInterfaceFont(size: 13, weight: .heavy, design: .rounded)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.white.opacity(0.94))
            }
        }
        // DynamicNotchKit lays compactLeading/compactTrailing on either side of
        // the real MacBook notch. Compact mode should show the foreground app
        // at a glance, but running-agent details belong in expanded/panel UI,
        // not stretched across the menu bar.
        .frame(width: compactWidth, height: 24, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { model.openNotch() }
        .onChange(of: model.isDropTargeted) { _, targeted in
            if targeted { model.openNotch() }
        }
        .onDrop(
            of: [UTType.fileURL.identifier, UTType.url.identifier, UTType.image.identifier, UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier],
            isTargeted: $model.isDropTargeted,
            perform: model.acceptDroppedAttachmentProviders
        )
        .accessibilityLabel(accessibilityAppName)
    }

    @ViewBuilder
    private var compactAppIcon: some View {
        HStack(spacing: 7) {
            if let icon = model.foregroundAppIcon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: "app.fill")
                    .clickyInterfaceFont(size: 16, weight: .bold)
                    .foregroundStyle(Color(nsColor: model.activityAccentColor))
                    .frame(width: 22, height: 22)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.isDoingSomething)
    }

    private var accessibilityAppName: String {
        let name = model.foregroundAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "Current app" ? "Current app" : name
    }

    private var compactAppName: String? {
        let name = accessibilityAppName
        return name == "Current app" ? nil : name
    }

    private var compactWidth: CGFloat {
        guard !model.isExpanded else { return 20 }
        guard let compactAppName else { return 32 }
        let nameWidth = CGFloat(compactAppName.count * 8) + 40
        return min(156, max(112, nameWidth))
    }
}

private struct KlickDynamicNotchKitCompactTrailingView: View {
    @ObservedObject var model: KlickDynamicNotchKitModel

    var body: some View {
        HStack {
            compactIndicator
        }
        .frame(width: compactWidth, height: 24, alignment: .trailing)
        .contentShape(Rectangle())
        .onTapGesture { model.openNotch() }
        .onChange(of: model.isDropTargeted) { _, targeted in
            if targeted { model.openNotch() }
        }
        .onDrop(
            of: [UTType.fileURL.identifier, UTType.url.identifier, UTType.image.identifier, UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier],
            isTargeted: $model.isDropTargeted,
            perform: model.acceptDroppedAttachmentProviders
        )
        .accessibilityLabel(indicatorLabel)
    }

    @ViewBuilder
    private var compactIndicator: some View {
        let color = Color(nsColor: model.activityAccentColor)
        HStack(spacing: 4) {
            switch model.mode {
            case .voice(let phase):
                if phase == .processing {
                    KlickDynamicNotchKitDots(color: color)
                        .frame(width: 32, height: 14)
                } else {
                    KlickDynamicNotchKitMiniMeter(level: model.audioPowerLevel, color: color)
                        .frame(width: 32, height: 16)
                }
            case .collapsed:
                KlickDynamicNotchKitDots(color: color)
                    .frame(width: 24, height: 12)
            }
        }
        .padding(.horizontal, model.isDoingSomething ? 5 : 0)
        .padding(.vertical, model.isDoingSomething ? 4 : 0)
        .background(alignment: .trailing) {
            if model.isDoingSomething {
                KlickDynamicNotchKitActivityGlow(color: color)
                    .transition(.opacity.combined(with: .scale(scale: 0.82)))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.isDoingSomething)
    }

    private var indicatorLabel: String {
        switch model.mode {
        case .collapsed:
            return model.hasRunningAgentWork ? "Agent work running" : "Klick ready"
        case .voice(let phase):
            switch phase {
            case .idle: return "Ready"
            case .listening: return "Listening"
            case .processing: return "Thinking"
            case .responding: return "Speaking"
            }
        }
    }

    private var compactWidth: CGFloat {
        model.isExpanded ? 20 : (model.isDoingSomething ? 52 : 28)
    }
}

private struct KlickDynamicNotchKitExpandedView: View {
    @ObservedObject var model: KlickDynamicNotchKitModel
    @Environment(\.colorScheme) private var colorScheme

    private var expandedWidth: CGFloat {
        model.contextSuggestion == nil ? 560 : 760
    }

    var body: some View {
        VStack(spacing: 9) {
            if let suggestion = model.contextSuggestion {
                contextSuggestionView(suggestion)
            } else {
                defaultExpandedView
            }
        }
        .frame(width: expandedWidth, alignment: .top)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .onHover { isHovering in
            // Hover can flip while SwiftUI is mid view-update (the notch
            // resizes under the pointer), so defer the publish out of the
            // update pass.
            DispatchQueue.main.async {
                model.isNotchHovered = isHovering
            }
        }
        .onContinuousHover { phase in
            if case .active = phase {
                DispatchQueue.main.async {
                    model.noteNotchActivity(reason: "pointer")
                }
            }
        }
        .onDrop(
            of: [UTType.fileURL.identifier, UTType.url.identifier, UTType.image.identifier, UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier],
            isTargeted: $model.isDropTargeted,
            perform: model.acceptDroppedAttachmentProviders
        )
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            model.expandedContentSize = newSize
        }
    }

    private var defaultExpandedView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                expandedAppIcon
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask Klick")
                        .clickyInterfaceFont(size: 13, weight: .heavy)
                        .foregroundStyle(primaryTextColor.opacity(0.96))
                        .lineLimit(1)
                    Text(model.inlineMessage ?? expandedSubtitle)
                        .clickyInterfaceFont(size: 10, weight: .semibold)
                        .foregroundStyle(model.inlineMessage == nil ? primaryTextColor.opacity(0.56) : Color.orange)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(height: 34, alignment: .center)

            KlickDynamicNotchKitInputRow(model: model)

            KlickAskContextIndicatorView(textColor: primaryTextColor.opacity(0.62))
                .padding(.leading, -16)
        }
    }

    private func contextSuggestionView(_ suggestion: KlickNotchContextSuggestion) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                contextIcon(suggestion)

                VStack(alignment: .leading, spacing: 3) {
                    Text(suggestion.title)
                        .clickyInterfaceFont(size: 15, weight: .heavy)
                        .foregroundStyle(primaryTextColor.opacity(0.98))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(suggestion.subtitle)
                        .clickyInterfaceFont(size: 11, weight: .bold)
                        .foregroundStyle(primaryTextColor.opacity(0.62))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    KlickDynamicNotchKitDecisionButton(title: "No", systemImage: "xmark", tint: .white.opacity(0.18)) {
                        model.dismissContextSuggestion()
                    }
                    KlickDynamicNotchKitDecisionButton(title: "Not now", systemImage: "clock", tint: .white.opacity(0.18)) {
                        model.dismissContextSuggestion()
                    }
                    KlickDynamicNotchKitDecisionButton(title: "Yes", systemImage: "link", tint: Color(nsColor: model.activityAccentColor).opacity(0.86)) {
                        model.runContextAction(suggestion.primaryPrompt)
                    }
                }
            }
            .frame(height: 46, alignment: .center)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(suggestion.actions) { action in
                        KlickDynamicNotchKitWideChip(
                            title: action.title,
                            systemImage: action.systemImage,
                            accentColor: Color(nsColor: model.activityAccentColor)
                        ) {
                            model.runContextAction(action.prompt)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func contextIcon(_ suggestion: KlickNotchContextSuggestion) -> some View {
        if let icon = suggestion.appIcon ?? model.foregroundAppIcon {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            Image(systemName: suggestion.source == .selection ? "text.cursor" : "app.fill")
                .clickyInterfaceFont(size: 21, weight: .heavy)
                .foregroundStyle(Color(nsColor: model.activityAccentColor))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var primaryTextColor: Color {
        usesLightTheme ? .black : .white
    }

    private var usesLightTheme: Bool {
        model.theme == .light || (model.theme == .system && colorScheme == .light)
    }

    @ViewBuilder
    private var expandedAppIcon: some View {
        if let icon = model.foregroundAppIcon {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            Image(systemName: "app.fill")
                .clickyInterfaceFont(size: 20, weight: .bold)
                .foregroundStyle(Color(nsColor: model.activityAccentColor))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var expandedTitle: String {
        switch model.mode {
        case .collapsed:
            if model.hasRunningAgentWork { return model.agentLiveActivity.headline }
            let name = model.foregroundAppName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty || name == "Current app" ? "Current app" : name
        case .voice(let phase):
            switch phase {
            case .idle: return "Klick ready"
            case .listening: return "Listening"
            case .processing: return "Thinking"
            case .responding: return "Speaking"
            }
        }
    }

    private var expandedSubtitle: String {
        if model.hasRunningAgentWork, case .collapsed = model.mode {
            return model.agentLiveActivity.subtitle
        }
        let name = model.foregroundAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "Current app" {
            return "Choose a control or open the panel"
        }
        return "Focused in \(name)"
    }
}

/// The "Ask Clicky" prompt input embedded in the expanded notch. Carries a
/// text field, drafted file attachments, and a send action. Submitting routes
/// the composed prompt through `model.submitText`.
private struct KlickDynamicNotchKitInputRow: View {
    @ObservedObject var model: KlickDynamicNotchKitModel
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var fieldFocused: Bool

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.draftAttachments.isEmpty {
                attachmentChips
            }

            HStack(spacing: 8) {
                Image(systemName: "text.bubble.fill")
                    .clickyInterfaceFont(size: 11, weight: .heavy)
                    .foregroundStyle(Color(nsColor: model.activityAccentColor))

                TextField(model.inputPlaceholder, text: $model.draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .clickyInterfaceFont(size: 13, weight: .semibold)
                    .foregroundStyle(primaryTextColor.opacity(0.95))
                    .lineLimit(1...8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focused($fieldFocused)
                    .simultaneousGesture(TapGesture().onEnded { model.focusInput() })
                    .onSubmit(submit)
                    .onKeyPress(.return, phases: .down) { keyPress in
                        if keyPress.modifiers.contains(.shift) {
                            insertDraftNewline()
                            return .handled
                        }
                        submit()
                        return .handled
                    }
                    .onKeyPress("v", phases: .down) { keyPress in
                        guard keyPress.modifiers.contains(.command) else { return .ignored }
                        return model.acceptPasteboardAttachments() ? .handled : .ignored
                    }
                    .onDrop(
                        of: Self.attachmentDropTypeIdentifiers,
                        isTargeted: $model.isDropTargeted,
                        perform: model.acceptDroppedAttachmentProviders
                    )
                    .klickTourAnchor(.notchInput)

                Button(action: pickAttachments) {
                    Image(systemName: "paperclip")
                        .clickyInterfaceFont(size: 13, weight: .bold)
                        .foregroundStyle(primaryTextColor.opacity(0.66))
                }
                .buttonStyle(.plain)
                .help("Attach files")

                Button(action: { model.openMainPanel() }) {
                    Image(systemName: "macwindow")
                        .clickyInterfaceFont(size: 13, weight: .bold)
                        .foregroundStyle(primaryTextColor.opacity(0.66))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Klick window")
                .klickTourAnchor(.notchOpenWindowButton)

                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .clickyInterfaceFont(size: 17, weight: .bold)
                        .foregroundStyle(Color(nsColor: model.activityAccentColor))
                }
                .buttonStyle(.plain)
                .help("Send to Klick")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(inputBackgroundColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(primaryTextColor.opacity(0.10), lineWidth: 1)
            )
            .onDrop(
                of: Self.attachmentDropTypeIdentifiers,
                isTargeted: $model.isDropTargeted,
                perform: model.acceptDroppedAttachmentProviders
            )
        }
        .onChange(of: model.inputFocusRequest) { _, _ in
            fieldFocused = true
        }
        .onChange(of: model.draftText) { _, _ in
            // Scrubbing rewrites draftText, which cannot publish from inside
            // the onChange view-update transaction.
            DispatchQueue.main.async {
                model.scrubDroppedFileTextFromDraft()
            }
        }
        .onChange(of: model.draftAttachments) { _, _ in
            DispatchQueue.main.async {
                model.scrubDroppedFileTextFromDraft()
            }
        }
        .onChange(of: fieldFocused) { _, focused in
            // onChange runs inside the view-update transaction; publishing
            // model state here trips "Publishing changes from within view
            // updates". Defer to the next runloop turn.
            DispatchQueue.main.async {
                model.isInputFocused = focused
            }
        }
        .onExitCommand {
            fieldFocused = false
            model.closeNotch()
        }
        .onDrop(
            of: Self.attachmentDropTypeIdentifiers,
            isTargeted: $model.isDropTargeted,
            perform: model.acceptDroppedAttachmentProviders
        )
    }

    private static let attachmentDropTypeIdentifiers = [
        UTType.fileURL.identifier,
        UTType.url.identifier,
        UTType.image.identifier,
        UTType.png.identifier,
        UTType.jpeg.identifier,
        UTType.tiff.identifier
    ]

    private var primaryTextColor: Color {
        usesLightTheme ? .black : .white
    }

    private var inputBackgroundColor: Color {
        usesLightTheme ? .white.opacity(0.34) : .black.opacity(0.28)
    }

    private var usesLightTheme: Bool {
        model.theme == .light || (model.theme == .system && colorScheme == .light)
    }

    private var attachmentChips: some View {
        HStack(spacing: 6) {
            ForEach(model.draftAttachments, id: \.self) { url in
                Button {
                    model.draftAttachments.removeAll { $0 == url }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: Self.isImage(url) ? "photo" : "doc")
                        Text(url.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "xmark")
                    }
                    .clickyInterfaceFont(size: 10, weight: .heavy)
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Remove \(url.lastPathComponent)")
            }
        }
    }

    private func pickAttachments() {
        model.focusInput()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls where !model.draftAttachments.contains(url) {
                model.draftAttachments.append(url)
            }
        }
        fieldFocused = true
    }

    private func insertDraftNewline() {
        model.draftText.append("\n")
    }

    private func submit() {
        let trimmed = model.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !model.draftAttachments.isEmpty else { return }
        // One click on the send arrow must work even if the field never had
        // focus: activate OpenClicky and key the panel before sending.
        model.focusInput()
        guard let send = model.submitText else {
            print("[OpenClicky][Input] submit dropped: submitText not wired (chars: \(trimmed.count))")
            model.showInlineMessage("Input not connected")
            return
        }
        let instruction = Self.composePrompt(trimmed, attachments: model.draftAttachments)
        let prompt = model.promptForSelectedInputMethod(instruction)
        let method = model.selectedInputMethod?.rawValue ?? "ask"
        print("[OpenClicky][Input] notch submit (chars: \(trimmed.count), method: \(method))")
        DispatchQueue.main.async {
            model.draftText = ""
            model.draftAttachments = []
            fieldFocused = false
            model.isInputFocused = false
            send(prompt)
            model.closeNotch()
        }
    }

    private static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    /// Folds attachment paths into the prompt text so the existing
    /// `(String) -> Void` submit closure carries them without an API change.
    private static func composePrompt(_ text: String, attachments: [URL]) -> String {
        guard !attachments.isEmpty else { return text }
        let request = text.isEmpty ? "Please review the attached file(s)." : text
        let lines = attachments.enumerated().map { index, url in
            "\(index + 1). \(isImage(url) ? "Image" : "Document"): \(url.path)"
        }.joined(separator: "\n")
        return "\(request)\n\nKlick notch input attachments:\n\(lines)"
    }
}

private struct KlickDynamicNotchKitWideChip: View {
    let title: String
    let systemImage: String
    let accentColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .clickyInterfaceFont(size: 13, weight: .heavy)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(.white.opacity(0.94))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.white.opacity(0.10), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct KlickDynamicNotchKitDecisionButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .clickyInterfaceFont(size: 13, weight: .heavy)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(.white.opacity(0.96))
                .padding(.horizontal, 17)
                .padding(.vertical, 10)
                .background(tint, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}


private struct KlickDynamicNotchKitActivityGlow: View {
    let color: Color

    var body: some View {
        ZStack(alignment: .trailing) {
            Capsule()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.00),
                            .init(color: .clear, location: 0.32),
                            .init(color: color.opacity(0.18), location: 0.52),
                            .init(color: color.opacity(0.70), location: 0.74),
                            .init(color: .white.opacity(0.12), location: 0.88),
                            .init(color: .clear, location: 1.00)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            Ellipse()
                .fill(color.opacity(0.92))
                .frame(width: 54, height: 36)
                .blur(radius: 14)
                .offset(x: 16)
            Ellipse()
                .fill(.white.opacity(0.20))
                .frame(width: 20, height: 15)
                .blur(radius: 8)
                .offset(x: -4, y: -6)
        }
        .frame(width: 78, height: 32)
        .clipShape(Capsule())
    }
}

private struct KlickDynamicNotchKitDots: View {
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                .white.opacity(0.98),
                                color.opacity(index == 1 ? 1.0 : 0.86)
                            ],
                            center: .topLeading,
                            startRadius: 0,
                            endRadius: 5
                        )
                    )
                    .frame(width: 5, height: 5)
                    .shadow(color: color.opacity(0.82), radius: 3.5, x: 0, y: 0)
                    .shadow(color: .white.opacity(index == 1 ? 0.34 : 0.22), radius: 1, x: 0, y: -0.5)
            }
        }
    }
}

private struct KlickDynamicNotchKitMiniMeter: View {
    let level: CGFloat
    let color: Color

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(color.opacity(0.55 + Double(index) * 0.10))
                    .frame(width: 3, height: max(4, min(14, 4 + (level * CGFloat(index + 1) * 10))))
            }
        }
    }
}

private struct KlickAskContextIndicatorView: View {
    let textColor: Color
    @ObservedObject private var store = KlickContextUsageStore.shared

    var body: some View {
        KlickContextIndicatorView(
            usage: store.ask,
            textColor: textColor,
            models: KlickActiveModels.labels()
        )
    }
}
#else
@MainActor
final class KlickDynamicNotchKitBridge {
    var notchDraftTextSnapshot: String { "" }
    func showCollapsed(on screen: NSScreen, accentColor: NSColor, foregroundAppIcon: NSImage?, foregroundAppName: String, hasRunningAgentWork: Bool, agentLiveActivity: KlickAgentLiveActivity = KlickAgentLiveActivity(), openMainPanel: @escaping () -> Void, submitText: ((String) -> Void)? = nil, opensExpanded: Bool = false) {}
    func showVoice(_ phase: KlickNotchVoicePhase, audioPowerLevel: CGFloat, on screen: NSScreen, accentColor: NSColor, foregroundAppIcon: NSImage?, foregroundAppName: String, openMainPanel: @escaping () -> Void, submitText: ((String) -> Void)? = nil, opensExpanded: Bool = false) {}
    func showTextInput(on screen: NSScreen, accentColor: NSColor, foregroundAppIcon: NSImage?, foregroundAppName: String, submitText: ((String) -> Void)?, openMainPanel: @escaping () -> Void = {}, hidesWhenClosed: Bool = false, focusesInput: Bool = true, focusSource: String = "shortcut", keepsInputOpenForTour: Bool = false, onHiddenWhenClosed: (() -> Void)? = nil) {}
    func setTourKeepsInputOpen(_ keepsOpen: Bool) {}
    func showContextSuggestion(_ suggestion: KlickNotchContextSuggestion, on screen: NSScreen, accentColor: NSColor, foregroundAppIcon: NSImage?, foregroundAppName: String, submitText: @escaping (String) -> Void) {}
    func open(on screen: NSScreen) {}
    func close(on screen: NSScreen) {}
    func updateAudioPowerLevel(_ audioPowerLevel: CGFloat) {}
    func updateForegroundApp(icon: NSImage?, name: String) {}
    func updateTheme(accentColor: NSColor, theme: ClickyTheme) {}
    func updateAgentLiveActivity(_ activity: KlickAgentLiveActivity) {}
    func focusNotchInput(source: String) {}
    func showInlineMessage(_ message: String) {}
    func hide() {}
}
#endif
