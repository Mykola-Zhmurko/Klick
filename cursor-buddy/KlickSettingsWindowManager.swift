import AppKit
import OCComputerUseCore
import SwiftUI

@MainActor
final class KlickSettingsWindowManager {
    private weak var activeCompanionManager: CompanionManager?

    var isSettingsFullScreenNow: Bool {
        activeCompanionManager?.notchCaptureWindowManager.isMainPanelInFullScreen ?? false
    }

    func show(companionManager: CompanionManager) {
        present(companionManager: companionManager, initialSection: .basic)
    }

    func showModelsSection(companionManager: CompanionManager) {
        present(companionManager: companionManager, initialSection: .models)
    }

    func showSection(sectionRawValue: String, groupID: String?, companionManager: CompanionManager) {
        let section = KlickSettingsSection(rawValue: sectionRawValue) ?? .basic
        present(companionManager: companionManager, initialSection: section, initialGroupID: groupID)
    }

    private func present(companionManager: CompanionManager, initialSection: KlickSettingsSection, initialGroupID: String? = nil) {
        activeCompanionManager = companionManager
        companionManager.presentSettingsInMainPanel(section: initialSection, groupID: initialGroupID)
    }

    func close() {
        activeCompanionManager?.dismissSettingsInMainPanel()
    }
}

enum KlickSettingsSection: String, CaseIterable, Identifiable {
    case basic
    case appearance
    case models
    case agents
    case integrations
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .basic: return "Basic"
        case .appearance: return "Appearance"
        case .models: return "Models"
        case .agents: return "Agents"
        case .integrations: return "Integrations"
        case .system: return "System"
        }
    }

    var systemImageName: String {
        switch self {
        case .basic: return "gearshape"
        case .appearance: return "paintpalette"
        case .models: return "cpu"
        case .agents: return "person.2"
        case .integrations: return "point.3.connected.trianglepath.dotted"
        case .system: return "server.rack"
        }
    }
}

fileprivate extension KlickSettingsSection {
    var tourSidebarAnchor: KlickTourAnchor {
        switch self {
        case .basic: return .settingsSidebarBasic
        case .appearance: return .settingsSidebarAppearance
        case .models: return .settingsSidebarModels
        case .agents: return .settingsSidebarAgents
        case .integrations: return .settingsSidebarIntegrations
        case .system: return .settingsSidebarSystem
        }
    }
}

private enum KlickSettingsValidationError: Error {
    case invalidAgentBaseURL
}

struct KlickSettingsSearchEntry: Identifiable {
    let id: String
    let title: String
    let section: KlickSettingsSection
    let keywords: [String]

    init(
        title: String,
        section: KlickSettingsSection,
        id: String? = nil,
        keywords: [String] = []
    ) {
        self.id = id ?? "settings-group-\(title)"
        self.title = title
        self.section = section
        self.keywords = keywords
    }
}

enum KlickSettingsSearchIndex {
    static let entries: [KlickSettingsSearchEntry] = [
        KlickSettingsSearchEntry(
            title: "Voice route",
            section: .basic,
            keywords: ["voice", "speech", "talk", "stt", "tts", "audio", "route", "microphone", "provider"]
        ),
        KlickSettingsSearchEntry(
            title: "Voice controls",
            section: .basic,
            keywords: ["voice", "speech", "talk", "push to talk", "wake word", "hotkey", "shortcut", "captions", "volume", "tutorial"]
        ),
        KlickSettingsSearchEntry(
            title: "Companion",
            section: .basic,
            keywords: ["companion", "cursor", "buddy", "show klick"]
        ),
        KlickSettingsSearchEntry(
            title: "Computer use backend",
            section: .basic,
            keywords: ["computer use", "cua", "backend", "automation", "control"]
        ),
        KlickSettingsSearchEntry(
            title: "Native CUA Swift",
            section: .basic,
            keywords: ["computer use", "cua", "native", "swift", "window", "keyboard", "focused target"]
        ),
        KlickSettingsSearchEntry(
            title: "Actions",
            section: .basic,
            id: "settings-group-actions-computer-use",
            keywords: ["computer use", "cua", "actions", "refresh", "focused target", "accessibility", "screen recording"]
        ),
        KlickSettingsSearchEntry(
            title: "Automation access",
            section: .basic,
            keywords: ["automation", "access", "permission", "system events", "scripting", "computer use"]
        ),
        KlickSettingsSearchEntry(
            title: "Theme & glass",
            section: .appearance,
            keywords: ["glass", "transparency", "opacity", "frosting"]
        ),
        KlickSettingsSearchEntry(
            title: "Typography",
            section: .appearance,
            keywords: ["typography", "font", "size", "text", "bold", "interface"]
        ),
        KlickSettingsSearchEntry(
            title: "Cursor appearance",
            section: .appearance,
            keywords: ["cursor", "buddy", "pet", "openpets", "avatar", "accent", "color", "colour"]
        ),
        KlickSettingsSearchEntry(
            title: "Main model",
            section: .models,
            keywords: ["main", "model", "cloud", "endpoint", "local", "mlx", "mlx_lm", "openai", "deepseek", "llm", "answer", "response"]
        ),
        KlickSettingsSearchEntry(
            title: "Cloud endpoint",
            section: .models,
            keywords: ["cloud", "endpoint", "api key", "key", "custom model", "base url", "openai", "deepseek", "provider", "model"]
        ),
        KlickSettingsSearchEntry(
            title: "Local endpoint",
            section: .models,
            keywords: ["local", "endpoint", "ollama", "mlx", "base url", "model", "no api key"]
        ),
        KlickSettingsSearchEntry(
            title: "Reasoning effort",
            section: .models,
            keywords: ["reasoning", "effort", "thinking", "minimal", "low", "medium", "high", "xhigh", "model"]
        ),
        KlickSettingsSearchEntry(
            title: "Voice — speak (TTS)",
            section: .models,
            keywords: ["voice", "tts", "speak", "speech", "audio", "playback", "local", "lokal", "ollama", "service", "mlx", "sample", "model"]
        ),
        KlickSettingsSearchEntry(
            title: "Voice — listen (STT)",
            section: .models,
            keywords: ["voice", "stt", "listen", "listening", "transcription", "dictation", "microphone", "speech", "local", "lokal", "ollama", "service", "mlx", "model"]
        ),
        KlickSettingsSearchEntry(
            title: "Harness required",
            section: .agents,
            keywords: ["harness", "claude code", "codex", "agents", "api"]
        ),
        KlickSettingsSearchEntry(
            title: "Agent Mode",
            section: .agents,
            keywords: ["agent", "codex", "working directory", "folder", "model", "endpoint"]
        ),
        KlickSettingsSearchEntry(
            title: "Agent dock position",
            section: .agents,
            keywords: ["agent", "dock", "position", "parking", "calibration", "screen"]
        ),
        KlickSettingsSearchEntry(
            title: "Core permissions",
            section: .system,
            keywords: ["permission", "access", "accessibility", "screen recording", "microphone", "camera", "full disk", "privacy", "tcc"]
        ),
        KlickSettingsSearchEntry(
            title: "Desktop notifications",
            section: .system,
            keywords: ["notification", "notifications", "banner", "bell", "alert", "task-complete"]
        ),
        KlickSettingsSearchEntry(
            title: "Permission actions",
            section: .system,
            id: "settings-group-actions-permissions",
            keywords: ["permission", "actions", "refresh", "check", "system events", "automation", "access"]
        ),
        KlickSettingsSearchEntry(
            title: "Google Workspace",
            section: .integrations,
            keywords: ["google", "workspace", "gmail", "drive", "calendar", "gog", "gogcli", "oauth", "actions", "refresh", "setup"]
        ),
        KlickSettingsSearchEntry(
            title: "MCP servers",
            section: .integrations,
            keywords: ["mcp", "server", "composio", "github", "cuadriver", "docs", "config.toml", "actions", "sync", "refresh", "setup"]
        ),
        KlickSettingsSearchEntry(
            title: "Persona & memory",
            section: .system,
            keywords: ["soul", "persona", "personality", "soul.md", "rules", "prompt", "memory", "remember", "skills", "knowledge", "persistent", "browser", "archive", "tools"]
        ),
        KlickSettingsSearchEntry(
            title: "Logs",
            section: .system,
            keywords: ["logs", "log file", "folder", "diagnostics"]
        ),
        KlickSettingsSearchEntry(
            title: "Support",
            section: .system,
            keywords: ["support", "update", "feedback", "github", "issues", "help", "bug"]
        ),
        KlickSettingsSearchEntry(
            title: "App",
            section: .system,
            keywords: ["app", "about", "quit", "exit", "klick"]
        )
    ]

    private static var visibleEntries: [KlickSettingsSearchEntry] {
        entries.filter { entry in
            if !KlickHarnessAccess.showsHarnessSettings,
               entry.section == .agents || entry.title == "MCP servers" {
                return false
            }
            return true
        }
    }

    static var allTitles: [(section: KlickSettingsSection, title: String)] {
        visibleEntries.map { (section: $0.section, title: $0.title) }
    }

    static func bestMatch(for query: String) -> KlickSettingsSearchEntry? {
        let words = fold(query)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }

        var bestEntry: KlickSettingsSearchEntry?
        var bestScore = 0

        for entry in visibleEntries {
            let foldedTitle = fold(entry.title)
            let foldedKeywords = entry.keywords.map { fold($0) }
            var score = 0
            for word in words {
                if foldedTitle.contains(word) {
                    score += 3
                } else if foldedKeywords.contains(where: { $0.contains(word) }) {
                    score += 1
                }
            }
            if score > bestScore {
                bestScore = score
                bestEntry = entry
            }
        }
        return bestScore > 0 ? bestEntry : nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
    }
}

struct KlickSettingsView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var wakeWordManager: KlickWakeWordManager
    @ObservedObject private var session: CodexAgentSession
    @ObservedObject private var nativeComputerUseController: KlickNativeComputerUseController
    @ObservedObject private var localMLXAudioServerController = LocalMLXAudioServerController.shared
    @ObservedObject private var petLibrary = ClickyBuddyPetLibrary.shared
    @StateObject private var openPetsCatalog = OpenPetsCatalogStore()
    @StateObject private var localVoiceAvailability = KlickLocalVoiceAvailability.shared
    @AppStorage(ClickyAccentTheme.userDefaultsKey) private var selectedAccentThemeID = ClickyAccentTheme.blue.rawValue
    @AppStorage(ClickyCursorAvatarStyle.userDefaultsKey) private var avatarStyleRawValue = ClickyCursorAvatarStyle.default.storageValue
    @State private var userAnthropicAPIKey = ""
    @State private var codexAgentBaseURL = ""
    @State private var customProviderModelID = ""
    @State private var localAudioPythonPath: String
    @State private var localAudioHost: String
    @State private var localAudioPort: String
    @AppStorage(AppBundleConfiguration.userLocalAudioTTSModelIDDefaultsKey) private var localAudioTTSModelID = AppBundleConfiguration.defaultLocalAudioTTSModelID
    @AppStorage(AppBundleConfiguration.userLocalAudioTTSVoiceDefaultsKey) private var localAudioTTSVoice = ""
    @AppStorage(AppBundleConfiguration.userLocalAudioSTTModelIDDefaultsKey) private var localAudioSTTModelID = AppBundleConfiguration.defaultLocalAudioSTTModelID
    @State private var customEndpointAPIKey = ""
    @State private var cloudTTSBaseURL = ""
    @State private var cloudTTSModelID = ""
    @State private var cloudTTSAPIKey = ""
    @State private var cloudTTSLanguage = ""
    @State private var cloudTTSVoice = ""
    @State private var appliedTTSCloudLanguage = ""
    @State private var appliedTTSCloudVoice = ""
    @State private var cloudTTSVoiceOptions: [String] = []
    @State private var cloudTTSVoicesLoading = false
    @State private var cloudTTSVoicesReachedEndpoint = true
    @State private var cloudSTTBaseURL = ""
    @State private var cloudSTTModelID = ""
    @State private var cloudSTTAPIKey = ""
    @State private var localEndpointTTSBaseURL = ""
    @State private var localEndpointTTSModelID = ""
    @State private var localEndpointSTTBaseURL = ""
    @State private var localEndpointSTTModelID = ""
    @State private var wakeWordDraft: String = ""
    private enum SettingsEditGroup: Hashable {
        case mainEndpoint
        case tts
        case stt
        case wakeWord
    }

    @FocusState private var focusedEditGroup: SettingsEditGroup?
    @State private var isEndpointLocked = true
    @State private var appliedEndpointBaseURL = ""
    @State private var appliedEndpointModelID = ""
    @State private var appliedEndpointAPIKey = ""
    @State private var draftReasoningEffort: String?
    @State private var appliedReasoningEffort: String?
    @State private var isWakeWordLocked = true
    @State private var appliedWakeWordPhrase = ""
    @State private var draftTTSProvider: KlickTTSProvider = .systemVoice
    @State private var isTTSMethodLocked = true
    @State private var appliedTTSProvider: KlickTTSProvider = .systemVoice
    @State private var appliedTTSLocalBaseURL = ""
    @State private var appliedTTSLocalModelID = ""
    @State private var appliedTTSCloudBaseURL = ""
    @State private var appliedTTSCloudModelID = ""
    @State private var appliedTTSCloudAPIKey = ""
    @State private var draftTranscriptionProviderID: BuddyTranscriptionProviderID = .appleSpeech
    @State private var isSTTMethodLocked = true
    @State private var appliedSTTProvider: BuddyTranscriptionProviderID = .appleSpeech
    @State private var appliedSTTLocalBaseURL = ""
    @State private var appliedSTTLocalModelID = ""
    @State private var appliedSTTCloudBaseURL = ""
    @State private var appliedSTTCloudModelID = ""
    @State private var appliedSTTCloudAPIKey = ""
    @State private var editEscapeMonitor: Any?
    @State private var isTestingLocalTTS = false
    @State private var localTTSTestMessage: String?
    @State private var localTTSTestSucceeded: Bool?
    @State private var localTTSVoiceSampleInfo: String?
    @State private var isTestingLocalSTT = false
    @State private var localSTTTestMessage: String?
    @State private var localSTTTestSucceeded: Bool?
    @State private var localAudioModelIDs: [String] = []
    @State private var localAudioVoiceIDs: [String] = []
    @State private var localAudioCatalogServerReachable = true
    @State private var isLoadingLocalAudioCatalog = false
    @State private var isUsingCustomLocalTTSModel = false
    @State private var isUsingCustomLocalTTSVoice = false
    @State private var isUsingCustomLocalSTTModel = false
    @State private var localAudioCatalogRefreshTask: Task<Void, Never>?
    @State private var localAudioVoicesRefreshTask: Task<Void, Never>?
    @State private var reasoningEffortRefreshTask: Task<Void, Never>?
    @State private var userElevenLabsAPIKey = ""
    @AppStorage(AppBundleConfiguration.userElevenLabsVoiceIDDefaultsKey) private var userElevenLabsVoiceID = ""
    @State private var userCartesiaAPIKey = ""
    @AppStorage(AppBundleConfiguration.userCartesiaVoiceIDDefaultsKey) private var userCartesiaVoiceID = ""
    @AppStorage(AppBundleConfiguration.userOpenAIRealtimeVoiceIDDefaultsKey) private var userOpenAIRealtimeVoiceID = "cedar"
    @AppStorage(AppBundleConfiguration.userMicrosoftEdgeVoiceIDDefaultsKey) private var userMicrosoftEdgeVoiceID = "en-US-EmmaMultilingualNeural"
    @AppStorage(AppBundleConfiguration.userDeepgramTTSVoiceDefaultsKey) private var userDeepgramTTSVoice = "aura-2-thalia-en"
    @AppStorage(AppBundleConfiguration.userDeepgramVoiceAgentThinkModelDefaultsKey) private var userDeepgramVoiceAgentThinkModel = "gpt-4o-mini"
    @AppStorage(AppBundleConfiguration.userVoiceResponseCaptionsEnabledDefaultsKey) private var voiceResponseCaptionsEnabled = false
    @AppStorage(AppBundleConfiguration.userVoiceResponseCaptionFontDefaultsKey) private var voiceResponseCaptionFontRawValue = KlickResponseCaptionFont.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userVoiceResponseCaptionOpacityDefaultsKey) private var voiceResponseCaptionOpacity = AppBundleConfiguration.defaultVoiceResponseCaptionOpacity
    @AppStorage(AppBundleConfiguration.userAppFontDefaultsKey) private var appFontRawValue = KlickResponseCaptionFont.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userAppTitleFontSizeDefaultsKey) private var appTitleFontSize = 26.0
    @AppStorage(AppBundleConfiguration.userAppBodyFontSizeDefaultsKey) private var appBodyFontSize = 13.0
    @AppStorage(AppBundleConfiguration.userAppSubtextFontSizeDefaultsKey) private var appSubtextFontSize = 11.0
    @AppStorage(AppBundleConfiguration.userAppLineSpacingDefaultsKey) private var appLineSpacing = 2.0
    @AppStorage(AppBundleConfiguration.userAppBoldTextDefaultsKey) private var appBoldTextEnabled = false
    @AppStorage(AppBundleConfiguration.userInterfaceTextSizeDefaultsKey) private var interfaceTextSizeRawValue = KlickInterfaceTextSize.fallback.rawValue
    @AppStorage(AppBundleConfiguration.openClickyVoicePlaybackVolumeDefaultsKey) private var openClickyVoicePlaybackVolume = AppBundleConfiguration.voicePlaybackVolume()
    @AppStorage(AppBundleConfiguration.userAnswerModeDefaultsKey) private var answerModeRawValue = AppBundleConfiguration.defaultAnswerMode.rawValue
    @State private var userCodexAgentAPIKey = ""
    @State private var userAssemblyAIAPIKey = ""
    @State private var userDeepgramAPIKey = ""
    @AppStorage(AppBundleConfiguration.userMCPDeveloperDocsEnabledDefaultsKey) private var mcpDeveloperDocsEnabled = false
    @AppStorage(AppBundleConfiguration.userMCPComposioConnectEnabledDefaultsKey) private var mcpComposioConnectEnabled = false
    @AppStorage(AppBundleConfiguration.userMCPComputerUseEnabledDefaultsKey) private var mcpComputerUseEnabled = false
    @AppStorage(AppBundleConfiguration.userMCPCuaDriverCommandDefaultsKey) private var mcpCuaDriverCommand = CuaDriverMCPConfiguration.resolvedCommandPath() ?? ""
    @AppStorage(AppBundleConfiguration.userDesktopNotificationsEnabledDefaultsKey) private var desktopNotificationsEnabled = true
    @AppStorage(AppBundleConfiguration.userAgentCompletionVoiceEnabledDefaultsKey) private var agentCompletionVoiceEnabled = true
    @AppStorage(AppBundleConfiguration.userWidgetsEnabledDefaultsKey) private var widgetsEnabled = true
    @AppStorage(AppBundleConfiguration.userWidgetsIncludeAgentTaskNamesDefaultsKey) private var widgetsIncludeAgentTaskNames = true
    @AppStorage(AppBundleConfiguration.userWidgetsIncludeMemorySnippetsDefaultsKey) private var widgetsIncludeMemorySnippets = true
    @AppStorage(AppBundleConfiguration.userWidgetsIncludeFocusedAppContextDefaultsKey) private var widgetsIncludeFocusedAppContext = true
    @AppStorage(AppBundleConfiguration.userGlassOpacityDefaultsKey) private var glassOpacity = 0.75
    @AppStorage(AppBundleConfiguration.userGlassFrostingDefaultsKey) private var glassFrosting = 0.20
    @AppStorage(AppBundleConfiguration.userCircleWhileTalkingEnabledDefaultsKey) private var circleWhileTalkingEnabled = true
    @AppStorage(AppBundleConfiguration.userCircleWhileTalkingRequireClickDefaultsKey) private var circleWhileTalkingRequireClick = false
    @State private var selectedSection: KlickSettingsSection = .basic
    @State private var jumpGroupID: String?
    @State private var settingsSearchText = ""
    @State private var settingsSearchAutoJumpTask: Task<Void, Never>?
    @State private var gogCLIStatus = KlickGogCLIStatus.unknown
    @State private var isRefreshingGogCLIStatus = false
    @State private var codexConfigSyncMessage = "Agent tool settings are saved to the agent settings file for new Agent Mode sessions."
    @State private var notificationAuthorizationSummary = "Checking..."
    @State private var notificationAuthorizationGranted = false
    @State private var pendingPetDeletion: OpenPetsCatalogPet?
    @State private var tutorialAnchorFrames: [KlickTutorialAnchor: CGRect] = [:]
    @State private var isTransitioningTutorialSection = false
    @State private var tutorialTransitionTask: Task<Void, Never>?
    private static let klickTutorialSteps: [KlickTutorialStep] = [
        KlickTutorialStep(
            section: .models,
            anchor: .voiceModel,
            title: "Pick how Klick answers",
            body: "Apple On-Device runs offline and free. Cloud models need a key."
        ),
        KlickTutorialStep(
            section: .system,
            anchor: .microphone,
            title: "Allow the microphone",
            body: "Without it Klick cannot hear you — click Grant, then try again."
        ),
        KlickTutorialStep(
            section: .system,
            anchor: .screenRecording,
            title: "Allow screen recording",
            body: "Klick looks at your screen to point at the right thing."
        ),
        KlickTutorialStep(
            section: .basic,
            anchor: .voiceControls,
            title: "Hold, speak, done",
            body: "Choose how you talk to Klick. Push to talk is the safest start."
        ),
        KlickTutorialStep(
            section: .basic,
            anchor: .voiceControls,
            title: "Using it from now on",
            body: "Hold Control and Option, speak, and move the pointer over the area you mean."
        ),
        KlickTutorialStep(
            section: .basic,
            anchor: nil,
            title: "That is it",
            body: "Ask, Agent and Chat live in the notch. You can restart this tour in Basic."
        )
    ]
    private static let openAIRealtimeVoiceIDs = [
        "marin", "cedar", "alloy", "ash", "ballad",
        "coral", "echo", "sage", "shimmer", "verse"
    ]
    private static let notificationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
    private static let localAudioCustomEntrySentinel = "__openclicky_custom_local_audio_entry__"
    private static var settingsSearchIndex: [KlickSettingsSearchEntry] {
        KlickSettingsSearchIndex.entries
    }

    init(companionManager: CompanionManager, initialSection: KlickSettingsSection = .basic, initialGroupID: String? = nil) {
        self._selectedSection = State(initialValue: (initialSection == .agents && !KlickHarnessAccess.showsHarnessSettings) ? .basic : initialSection)
        self._jumpGroupID = State(initialValue: initialGroupID)
        self.companionManager = companionManager
        self.wakeWordManager = companionManager.wakeWordManager
        self.session = companionManager.codexAgentSession
        self.nativeComputerUseController = companionManager.nativeComputerUseController
        self._codexAgentBaseURL = State(initialValue: UserDefaults.standard.string(forKey: "clickyAgentBaseURL") ?? "")
        self._localAudioPythonPath = State(initialValue: AppBundleConfiguration.localAudioPythonPath())
        self._localAudioHost = State(initialValue: AppBundleConfiguration.localAudioHost())
        self._localAudioPort = State(
            initialValue: AppBundleConfiguration.rawLocalAudioPortOverride()
                ?? String(AppBundleConfiguration.localAudioPort())
        )
    }

    private var appFont: KlickResponseCaptionFont {
        KlickResponseCaptionFont.resolved(appFontRawValue)
    }

    private var titleFontSize: CGFloat { CGFloat(appTitleFontSize) }
    private var bodyFontSize: CGFloat { CGFloat(appBodyFontSize) }
    private var subtextFontSize: CGFloat { CGFloat(appSubtextFontSize) }
    private var appTextLineSpacing: CGFloat { CGFloat(appLineSpacing) }

    private func appUIFont(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        appFont.swiftUIFont(
            size: KlickInterfaceTextSize.scaled(size, rawValue: interfaceTextSizeRawValue),
            weight: appResolvedWeight(weight)
        )
    }

    private func appResolvedWeight(_ weight: Font.Weight) -> Font.Weight {
        if appBoldTextEnabled {
            switch weight {
            case .light, .regular:
                return .medium
            case .medium:
                return .semibold
            case .semibold:
                return .bold
            case .bold, .heavy, .black:
                return .black
            default:
                return weight
            }
        } else {
            switch weight {
            case .black, .heavy:
                return .semibold
            case .bold:
                return .medium
            case .semibold:
                return .medium
            case .medium:
                return .regular
            case .regular:
                return .regular
            default:
                return weight
            }
        }
    }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            ScrollViewReader { scrollProxy in
                HStack(spacing: 0) {
                    sidebar(scrollProxy: scrollProxy)

                    Divider()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            sectionHeader
                            selectedPanel
                        }
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 24)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.03))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        cancelActiveEdits()
                    }
                }
                .onChange(of: settingsSearchText) { _, _ in
                    scheduleAutoJumpIfUniqueMatch(scrollProxy: scrollProxy)
                }
                .onChange(of: companionManager.klickTourSettingsTarget) { _, _ in
                    applyTourSettingsTarget(scrollProxy: scrollProxy)
                }
                .onAppear {
                    applyTourSettingsTarget(scrollProxy: scrollProxy)
                    applyJumpTarget(scrollProxy: scrollProxy)
                }
                .onDisappear {
                    settingsSearchAutoJumpTask?.cancel()
                    settingsSearchAutoJumpTask = nil
                }
            }
        }
        .frame(minWidth: 1040, minHeight: 660)
        .font(appUIFont(size: bodyFontSize, weight: .regular))
        .lineSpacing(appTextLineSpacing)
        .background(Color.clear)
        .coordinateSpace(name: "klickTutorialSpace")
        .onPreferenceChange(KlickTutorialAnchorPreferenceKey.self) { frames in
            tutorialAnchorFrames = frames
        }
        .overlay {
            if companionManager.isKlickTutorialActive {
                KlickTutorialOverlay(
                    steps: Self.klickTutorialSteps,
                    stepIndex: companionManager.klickTutorialStepIndex,
                    anchorFrames: tutorialAnchorFrames,
                    isTransitioningSection: isTransitioningTutorialSection,
                    onBack: { moveTutorialStep(by: -1) },
                    onNext: { advanceTutorialStep() },
                    onSkip: { companionManager.finishKlickTutorial() }
                )
            }
        }
        .onChange(of: selectedSection) { _, newSection in
            if newSection == .integrations {
                if !gogCLIStatus.isInstalled, !isRefreshingGogCLIStatus {
                    refreshGogCLIStatus()
                }
            }
            if newSection == .system {
                refreshNotificationAuthorizationStatus()
            }
        }
        .onAppear {
            wakeWordDraft = companionManager.wakeWordPhrase
            appliedWakeWordPhrase = companionManager.wakeWordPhrase
            refreshNotificationAuthorizationStatus()
            loadConfiguredSecretsForEditing()
            installEditEscapeMonitor()
            if companionManager.isKlickTutorialActive {
                syncTutorialSection(for: companionManager.klickTutorialStepIndex)
            }
        }
        .onChange(of: focusedEditGroup) { oldValue, newValue in
            handleEditGroupFocusChange(from: oldValue, to: newValue)
        }
        .onChange(of: companionManager.wakeWordPhrase) { _, newValue in
            if isWakeWordLocked {
                wakeWordDraft = newValue
                appliedWakeWordPhrase = newValue
            }
        }
        .onDisappear {
            removeEditEscapeMonitor()
        }
        .onChange(of: companionManager.isKlickTutorialActive) { _, isActive in
            if isActive {
                syncTutorialSection(for: companionManager.klickTutorialStepIndex)
            } else {
                tutorialTransitionTask?.cancel()
                tutorialTransitionTask = nil
                isTransitioningTutorialSection = false
            }
        }
        .onChange(of: companionManager.klickTutorialStepIndex) { _, newIndex in
            if companionManager.isKlickTutorialActive {
                syncTutorialSection(for: newIndex)
            }
        }
    }

    private func applyTourSettingsTarget(scrollProxy: ScrollViewProxy) {
        guard let target = companionManager.klickTourSettingsTarget,
              companionManager.isKlickTourActive else { return }
        Task { @MainActor in
            if let section = KlickSettingsSection(rawValue: target.sectionRawValue),
               selectedSection != section {
                withAnimation(.easeInOut(duration: 0.18)) {
                    selectedSection = section
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            withAnimation(.easeInOut(duration: 0.3)) {
                scrollProxy.scrollTo(target.groupID, anchor: .top)
            }
        }
    }

    private func applyJumpTarget(scrollProxy: ScrollViewProxy) {
        guard let groupID = jumpGroupID else { return }
        jumpGroupID = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            withAnimation(.easeInOut(duration: 0.2)) {
                scrollProxy.scrollTo(groupID, anchor: .top)
            }
        }
    }

    private func syncTutorialSection(for index: Int) {
        tutorialTransitionTask?.cancel()
        let clampedIndex = min(max(index, 0), Self.klickTutorialSteps.count - 1)
        let targetStep = Self.klickTutorialSteps[clampedIndex]
        if selectedSection != targetStep.section {
            isTransitioningTutorialSection = true
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedSection = targetStep.section
            }
            tutorialTransitionTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                isTransitioningTutorialSection = false
            }
        } else {
            isTransitioningTutorialSection = false
        }
    }

    private func moveTutorialStep(by delta: Int) {
        let nextIndex = min(max(companionManager.klickTutorialStepIndex + delta, 0), Self.klickTutorialSteps.count - 1)
        companionManager.klickTutorialStepIndex = nextIndex
    }

    private func advanceTutorialStep() {
        let nextIndex = companionManager.klickTutorialStepIndex + 1
        if nextIndex >= Self.klickTutorialSteps.count {
            companionManager.finishKlickTutorial()
        } else {
            companionManager.klickTutorialStepIndex = nextIndex
        }
    }

    private func loadConfiguredSecretsForEditing() {
        userCodexAgentAPIKey = AppBundleConfiguration.openAIAPIKey() ?? ""
        customEndpointAPIKey = AppBundleConfiguration.openAIAPIKey() ?? ""
        userAnthropicAPIKey = AppBundleConfiguration.anthropicAPIKey() ?? ""
        userAssemblyAIAPIKey = AppBundleConfiguration.assemblyAIAPIKey() ?? ""
        userDeepgramAPIKey = AppBundleConfiguration.deepgramAPIKey() ?? ""
        userElevenLabsAPIKey = AppBundleConfiguration.elevenLabsAPIKey() ?? ""
        userCartesiaAPIKey = AppBundleConfiguration.cartesiaAPIKey() ?? ""
        codexAgentBaseURL = UserDefaults.standard.string(forKey: "clickyAgentBaseURL") ?? ""
        customProviderModelID = ClickyCodexBackend.configuredCustomProviderModelID()
        cloudTTSBaseURL = AppBundleConfiguration.cloudTTSBaseURL() ?? ""
        cloudTTSModelID = AppBundleConfiguration.cloudTTSModelID() ?? ""
        cloudTTSAPIKey = AppBundleConfiguration.cloudTTSAPIKey() ?? ""
        cloudTTSLanguage = AppBundleConfiguration.cloudTTSLanguage() ?? ""
        cloudTTSVoice = AppBundleConfiguration.cloudTTSVoice() ?? ""
        cloudSTTBaseURL = AppBundleConfiguration.cloudSTTBaseURL() ?? ""
        cloudSTTModelID = AppBundleConfiguration.cloudSTTModelID() ?? ""
        cloudSTTAPIKey = AppBundleConfiguration.cloudSTTAPIKey() ?? ""
        localEndpointTTSBaseURL = AppBundleConfiguration.localEndpointTTSBaseURL() ?? ""
        localEndpointTTSModelID = AppBundleConfiguration.localEndpointTTSModelID() ?? ""
        localEndpointSTTBaseURL = AppBundleConfiguration.localEndpointSTTBaseURL() ?? ""
        localEndpointSTTModelID = AppBundleConfiguration.localEndpointSTTModelID() ?? ""
        isEndpointLocked = true
        isTTSMethodLocked = true
        isSTTMethodLocked = true
        isWakeWordLocked = true
        wakeWordDraft = companionManager.wakeWordPhrase
        appliedWakeWordPhrase = companionManager.wakeWordPhrase
        appliedEndpointBaseURL = codexAgentBaseURL
        appliedEndpointModelID = customProviderModelID
        appliedEndpointAPIKey = customEndpointAPIKey
        draftReasoningEffort = companionManager.selectedReasoningEffort
        appliedReasoningEffort = companionManager.selectedReasoningEffort
        draftTTSProvider = visibleTTSSource(companionManager.selectedTTSProvider)
        appliedTTSProvider = draftTTSProvider
        appliedTTSLocalBaseURL = localEndpointTTSBaseURL
        appliedTTSLocalModelID = localEndpointTTSModelID
        appliedTTSCloudBaseURL = cloudTTSBaseURL
        appliedTTSCloudModelID = cloudTTSModelID
        appliedTTSCloudAPIKey = cloudTTSAPIKey
        appliedTTSCloudLanguage = cloudTTSLanguage
        appliedTTSCloudVoice = cloudTTSVoice
        draftTranscriptionProviderID = visibleSTTSource(selectedTranscriptionProviderID)
        appliedSTTProvider = draftTranscriptionProviderID
        appliedSTTLocalBaseURL = localEndpointSTTBaseURL
        appliedSTTLocalModelID = localEndpointSTTModelID
        appliedSTTCloudBaseURL = cloudSTTBaseURL
        appliedSTTCloudModelID = cloudSTTModelID
        appliedSTTCloudAPIKey = cloudSTTAPIKey
    }

    private var settingsSearchResults: [KlickSettingsSearchEntry] {
        let query = settingsSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return Array(
            Self.settingsSearchIndex.filter { entry in
                if !KlickHarnessAccess.showsHarnessSettings,
                   entry.section == .agents || entry.title == "MCP servers" {
                    return false
                }
                return entry.title.localizedCaseInsensitiveContains(query)
                    || entry.keywords.contains { $0.localizedCaseInsensitiveContains(query) }
            }
            .prefix(8)
        )
    }

    private func scheduleAutoJumpIfUniqueMatch(scrollProxy: ScrollViewProxy) {
        settingsSearchAutoJumpTask?.cancel()
        settingsSearchAutoJumpTask = nil

        let matches = settingsSearchResults
        guard matches.count == 1, let onlyMatch = matches.first else { return }

        settingsSearchAutoJumpTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            let latestMatches = settingsSearchResults
            guard latestMatches.count == 1, latestMatches.first?.id == onlyMatch.id else { return }
            jumpToSettingsSearchEntry(onlyMatch, scrollProxy: scrollProxy)
        }
    }

    private func jumpToSettingsSearchEntry(_ entry: KlickSettingsSearchEntry, scrollProxy: ScrollViewProxy) {
        settingsSearchAutoJumpTask?.cancel()
        settingsSearchAutoJumpTask = nil

        let targetID = entry.id
        selectedSection = entry.section
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(.easeInOut(duration: 0.35)) {
                scrollProxy.scrollTo(targetID, anchor: .top)
            }
        }
    }

    private func sidebar(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: {
                    companionManager.returnToChatFromSettings()
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                            .font(appUIFont(size: subtextFontSize, weight: .semibold))
                        Text("Back to chat")
                            .font(appUIFont(size: bodyFontSize - 1, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("Close Settings and show the chat")
                .accessibilityLabel("Back to chat")

                Text("Klick")
                    .font(appUIFont(size: bodyFontSize + 5, weight: .semibold))
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(appUIFont(size: subtextFontSize, weight: .medium))
                    .foregroundColor(.secondary)
                TextField("Search settings", text: $settingsSearchText)
                    .textFieldStyle(.plain)
                    .font(appUIFont(size: bodyFontSize - 1, weight: .regular))
                    .onSubmit {
                        if let first = settingsSearchResults.first {
                            jumpToSettingsSearchEntry(first, scrollProxy: scrollProxy)
                        }
                    }
                if !settingsSearchText.isEmpty {
                    Button {
                        settingsSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .padding(.horizontal, 8)
            .padding(.bottom, 6)

            if !settingsSearchResults.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(settingsSearchResults) { entry in
                        Button {
                            jumpToSettingsSearchEntry(entry, scrollProxy: scrollProxy)
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title)
                                    .font(appUIFont(size: bodyFontSize - 1, weight: .medium))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text(entry.section.title)
                                    .font(appUIFont(size: subtextFontSize, weight: .regular))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }

            ForEach(KlickSettingsSection.allCases) { section in
                if section != .agents || KlickHarnessAccess.showsHarnessSettings {
                    Button {
                        selectedSection = section
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: section.systemImageName)
                                .font(appUIFont(size: bodyFontSize + 1, weight: .medium))
                                .frame(width: 20)
                            Text(section.title)
                                .font(appUIFont(size: bodyFontSize, weight: .medium))
                            Spacer()
                        }
                        .foregroundColor(selectedSection == section ? .primary : .secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selectedSection == section ? Color.accentColor.opacity(0.18) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(section.title)
                    .klickTourAnchor(section.tourSidebarAnchor)
                    .padding(.horizontal, 8)
                    .klickTutorialAnchor(.sidebar, isActive: selectedSection == section)
                }
            }

            Spacer()
        }
        .frame(width: 190)
        .glassEffect(
            .regular.tint(DS.Colors.accent.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .padding(8)
    }

    private var sectionHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(selectedSection.title)
                .font(appUIFont(size: titleFontSize, weight: .semibold))
            Text(sectionSubtitle)
                .font(appUIFont(size: bodyFontSize, weight: .regular))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sectionSubtitle: String {
        switch selectedSection {
        case .basic:
            return "Everyday voice controls and in-app computer use."
        case .appearance:
            return "Theme, glass, typography, and the cursor buddy."
        case .models:
            return "Choose your main, speaking (TTS), and listening (STT) models."
        case .agents:
            return "Specialist agents, scheduled prompts, and Agent Mode defaults."
        case .integrations:
            return "Google Workspace, MCP servers, and connected external services."
        case .system:
            return "macOS access permissions, logs, and utilities."
        }
    }

    private var liquidGlassPreview: some View {
        ZStack {
            LinearGradient(
                colors: [
                    DS.Colors.accent.opacity(0.34),
                    Color.white.opacity(0.16 + glassFrosting * 0.18),
                    Color.black.opacity(0.18)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .blur(radius: 0.4 + glassFrosting * 2.4)

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill((DS.Colors.isDarkMode ? Color.black : Color.white).opacity(glassOpacity * 0.18))

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.10 + glassFrosting * 0.30), lineWidth: 1)

            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(appUIFont(size: bodyFontSize + 3, weight: .semibold))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Live glass preview")
                        .font(appUIFont(size: bodyFontSize, weight: .semibold))
                    Text("Opacity and frosting update immediately here and on Klick panels.")
                        .font(appUIFont(size: subtextFontSize, weight: .regular))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(14)
        }
        .frame(height: 78)
        .glassEffect(
            .regular.tint(DS.Colors.accent.opacity(0.04 + glassOpacity * 0.04 + glassFrosting * 0.10)),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private var selectedPanel: some View {
        switch selectedSection {
        case .basic:
            basicPanel
        case .appearance:
            appearancePanel
        case .models:
            modelsPanel
        case .agents:
            agentsPanel
        case .integrations:
            integrationsPanel
        case .system:
            systemPanel
        }
    }

    private var basicPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            voiceRouteOverview

            settingsGroup("Voice controls") {
                LazyVGrid(columns: settingsOptionColumns(2), spacing: 8) {
                    ForEach(KlickVoiceActivationMode.allCases) { mode in
                        optionButton(
                            title: mode.label,
                            subtitle: mode == .alwaysWakeWord ? "\(wakeWordManager.wakePhrase) stays armed" : mode.subtitle,
                            isSelected: companionManager.voiceActivationMode == mode,
                            action: { companionManager.setVoiceActivationMode(mode) }
                        )
                    }
                }
                .padding(14)
                .klickTutorialAnchor(.voiceControls)

                if companionManager.voiceActivationMode == .alwaysWakeWord {
                    editableFieldRow(
                        title: "Wake word",
                        subtitle: "Say this phrase to start talking without the keys.",
                        systemImageName: "waveform.badge.mic"
                    ) {
                        TextField(KlickWakeWordManager.defaultWakePhrase, text: $wakeWordDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular))
                            .focused($focusedEditGroup, equals: .wakeWord)
                            .disabled(isWakeWordLocked)
                    }

                    HStack(spacing: 8) {
                        Spacer()
                        Button("Edit") {
                            isWakeWordLocked = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!isWakeWordLocked)
                        Button("Apply") {
                            applyWakeWordDraft()
                        }
                        .modifier(KlickApplyButtonAppearance(isActive: !isWakeWordLocked && wakeWordDraftHasChanges))
                        .disabled(isWakeWordLocked || !wakeWordDraftHasChanges)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    if !companionManager.hasSpeechRecognitionPermission {
                        permissionRow(
                            title: "Speech Recognition",
                            statusText: "Klick needs it to hear the wake word.",
                            isGranted: false,
                            actionTitle: "Grant",
                            action: { companionManager.requestSpeechRecognitionPermission() }
                        )
                    }
                }

                if let wakeWordError = wakeWordManager.lastErrorMessage,
                   !wakeWordError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    warningRow(
                        title: "Wake-word listener",
                        subtitle: wakeWordError
                    )
                }

                valueRow(
                    title: "Current transcription",
                    subtitle: companionManager.buddyDictationManager.transcriptionProviderDisplayName,
                    systemImageName: "waveform"
                )

                if let transcriptionError = companionManager.buddyDictationManager.lastErrorMessage,
                   !transcriptionError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    warningRow(
                        title: "Transcription error",
                        subtitle: transcriptionError
                    )
                }

                HStack(spacing: 12) {
                    rowIcon("bubble.left.and.text.bubble.right")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Klick answers")
                            .font(appUIFont(size: bodyFontSize, weight: .medium))
                        Text("Typed questions get a written answer, spoken questions get a spoken answer.")
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $answerModeRawValue) {
                        ForEach(KlickAnswerMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 210)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                editableFieldRow(
                    title: "Klick volume",
                    subtitle: "Controls spoken reply playback without changing macOS system volume.",
                    systemImageName: "speaker.wave.2"
                ) {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { openClickyVoicePlaybackVolume },
                                set: { openClickyVoicePlaybackVolume = min(max($0, 0.0), 1.0) }
                            ),
                            in: 0...1
                        )
                        Text("\(Int((openClickyVoicePlaybackVolume * 100).rounded()))%")
                            .clickyInterfaceFont(size: 12, weight: .medium, design: .monospaced)
                            .foregroundColor(.secondary)
                            .frame(width: 42, alignment: .trailing)
                    }
                }

                toggleRow(
                    title: "Caption every spoken response",
                    subtitle: "Shows Klick's spoken reply beside the cursor while voice playback runs.",
                    systemImageName: "captions.bubble",
                    isOn: $voiceResponseCaptionsEnabled
                )

                toggleRow(
                    title: "Circle while talking",
                    subtitle: "Hold push-to-talk and move the mouse around something while speaking — no click, no drag. On release, the region goes with your instruction to voice and Agent Mode.",
                    systemImageName: "pencil.tip.crop.circle",
                    isOn: $circleWhileTalkingEnabled
                )

                if circleWhileTalkingEnabled {
                    toggleRow(
                        title: "Click and drag to draw",
                        subtitle: "Off (default): any mouse movement while holding the key draws the selection. On: only a click-and-drag draws.",
                        systemImageName: "hand.draw",
                        isOn: $circleWhileTalkingRequireClick
                    )
                }

                actionRow(title: "Test caption playback", systemImageName: "play.circle") {
                    companionManager.testVoiceResponseCaptionPlayback()
                }

                actionRow(title: "Restart tutorial", systemImageName: "sparkles") {
                    companionManager.startKlickTour()
                }
            }
            .klickTourAnchor(.settingsVoiceSection)

            settingsGroup("Companion") {
                toggleRow(
                    title: "Show Klick cursor",
                    subtitle: "Keeps the cursor companion visible and ready for push-to-talk.",
                    systemImageName: "cursorarrow",
                    isOn: Binding(
                        get: { companionManager.isClickyCursorEnabled },
                        set: { companionManager.setClickyCursorEnabled($0) }
                    )
                )

                toggleRow(
                    title: "Let Klick change its own settings",
                    subtitle: "When on, Klick can change its own settings, for example the cursor colour, when you ask. When off, it only tells you where a setting is.",
                    systemImageName: "slider.horizontal.3",
                    isOn: Binding(
                        get: { companionManager.isSelfSettingsChangeEnabled },
                        set: { companionManager.setSelfSettingsChangeEnabled($0) }
                    )
                )
            }

            computerUsePanel
        }
    }

    private var appearancePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("Theme & glass") {
                editableFieldRow(
                    title: "Glass tint strength",
                    subtitle: "How strongly the glass is tinted. The blur stays the same.",
                    systemImageName: "eyedropper"
                ) {
                    HStack(spacing: 10) {
                        Slider(value: $glassOpacity, in: 0.1...1.0, step: 0.05)
                        Text("\(Int((glassOpacity * 100).rounded()))%")
                            .font(appUIFont(size: subtextFontSize, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                editableFieldRow(
                    title: "Glass frosting",
                    subtitle: "How frosted Klick's glass surfaces look.",
                    systemImageName: "sparkles"
                ) {
                    HStack(spacing: 10) {
                        Slider(value: $glassFrosting, in: 0.0...1.0, step: 0.05)
                        Text("\(Int((glassFrosting * 100).rounded()))%")
                            .font(appUIFont(size: subtextFontSize, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                liquidGlassPreview
            }
            .klickTourAnchor(.settingsAppearanceSection)

            settingsGroup("Typography") {
                Picker("App font", selection: $appFontRawValue) {
                    ForEach(KlickResponseCaptionFont.allCases) { appFont in
                        Text(appFont.label).tag(appFont.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                editableFieldRow(
                    title: "Interface text size",
                    subtitle: "Scales Klick labels and messages in four steps.",
                    systemImageName: "textformat.size"
                ) {
                    Picker("Interface text size", selection: $interfaceTextSizeRawValue) {
                        ForEach(KlickInterfaceTextSize.allCases) { size in
                            Text(size.label).tag(size.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                toggleRow(
                    title: "Bold interface text",
                    subtitle: "Makes normal Klick labels and messages use a stronger weight.",
                    systemImageName: "bold",
                    isOn: $appBoldTextEnabled
                )
            }

            settingsGroup("Cursor appearance") {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Pick Klick’s cursor buddy and accent color. Pets ignore the color tint, but the accent still drives glows, buttons, and task badges.")
                        .font(appUIFont(size: subtextFontSize, weight: .regular))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                        cursorAvatarButton(.triangleFilled, label: "Triangle")
                        cursorAvatarButton(.triangleOutline, label: "Outline")
                        ForEach(petLibrary.pets) { pet in
                            cursorPetButton(pet)
                        }
                        if petLibrary.pets.isEmpty {
                            emptyPetLibraryTile
                        }
                    }

                    Divider()
                        .opacity(0.45)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                        ForEach([ClickyAccentTheme.rose, .blue, .amber, .mint, .white]) { accentTheme in
                            cursorColorButton(accentTheme)
                        }
                    }

                    Divider()
                        .opacity(0.45)

                    openPetsCatalogSection
                }
                .padding(14)
            }
        }
    }

    private var localMLXAudioServerStateColor: Color {
        switch localMLXAudioServerController.state {
        case .running:
            return .green
        case .starting:
            return .orange
        case .failed:
            return .red
        case .stopped:
            return .secondary.opacity(0.55)
        }
    }

    private var localVoiceServerGroup: some View {
        settingsGroup("Local voice server") {
            HStack(alignment: .center, spacing: 12) {
                Circle()
                    .fill(localMLXAudioServerStateColor)
                    .frame(width: 9, height: 9)
                    .frame(width: 20, alignment: .center)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Server: \(localMLXAudioServerController.state.displayLabel)")
                        .font(appUIFont(size: bodyFontSize, weight: .medium))
                    Text(localMLXAudioServerController.statusDetail)
                        .font(appUIFont(size: subtextFontSize, weight: .regular))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(localMLXAudioServerController.processIdentitySummary)
                        .clickyInterfaceFont(size: max(10, subtextFontSize), design: .monospaced)
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }

                Spacer()

                HStack(spacing: 8) {
                    if localMLXAudioServerController.state.isStarting {
                        ProgressView()
                            .controlSize(.small)
                    }

                    if localMLXAudioServerController.hasPendingConfigurationChanges {
                        Button("Restart") {
                            companionManager.restartLocalAudioServer()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if localMLXAudioServerController.state.isRunning || localMLXAudioServerController.state.isStarting {
                        Button("Stop") {
                            companionManager.stopLocalAudioServer()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button("Start") {
                            companionManager.startLocalAudioServer()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            if let failureMessage = localMLXAudioServerController.state.failureMessage {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .clickyInterfaceFont(size: 13, weight: .semibold)
                            .foregroundColor(.orange)
                        Text("Server error")
                            .font(appUIFont(size: bodyFontSize, weight: .medium))
                    }

                    if failureMessage.contains("\n") {
                        ScrollView {
                            Text(failureMessage)
                                .clickyInterfaceFont(size: max(10, subtextFontSize), design: .monospaced)
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 180)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                    } else {
                        Text(failureMessage)
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            valueRow(
                title: "Server log",
                subtitle: localMLXAudioServerController.resolvedLogPath,
                systemImageName: "doc.text",
                openPath: localMLXAudioServerController.resolvedLogPath
            )

            textFieldRow(
                title: "Python path (built-in server)",
                subtitle: "Only for Klick's built-in voice server. Default: ~/clicky-audio/.venv/bin/python, fallback: ~/clicky-audio/venv/bin/python. Not needed when another local voice service runs at the address below.",
                systemImageName: "terminal",
                placeholder: AppBundleConfiguration.defaultLocalAudioPythonPrimaryDisplayPath,
                text: Binding(
                    get: { localAudioPythonPath },
                    set: {
                        localAudioPythonPath = $0
                        companionManager.setLocalAudioPythonPath($0)
                    }
                )
            )

            editableFieldRow(
                title: "Host and port",
                subtitle: "Where the local voice service listens (default: 127.0.0.1:8010). Current: \(AppBundleConfiguration.localAudioBaseURL())",
                systemImageName: "server.rack"
            ) {
                HStack(spacing: 8) {
                    TextField(
                        AppBundleConfiguration.defaultLocalAudioHost,
                        text: Binding(
                            get: { localAudioHost },
                            set: {
                                localAudioHost = $0
                                companionManager.setLocalAudioHost($0)
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular))

                    Text(":")
                        .font(appUIFont(size: bodyFontSize, weight: .medium))
                        .foregroundColor(.secondary)

                    TextField(
                        String(AppBundleConfiguration.defaultLocalAudioPort),
                        text: Binding(
                            get: { localAudioPort },
                            set: {
                                localAudioPort = $0
                                companionManager.setLocalAudioPort($0)
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .clickyInterfaceFont(size: max(11, bodyFontSize - 1), design: .monospaced)
                    .frame(width: 86)
                }
            }
        }
        .onAppear {
            companionManager.localMLXAudioServerController.recheckIfServerIsRunning()
            scheduleLocalAudioCatalogRefresh(debounced: false)
            refreshLocalTTSVoiceSampleInfo()
        }
        .onDisappear {
            localAudioCatalogRefreshTask?.cancel()
            localAudioVoicesRefreshTask?.cancel()
            localAudioCatalogRefreshTask = nil
            localAudioVoicesRefreshTask = nil
            isLoadingLocalAudioCatalog = false
        }
        .onChange(of: localAudioHost) { _, _ in
            scheduleLocalAudioCatalogRefresh(debounced: true)
        }
        .onChange(of: localAudioPort) { _, _ in
            scheduleLocalAudioCatalogRefresh(debounced: true)
        }
        .onChange(of: localMLXAudioServerController.state.isRunning) { _, isRunning in
            if isRunning {
                scheduleLocalAudioCatalogRefresh(debounced: false)
            }
        }
        .onChange(of: localAudioTTSModelID) { _, newModelID in
            scheduleLocalAudioVoicesRefresh(for: newModelID, debounced: isUsingCustomLocalTTSModel)
            refreshLocalTTSVoiceSampleInfo()
        }
        .onChange(of: localAudioTTSVoice) { _, _ in
            refreshLocalTTSVoiceSampleInfo()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            companionManager.localMLXAudioServerController.recheckIfServerIsRunning()
            scheduleLocalAudioCatalogRefresh(debounced: false)
        }
    }

    @ViewBuilder
    private var localVoiceTTSSettingsRows: some View {
        dropdownRow(
            title: "TTS model ID",
            subtitle: "The model that reads text aloud.",
            systemImageName: "speaker.wave.2",
            selection: localAudioTTSModelID,
            options: localAudioTTSModelOptions,
            customPrompt: "Custom model ID…",
            customPlaceholder: AppBundleConfiguration.defaultLocalAudioTTSModelID,
            isCustomEntry: $isUsingCustomLocalTTSModel,
            isLoading: isLoadingLocalAudioCatalog,
            footerNote: localAudioModelFooterNote(hasDiscoveredOptions: !localAudioTTSModelOptions.isEmpty)
        ) { newValue in
            localAudioTTSModelID = newValue
            companionManager.setLocalAudioTTSModelID(newValue)
        }

        dropdownRow(
            title: "TTS voice (optional)",
            subtitle: "Pick a preset voice of the model. \"Model default\" uses the voice built into the model.",
            systemImageName: "person.wave.2",
            selection: localAudioTTSVoice,
            options: localAudioVoiceIDs,
            emptyOptionTitle: "Model default (no voice)",
            customPrompt: "Custom voice…",
            customPlaceholder: "Optional voice name",
            isCustomEntry: $isUsingCustomLocalTTSVoice
        ) { newValue in
            localAudioTTSVoice = newValue
            companionManager.setLocalAudioTTSVoice(newValue)
        }

        actionRow(
            title: isTestingLocalTTS
                ? (localTTSVoiceSampleInfo == nil ? "Building voice sample..." : "Playing voice sample...")
                : (localTTSVoiceSampleInfo == nil ? "Create voice sample" : "Play voice sample"),
            systemImageName: localTTSVoiceSampleInfo == nil ? "waveform.circle" : "play.circle"
        ) {
            runLocalAudioVoiceSample(regenerate: false)
        }
        .disabled(isTestingLocalTTS)

        actionRow(
            title: "New sample",
            systemImageName: "arrow.clockwise.circle"
        ) {
            runLocalAudioVoiceSample(regenerate: true)
        }
        .disabled(isTestingLocalTTS)

        if let localTTSVoiceSampleInfo {
            valueRow(
                title: "Voice sample saved",
                subtitle: localTTSVoiceSampleInfo,
                systemImageName: "checkmark.circle",
                openPath: companionManager.localAudioVoiceSampleFolderPath()
            )
        }

        if let localTTSTestMessage {
            if localTTSTestSucceeded == true {
                valueRow(
                    title: "Voice sample",
                    subtitle: localTTSTestMessage,
                    systemImageName: "speaker.wave.2.circle"
                )
            } else {
                warningRow(
                    title: "Voice sample failed",
                    subtitle: localTTSTestMessage
                )
            }
        }
    }

    @ViewBuilder
    private var localVoiceSTTSettingsRows: some View {
        dropdownRow(
            title: "STT model ID",
            subtitle: "The model that turns speech into text.",
            systemImageName: "waveform.badge.mic",
            selection: localAudioSTTModelID,
            options: localAudioSTTModelOptions,
            customPrompt: "Custom model ID…",
            customPlaceholder: AppBundleConfiguration.defaultLocalAudioSTTModelID,
            isCustomEntry: $isUsingCustomLocalSTTModel,
            isLoading: isLoadingLocalAudioCatalog,
            footerNote: localAudioModelFooterNote(hasDiscoveredOptions: !localAudioSTTModelOptions.isEmpty)
        ) { newValue in
            localAudioSTTModelID = newValue
            companionManager.setLocalAudioSTTModelID(newValue)
        }

        actionRow(
            title: isTestingLocalSTT ? "Testing STT..." : "Test STT",
            systemImageName: "waveform"
        ) {
            runLocalAudioSTTTest()
        }
        .disabled(isTestingLocalSTT)

        if let localSTTTestMessage {
            if localSTTTestSucceeded == true {
                valueRow(
                    title: "STT test succeeded",
                    subtitle: localSTTTestMessage,
                    systemImageName: "checkmark.circle"
                )
            } else {
                warningRow(
                    title: "STT test failed",
                    subtitle: localSTTTestMessage
                )
            }
        }
    }

    private var localAudioTTSModelOptions: [String] {
        localAudioModelIDs.filter { LocalMLXAudioCatalog.supportsTTS($0) }
    }

    private var localAudioSTTModelOptions: [String] {
        localAudioModelIDs.filter { LocalMLXAudioCatalog.supportsSTT($0) }
    }

    private func localAudioModelFooterNote(hasDiscoveredOptions: Bool) -> String? {
        guard !isLoadingLocalAudioCatalog, !localAudioCatalogServerReachable else {
            return nil
        }
        if hasDiscoveredOptions {
            return "Server not reachable — showing models found on this Mac only."
        }
        return "Server not reachable — no local models found."
    }

    private func scheduleLocalAudioCatalogRefresh(debounced: Bool) {
        localAudioCatalogRefreshTask?.cancel()
        localAudioCatalogRefreshTask = Task {
            if debounced {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
            }
            await refreshLocalAudioCatalog()
        }
    }

    private func scheduleLocalAudioVoicesRefresh(for modelID: String, debounced: Bool) {
        localAudioVoicesRefreshTask?.cancel()
        localAudioVoicesRefreshTask = Task {
            if debounced {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
            }
            await refreshLocalAudioVoices(for: modelID)
        }
    }

    private func refreshLocalAudioCatalog() async {
        isLoadingLocalAudioCatalog = true
        let requestedTTSModelID = localAudioTTSModelID
        async let modelsResult = LocalMLXAudioCatalog.modelIDs()
        async let voicesResult = LocalMLXAudioCatalog.voiceIDs(forModel: requestedTTSModelID)
        let (models, voices) = await (modelsResult, voicesResult)
        guard !Task.isCancelled else { return }
        localAudioModelIDs = models.ids
        localAudioCatalogServerReachable = models.serverReachable
        if localAudioTTSModelID == requestedTTSModelID {
            localAudioVoiceIDs = voices
        }
        isLoadingLocalAudioCatalog = false
    }

    private func refreshLocalAudioVoices(for modelID: String) async {
        let voices = await LocalMLXAudioCatalog.voiceIDs(forModel: modelID)
        guard !Task.isCancelled else { return }
        if localAudioTTSModelID == modelID {
            localAudioVoiceIDs = voices
        }
    }

    private func runLocalAudioVoiceSample(regenerate: Bool) {
        guard !isTestingLocalTTS else { return }
        isTestingLocalTTS = true
        localTTSTestMessage = nil
        localTTSTestSucceeded = nil
        Task {
            let result = await companionManager.playOrCreateLocalAudioVoiceSample(regenerate: regenerate)
            await MainActor.run {
                isTestingLocalTTS = false
                switch result {
                case .success(let summary):
                    localTTSTestSucceeded = true
                    localTTSTestMessage = summary
                case .failure(let error):
                    localTTSTestSucceeded = false
                    localTTSTestMessage = error.localizedDescription
                }
                refreshLocalTTSVoiceSampleInfo()
            }
        }
    }

    private func refreshLocalTTSVoiceSampleInfo() {
        localTTSVoiceSampleInfo = companionManager.localAudioVoiceSampleInfo()
    }

    private func runLocalAudioSTTTest() {
        guard !isTestingLocalSTT else { return }
        isTestingLocalSTT = true
        localSTTTestMessage = nil
        localSTTTestSucceeded = nil
        Task {
            let result = await companionManager.testLocalAudioSTT()
            await MainActor.run {
                isTestingLocalSTT = false
                switch result {
                case .success(let summary):
                    localSTTTestSucceeded = true
                    localSTTTestMessage = summary
                case .failure(let error):
                    localSTTTestSucceeded = false
                    localSTTTestMessage = error.localizedDescription
                }
            }
        }
    }

    private var selectedVoiceModelOption: KlickModelOption {
        let modelOption = KlickModelCatalog.voiceResponseModel(withID: companionManager.selectedModel)
        if KlickModelCatalog.isSpeechModelID(modelOption.id) {
            return KlickModelCatalog.voiceAnalysisModel(withID: modelOption.id)
        }
        return modelOption
    }

    private var isRealtimeVoiceRoute: Bool {
        false
    }

    private var isDeepgramVoiceAgentRoute: Bool {
        false
    }

    private var isLocalVoiceRoute: Bool {
        true
    }

    private var shouldShowLocalListeningControls: Bool {
        false
    }

    private var shouldShowTranscriptionProviderControls: Bool {
        true
    }

    private var shouldShowPlaybackProviderControls: Bool {
        true
    }

    private var visibleTranscriptionProviders: [BuddyTranscriptionProviderID] {
        BuddyTranscriptionProviderFactory.providerIDsForSelectionGrid()
    }

    private var visiblePlaybackProviders: [KlickTTSProvider] {
        [.mainModel, .cloud, .localEndpoint, .systemVoice]
    }

    private func visibleTTSSource(_ provider: KlickTTSProvider) -> KlickTTSProvider {
        if visiblePlaybackProviders.contains(provider) { return provider }
        return .systemVoice
    }

    private func visibleSTTSource(_ provider: BuddyTranscriptionProviderID) -> BuddyTranscriptionProviderID {
        if visibleTranscriptionProviders.contains(provider) { return provider }
        return .appleSpeech
    }

    private var selectedTranscriptionProviderID: BuddyTranscriptionProviderID {
        BuddyTranscriptionProviderID(rawValue: companionManager.buddyDictationManager.transcriptionProviderID)
            ?? .appleSpeech
    }

    private var shouldShowOpenAIKey: Bool {
        selectedVoiceModelOption.provider == .openAI
    }

    private var shouldShowListeningProviderSecrets: Bool {
        false
    }

    private var shouldShowPlaybackProviderSecrets: Bool {
        false
    }

    private var shouldShowAssemblyAIKey: Bool {
        false
    }

    private var shouldShowDeepgramKey: Bool {
        false
    }

    private var shouldShowElevenLabsKey: Bool {
        false
    }

    private var shouldShowCartesiaKey: Bool {
        false
    }

    private var shouldShowClaudeKey: Bool {
        selectedVoiceModelOption.provider == .anthropic
            || KlickModelCatalog.computerUseModel(withID: companionManager.selectedComputerUseModel).provider == .anthropic
    }

    private var shouldShowCoreProviderKeys: Bool {
        shouldShowOpenAIKey || shouldShowClaudeKey
    }

    private var voiceRouteOverview: some View {
        settingsGroup("Voice route") {
            LazyVGrid(columns: settingsOptionColumns(3), spacing: 8) {
                voiceRouteStep(
                    title: "Listen",
                    value: voiceRouteListenLabel,
                    systemImageName: "mic"
                )
                voiceRouteStep(
                    title: "Think",
                    value: voiceRouteThinkLabel,
                    systemImageName: "brain.head.profile"
                )
                voiceRouteStep(
                    title: "Speak",
                    value: voiceRouteSpeakLabel,
                    systemImageName: "speaker.wave.2"
                )
            }
            .padding(14)
        }
    }

    private var selectedResponseVoiceModelLabel: String {
        let resolvedID = companionManager.resolvedVoiceResponseModelID(for: companionManager.selectedModel)
        if resolvedID != companionManager.selectedModel {
            return resolvedID
        }
        return KlickModelCatalog.responseVoiceModels.first { $0.id == resolvedID }?.label
            ?? resolvedID
    }

    private var voiceRouteThinkLabel: String {
        return mainModelSource == .cloud ? selectedResponseVoiceModelLabel : "Local"
    }

    private var voiceRouteListenLabel: String {
        if companionManager.isEffectiveLocalMLXAudioSTT { return "Local" }
        if selectedTranscriptionProviderID == .localEndpoint {
            return companionManager.effectiveSTTModelID ?? "Local"
        }
        let displayName = companionManager.buddyDictationManager.transcriptionProviderDisplayName
        if displayName == "Apple Speech" || displayName == "Parakeet" { return "Local" }
        if selectedTranscriptionProviderID == .cloud || selectedTranscriptionProviderID == .mainModel {
            return companionManager.effectiveSTTModelID ?? (companionManager.isMainModelLocal ? "Local" : "Cloud")
        }
        if !displayName.isEmpty { return displayName }
        return selectedTranscriptionProviderID == .mainModel ? voiceRouteThinkLabel : selectedTranscriptionProviderID.label
    }

    private var voiceRouteSpeakLabel: String {
        switch companionManager.effectiveTTSProvider {
        case .localMLXAudio: return "Local"
        case .localEndpoint: return companionManager.effectiveTTSModelID ?? "Local"
        case .cloud: return companionManager.effectiveTTSModelID ?? "Cloud"
        case .mainModel: return voiceRouteThinkLabel
        case .systemVoice: return KlickTTSProvider.systemVoice.displayName
        case .openAIRealtime: return KlickModelCatalog.speechModel(withID: companionManager.selectedSpeechModel).label
        case .elevenLabs, .cartesia, .deepgram, .microsoftEdge: return companionManager.selectedTTSProvider.displayName
        }
    }

    private var openAIRealtimeVoiceSelection: Binding<String> {
        Binding(
            get: {
                userOpenAIRealtimeVoiceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "cedar"
                    : userOpenAIRealtimeVoiceID
            },
            set: {
                userOpenAIRealtimeVoiceID = $0
                companionManager.setOpenAIRealtimeVoiceID($0)
            }
        )
    }

    private var openAIRealtimeVoicePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Realtime voice", selection: openAIRealtimeVoiceSelection) {
                ForEach(Self.openAIRealtimeVoiceIDs, id: \.self) { voiceID in
                    Text(voiceID.capitalized).tag(voiceID)
                }
            }
            Text("Parakeet is local listening/transcription only, so it is not available as an outgoing text-to-speech voice.")
                .font(appUIFont(size: subtextFontSize, weight: .regular))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .pickerStyle(.menu)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private enum MainModelSource {
        case cloud
        case localEndpoint
    }

    private var isCloudVoiceModelActive: Bool {
        let selected = KlickModelCatalog.voiceResponseModel(withID: companionManager.selectedModel)
        return selected.provider == .openAI && !KlickModelCatalog.isSpeechModelID(selected.id)
    }

    private func isLoopbackMainModelURL(_ rawValue: String) -> Bool {
        guard let url = ClickyCodexBackend.validatedWorkerBaseURL(rawValue) else {
            return false
        }
        return ClickyCodexBackend.isLoopbackBaseURL(url)
    }

    private var mainModelSource: MainModelSource {
        let trimmedDraft = codexAgentBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLoopbackMainModelURL(trimmedDraft) {
            return .localEndpoint
        }
        if trimmedDraft.isEmpty && companionManager.isMainModelLocal {
            return .localEndpoint
        }
        return .cloud
    }

    private var isLocalTTSActive: Bool {
        companionManager.shouldUseLocalMLXAudioTTS
    }

    private var isLocalSTTActive: Bool {
        companionManager.isEffectiveLocalMLXAudioSTT
    }

    private var isLocalVoiceServerNeeded: Bool {
        companionManager.isLocalMLXAudioProviderSelected
    }

    private var defaultCloudVoiceModelID: String {
        KlickModelCatalog.voiceResponseModels
            .first { $0.provider == .openAI }?.id
            ?? KlickModelCatalog.voiceResponseModels[0].id
    }

    private func applyTTSMethodSelection() {
        switch draftTTSProvider {
        case .localEndpoint:
            localEndpointTTSBaseURL = localEndpointTTSBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            localEndpointTTSModelID = localEndpointTTSModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        case .cloud:
            cloudTTSBaseURL = cloudTTSBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            cloudTTSModelID = cloudTTSModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            break
        }
        companionManager.setTTSProvider(draftTTSProvider)
        switch draftTTSProvider {
        case .localEndpoint:
            companionManager.setLocalEndpointTTSBaseURL(localEndpointTTSBaseURL)
            companionManager.setLocalEndpointTTSModelID(localEndpointTTSModelID)
        case .cloud:
            companionManager.setCloudTTSBaseURL(cloudTTSBaseURL)
            companionManager.setCloudTTSModelID(cloudTTSModelID)
            companionManager.setCloudTTSAPIKey(cloudTTSAPIKey)
            companionManager.setCloudTTSLanguage(cloudTTSLanguage)
            companionManager.setCloudTTSVoice(cloudTTSVoice)
        default:
            break
        }
        appliedTTSProvider = draftTTSProvider
        appliedTTSLocalBaseURL = localEndpointTTSBaseURL
        appliedTTSLocalModelID = localEndpointTTSModelID
        appliedTTSCloudBaseURL = cloudTTSBaseURL
        appliedTTSCloudModelID = cloudTTSModelID
        appliedTTSCloudAPIKey = cloudTTSAPIKey
        appliedTTSCloudLanguage = cloudTTSLanguage
        appliedTTSCloudVoice = cloudTTSVoice
        isTTSMethodLocked = true
        focusedEditGroup = nil
        let manager = companionManager
        DispatchQueue.main.async {
            manager.syncLocalMLXAudioServerLifecycle(stopReason: "voice_method_applied")
        }
        localVoiceAvailability.refresh()
    }

    @MainActor
    private func refreshCloudTTSVoiceCatalog(forceRefresh: Bool = false) {
        let modelID = cloudTTSModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty else {
            cloudTTSVoiceOptions = []
            return
        }
        let trimmedBase = cloudTTSBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURLString = trimmedBase.isEmpty
            ? OpenAIEndpointResolver.resolve(modelID: companionManager.selectedModel).baseURL.absoluteString
            : trimmedBase
        if !forceRefresh,
           let cached = LocalMLXAudioTTSClient.cachedCloudTTSVoices(
               baseURLString: baseURLString,
               modelID: modelID
           ),
           !cached.isEmpty {
            cloudTTSVoiceOptions = cached
            cloudTTSVoicesReachedEndpoint = true
            cloudTTSVoicesLoading = false
            return
        }
        let apiKey = cloudTTSAPIKey
        cloudTTSVoicesLoading = true
        Task { @MainActor in
            let result = await LocalMLXAudioTTSClient.discoverCloudTTSVoices(
                baseURLString: baseURLString,
                modelID: modelID,
                apiKey: apiKey,
                forceRefresh: forceRefresh
            )
            cloudTTSVoiceOptions = result.voices
            cloudTTSVoicesReachedEndpoint = result.reachedEndpoint
            cloudTTSVoicesLoading = false
        }
    }

    private var cloudTTSLanguageOptions: [String] {
        LocalMLXAudioTTSClient.supportedCloudTTSLanguageCodes.filter { code in
            cloudTTSVoiceOptions.contains { voice in
                LocalMLXAudioTTSClient.cloudTTSVoiceLanguageCode(for: voice) == code
            }
        }
    }

    private var cloudTTSVoiceChoices: [String] {
        guard !cloudTTSLanguage.isEmpty else { return [] }
        var choices = LocalMLXAudioTTSClient.cloudTTSVoices(
            cloudTTSVoiceOptions,
            matchingLanguageCode: cloudTTSLanguage
        )
        if !cloudTTSVoice.isEmpty, !choices.contains(cloudTTSVoice) {
            choices.append(cloudTTSVoice)
        }
        return choices
    }

    private func languageName(for code: String) -> String {
        switch code {
        case "de": return "German"
        case "en": return "English"
        case "ru": return "Russian"
        case "uk": return "Ukrainian"
        case "pl": return "Polish"
        case "es": return "Spanish"
        case "sq": return "Albanian"
        default: return code
        }
    }

    private func applySTTMethodSelection() {
        switch draftTranscriptionProviderID {
        case .localEndpoint:
            localEndpointSTTBaseURL = localEndpointSTTBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            localEndpointSTTModelID = localEndpointSTTModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        case .cloud:
            cloudSTTBaseURL = cloudSTTBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            cloudSTTModelID = cloudSTTModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            break
        }
        companionManager.setVoiceTranscriptionProvider(draftTranscriptionProviderID.rawValue)
        switch draftTranscriptionProviderID {
        case .localEndpoint:
            companionManager.setLocalEndpointSTTBaseURL(localEndpointSTTBaseURL)
            companionManager.setLocalEndpointSTTModelID(localEndpointSTTModelID)
        case .cloud:
            companionManager.setCloudSTTBaseURL(cloudSTTBaseURL)
            companionManager.setCloudSTTModelID(cloudSTTModelID)
            companionManager.setCloudSTTAPIKey(cloudSTTAPIKey)
        default:
            break
        }
        appliedSTTProvider = draftTranscriptionProviderID
        appliedSTTLocalBaseURL = localEndpointSTTBaseURL
        appliedSTTLocalModelID = localEndpointSTTModelID
        appliedSTTCloudBaseURL = cloudSTTBaseURL
        appliedSTTCloudModelID = cloudSTTModelID
        appliedSTTCloudAPIKey = cloudSTTAPIKey
        isSTTMethodLocked = true
        focusedEditGroup = nil
        let manager = companionManager
        DispatchQueue.main.async {
            manager.syncLocalMLXAudioServerLifecycle(stopReason: "voice_method_applied")
        }
        localVoiceAvailability.refresh()
    }

    private static func normalizedReasoningEffort(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed.lowercased()
    }

    private var endpointDraftHasChanges: Bool {
        codexAgentBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedEndpointBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            || customProviderModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedEndpointModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            || customEndpointAPIKey != appliedEndpointAPIKey
            || Self.normalizedReasoningEffort(draftReasoningEffort)
            != Self.normalizedReasoningEffort(appliedReasoningEffort)
    }

    private var wakeWordDraftHasChanges: Bool {
        KlickWakeWordManager.normalizedWakePhrase(wakeWordDraft) != appliedWakeWordPhrase
    }

    private var ttsMethodDraftHasChanges: Bool {
        draftTTSProvider != appliedTTSProvider
            || localEndpointTTSBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedTTSLocalBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            || localEndpointTTSModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedTTSLocalModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            || cloudTTSBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedTTSCloudBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            || cloudTTSModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedTTSCloudModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            || cloudTTSAPIKey != appliedTTSCloudAPIKey
            || cloudTTSLanguage != appliedTTSCloudLanguage
            || cloudTTSVoice != appliedTTSCloudVoice
    }

    private var sttMethodDraftHasChanges: Bool {
        draftTranscriptionProviderID != appliedSTTProvider
            || localEndpointSTTBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedSTTLocalBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            || localEndpointSTTModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedSTTLocalModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            || cloudSTTBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedSTTCloudBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            || cloudSTTModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            != appliedSTTCloudModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            || cloudSTTAPIKey != appliedSTTCloudAPIKey
    }

    private func handleEditGroupFocusChange(from oldValue: SettingsEditGroup?, to newValue: SettingsEditGroup?) {
        if oldValue == .mainEndpoint && newValue != .mainEndpoint && !endpointDraftHasChanges {
            isEndpointLocked = true
        }
        if oldValue == .tts && newValue != .tts && !ttsMethodDraftHasChanges {
            isTTSMethodLocked = true
        }
        if oldValue == .stt && newValue != .stt && !sttMethodDraftHasChanges {
            isSTTMethodLocked = true
        }
        if oldValue == .wakeWord && newValue != .wakeWord && !wakeWordDraftHasChanges {
            isWakeWordLocked = true
        }
    }

    private func cancelActiveEdits() {
        guard !isEndpointLocked || !isTTSMethodLocked || !isSTTMethodLocked || !isWakeWordLocked else {
            return
        }
        if !isEndpointLocked {
            codexAgentBaseURL = appliedEndpointBaseURL
            customProviderModelID = appliedEndpointModelID
            customEndpointAPIKey = appliedEndpointAPIKey
            draftReasoningEffort = appliedReasoningEffort
            isEndpointLocked = true
        }
        if !isTTSMethodLocked {
            draftTTSProvider = appliedTTSProvider
            localEndpointTTSBaseURL = appliedTTSLocalBaseURL
            localEndpointTTSModelID = appliedTTSLocalModelID
            cloudTTSBaseURL = appliedTTSCloudBaseURL
            cloudTTSModelID = appliedTTSCloudModelID
            cloudTTSAPIKey = appliedTTSCloudAPIKey
            cloudTTSLanguage = appliedTTSCloudLanguage
            cloudTTSVoice = appliedTTSCloudVoice
            isTTSMethodLocked = true
        }
        if !isSTTMethodLocked {
            draftTranscriptionProviderID = appliedSTTProvider
            localEndpointSTTBaseURL = appliedSTTLocalBaseURL
            localEndpointSTTModelID = appliedSTTLocalModelID
            cloudSTTBaseURL = appliedSTTCloudBaseURL
            cloudSTTModelID = appliedSTTCloudModelID
            cloudSTTAPIKey = appliedSTTCloudAPIKey
            isSTTMethodLocked = true
        }
        if !isWakeWordLocked {
            wakeWordDraft = appliedWakeWordPhrase
            isWakeWordLocked = true
        }
        focusedEditGroup = nil
    }

    private func installEditEscapeMonitor() {
        guard editEscapeMonitor == nil else { return }
        editEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            guard event.keyCode == 53,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  (!isEndpointLocked || !isTTSMethodLocked || !isSTTMethodLocked || !isWakeWordLocked) else {
                return event
            }
            cancelActiveEdits()
            return nil
        }
    }

    private func removeEditEscapeMonitor() {
        if let monitor = editEscapeMonitor {
            NSEvent.removeMonitor(monitor)
            editEscapeMonitor = nil
        }
    }

    private func selectCloudMainModel() {
        let hadLocalURL = isLoopbackMainModelURL(UserDefaults.standard.string(forKey: "clickyAgentBaseURL") ?? "")
        if isLoopbackMainModelURL(codexAgentBaseURL) {
            codexAgentBaseURL = ""
        }
        if hadLocalURL {
            UserDefaults.standard.removeObject(forKey: "clickyAgentBaseURL")
            isEndpointLocked = false
        }
        let previousProvider = KlickModelCatalog.voiceResponseModel(withID: companionManager.selectedModel).provider
        let needsVoiceModelSwitch = !isCloudVoiceModelActive
        if needsVoiceModelSwitch {
            companionManager.setSelectedModel(defaultCloudVoiceModelID)
        }
        if hadLocalURL {
            companionManager.refreshCustomProviderConfiguration(workerBaseURL: ClickyCodexBackend.defaultOpenAIBaseURL)
        } else if !needsVoiceModelSwitch
            || previousProvider == KlickModelCatalog.voiceResponseModel(withID: defaultCloudVoiceModelID).provider {
            companionManager.syncLocalMLXAudioServerLifecycle(fromMainModelSwitch: true)
        }
        triggerReasoningEffortRefresh()
        appliedEndpointBaseURL = codexAgentBaseURL
        appliedEndpointModelID = customProviderModelID
    }

    private func selectLocalEndpointMainModel() {
        let trimmedDraft = codexAgentBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedDraft.isEmpty || !isLoopbackMainModelURL(trimmedDraft) {
            codexAgentBaseURL = "http://127.0.0.1:11434/v1"
        }
        let previousProvider = KlickModelCatalog.voiceResponseModel(withID: companionManager.selectedModel).provider
        let needsVoiceModelSwitch = !isCloudVoiceModelActive
        if needsVoiceModelSwitch {
            companionManager.setSelectedModel(defaultCloudVoiceModelID)
        }
        if !needsVoiceModelSwitch
            || previousProvider == KlickModelCatalog.voiceResponseModel(withID: defaultCloudVoiceModelID).provider {
            companionManager.syncLocalMLXAudioServerLifecycle(fromMainModelSwitch: true)
        }
        triggerReasoningEffortRefresh()
        isEndpointLocked = false
        appliedEndpointBaseURL = codexAgentBaseURL
        appliedEndpointModelID = customProviderModelID
    }

    private func ttsProviderSubtitle(for provider: KlickTTSProvider) -> String {
        switch provider {
        case .localMLXAudio:
            return "Runs on this Mac, e.g. mlx-audio or another local service."
        case .localEndpoint:
            return "Ollama, OMLX or another local server. No API key."
        case .mainModel:
            return "Uses the main model's endpoint and model for speech."
        case .cloud:
            return "Uses your cloud speech model."
        case .systemVoice:
            return "Built-in macOS voice. No server, no API key."
        case .openAIRealtime:
            return "Spoken via OpenAI Realtime."
        case .elevenLabs:
            return "Spoken via ElevenLabs."
        case .cartesia:
            return "Spoken via Cartesia."
        case .deepgram:
            return "Spoken via Deepgram Aura."
        case .microsoftEdge:
            return "Spoken via Microsoft Edge."
        }
    }

    private func sttProviderSubtitle(for provider: BuddyTranscriptionProviderID) -> String {
        switch provider {
        case .localMLXAudio:
            return "Runs on this Mac, e.g. mlx-audio or another local service."
        case .localEndpoint:
            return "Ollama, OMLX or another local server. No API key."
        case .mainModel:
            return "Uses the main model's endpoint and model for listening."
        case .cloud:
            return "Uses your cloud speech model."
        default:
            return provider.subtitle
        }
    }

    private var mainModelVoiceEndpointStatusText: String {
        let resolved = OpenAIEndpointResolver.resolve(modelID: companionManager.selectedModel)
        let host = resolved.baseURL.host ?? resolved.baseURL.absoluteString
        let model = resolved.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelLabel = model.isEmpty ? "the built-in model" : model
        return "Uses \(host) with model \(modelLabel)."
    }

    private var mainModelEndpointGroupTitle: String {
        switch mainModelSource {
        case .cloud:
            return "Cloud endpoint"
        case .localEndpoint:
            return "Local endpoint"
        }
    }

    private var mainModelBaseURLSubtitle: String {
        switch mainModelSource {
        case .cloud:
            return "Address of the custom server. Leave empty to use OpenAI."
        case .localEndpoint:
            return "Address of the local server on this Mac, e.g. Ollama or OMLX. No API key needed."
        }
    }

    private var mainModelBaseURLPlaceholder: String {
        switch mainModelSource {
        case .cloud:
            return "https://api.deepseek.com/v1"
        case .localEndpoint:
            return "http://127.0.0.1:11434/v1"
        }
    }

    private var mainModelIDSubtitle: String {
        switch mainModelSource {
        case .cloud:
            return "Model name the server expects, for example deepseek-flash."
        case .localEndpoint:
            return "Model name the local server expects, e.g. llama3.2. No API key needed."
        }
    }

    private var modelsPanel: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                settingsGroup("Main model") {
                    actionRow(
                        title: "Cloud",
                        systemImageName: mainModelSource == .cloud ? "checkmark.circle" : "circle",
                        subtitle: "OpenAI, DeepSeek or any compatible server."
                    ) {
                        selectCloudMainModel()
                    }
                    .disabled(isEndpointLocked)

                    actionRow(
                        title: "Local",
                        systemImageName: mainModelSource == .localEndpoint ? "checkmark.circle" : "circle",
                        subtitle: "Ollama, OMLX or another local server. No API key."
                    ) {
                        selectLocalEndpointMainModel()
                    }
                    .disabled(isEndpointLocked)
                }
                .klickTutorialAnchor(.voiceModel)
                .klickTourAnchor(.settingsModelGroup)

                settingsGroup(mainModelEndpointGroupTitle) {
                    textFieldRow(
                        title: "Base URL",
                        subtitle: mainModelBaseURLSubtitle,
                        systemImageName: "network",
                        placeholder: mainModelBaseURLPlaceholder,
                        text: Binding(get: { codexAgentBaseURL }, set: { codexAgentBaseURL = $0 }),
                        focusGroup: .mainEndpoint
                    )
                    .disabled(isEndpointLocked)
                    textFieldRow(
                        title: "Model ID",
                        subtitle: mainModelIDSubtitle,
                        systemImageName: "cpu",
                        placeholder: mainModelSource == .cloud ? "deepseek-flash" : "llama3.2",
                        text: Binding(get: { customProviderModelID }, set: { customProviderModelID = $0 }),
                        focusGroup: .mainEndpoint
                    )
                    .disabled(isEndpointLocked)
                    valueRow(title: "Status", subtitle: customEndpointStatusText, systemImageName: "checkmark.circle")
                    if mainModelSource == .cloud {
                        secureFieldRow(
                            title: "API key",
                            subtitle: "Kept on this Mac only. Sent to the address above, or to OpenAI when no address is set.",
                            systemImageName: "key",
                            placeholder: "sk-…",
                            text: Binding(
                                get: { customEndpointAPIKey },
                                set: { newValue in
                                    customEndpointAPIKey = newValue
                                }
                            ),
                            focusGroup: .mainEndpoint
                        )
                        .disabled(isEndpointLocked)
                    }
                }

                reasoningEffortGroup

                HStack(spacing: 8) {
                    Spacer()
                    Button("Edit") {
                        isEndpointLocked = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!isEndpointLocked)
                    Button("Apply") {
                        syncCodexProviderSettings()
                    }
                    .modifier(KlickApplyButtonAppearance(isActive: !isEndpointLocked && endpointDraftHasChanges))
                    .disabled(isEndpointLocked || !endpointDraftHasChanges)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }

            Divider()
                .opacity(0.45)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    settingsGroup("Voice — speak (TTS)") {
                        ForEach(visiblePlaybackProviders) { provider in
                            actionRow(
                                title: provider.displayName,
                                systemImageName: draftTTSProvider == provider ? "checkmark.circle" : "circle",
                                subtitle: ttsProviderSubtitle(for: provider)
                            ) {
                                draftTTSProvider = provider
                            }
                            .disabled(isTTSMethodLocked)
                        }
                    }
                    if draftTTSProvider == .mainModel {
                        Text(mainModelVoiceEndpointStatusText)
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                    if draftTTSProvider == .mainModel,
                       !KlickModelCatalog.isSpeechModelID(OpenAIEndpointResolver.resolve(modelID: companionManager.selectedModel).modelID) {
                        Text("This model has no speech (TTS). Pick a speech model as the Main model, or choose the Mac voice.")
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                    if draftTTSProvider == .localEndpoint && !localVoiceAvailability.ttsReady {
                        Text("No local model connected — Klick speaks with the Mac voice.")
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                }

                if draftTTSProvider == .localEndpoint {
                    settingsGroup("Local TTS endpoint") {
                        textFieldRow(
                            title: "Base URL",
                            subtitle: "Address of the local speech server on this Mac. No API key needed.",
                            systemImageName: "network",
                            placeholder: "http://127.0.0.1:11434/v1",
                            text: Binding(
                                get: { localEndpointTTSBaseURL },
                                set: { newValue in
                                    localEndpointTTSBaseURL = newValue
                                }
                            ),
                            focusGroup: .tts
                        )
                        .disabled(isTTSMethodLocked)
                        textFieldRow(
                            title: "Model ID",
                            subtitle: "Model name the local server expects.",
                            systemImageName: "cpu",
                            placeholder: "tts-1",
                            text: Binding(
                                get: { localEndpointTTSModelID },
                                set: { newValue in
                                    localEndpointTTSModelID = newValue
                                }
                            ),
                            focusGroup: .tts
                        )
                        .disabled(isTTSMethodLocked)
                    }
                }

                if draftTTSProvider == .cloud {
                    settingsGroup("Cloud TTS endpoint") {
                        textFieldRow(
                            title: "Base URL",
                            subtitle: "Address of the cloud speech server. Leave empty to use the main model's address.",
                            systemImageName: "network",
                            placeholder: "https://api.openai.com/v1",
                            text: Binding(
                                get: { cloudTTSBaseURL },
                                set: { newValue in
                                    cloudTTSBaseURL = newValue
                                }
                            ),
                            focusGroup: .tts
                        )
                        .disabled(isTTSMethodLocked)
                        textFieldRow(
                            title: "Model ID",
                            subtitle: "Speech model that speaks the answers. Required.",
                            systemImageName: "cpu",
                            placeholder: "tts-1",
                            text: Binding(
                                get: { cloudTTSModelID },
                                set: { newValue in
                                    cloudTTSModelID = newValue
                                }
                            ),
                            focusGroup: .tts
                        )
                        .disabled(isTTSMethodLocked)
                        secureFieldRow(
                            title: "API key",
                            subtitle: "Kept on this Mac only.",
                            systemImageName: "key",
                            placeholder: "sk-…",
                            text: Binding(
                                get: { cloudTTSAPIKey },
                                set: { newValue in
                                    cloudTTSAPIKey = newValue
                                }
                            ),
                            focusGroup: .tts
                        )
                        .disabled(isTTSMethodLocked)
                        editableFieldRow(
                            title: "Language",
                            subtitle: "Language the voice speaks. Automatic picks a voice for each answer language.",
                            systemImageName: "globe"
                        ) {
                            Picker("", selection: $cloudTTSLanguage) {
                                Text("Automatic").tag("")
                                ForEach(cloudTTSLanguageOptions, id: \.self) { code in
                                    Text(languageName(for: code)).tag(code)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular))
                        }
                        .disabled(isTTSMethodLocked)
                        editableFieldRow(
                            title: "Voice",
                            subtitle: "Voice for the selected language. Automatic picks one from the model's catalog.",
                            systemImageName: "person.wave.2"
                        ) {
                            HStack(spacing: 8) {
                                Picker("", selection: $cloudTTSVoice) {
                                    Text("Automatic").tag("")
                                    ForEach(cloudTTSVoiceChoices, id: \.self) { voice in
                                        Text(voice).tag(voice)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular))
                                .disabled(cloudTTSLanguage.isEmpty)
                                if cloudTTSVoicesLoading {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .disabled(isTTSMethodLocked)
                    }
                    .onAppear {
                        refreshCloudTTSVoiceCatalog()
                    }
                    .onChange(of: cloudTTSLanguage) { _, newValue in
                        if newValue.isEmpty
                            || (!cloudTTSVoice.isEmpty
                                && LocalMLXAudioTTSClient.cloudTTSVoiceLanguageCode(for: cloudTTSVoice) != newValue) {
                            cloudTTSVoice = ""
                        }
                    }
                    if cloudTTSVoiceOptions.isEmpty && !cloudTTSVoicesLoading {
                        Text(
                            !cloudTTSVoicesReachedEndpoint
                                ? "Voices could not be loaded from the endpoint. Fill in Base URL and Model ID, then press Edit again."
                                : "This model reports no voices. Automatic picks the voice."
                        )
                        .font(appUIFont(size: subtextFontSize, weight: .regular))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                    }
                }

                HStack(spacing: 8) {
                    Spacer()
                    Button("Edit") {
                        isTTSMethodLocked = false
                        refreshCloudTTSVoiceCatalog()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!isTTSMethodLocked)
                    Button("Apply") {
                        applyTTSMethodSelection()
                    }
                    .modifier(KlickApplyButtonAppearance(isActive: !isTTSMethodLocked && ttsMethodDraftHasChanges))
                    .disabled(isTTSMethodLocked || !ttsMethodDraftHasChanges)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }

            Divider()
                .opacity(0.45)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    settingsGroup("Voice — listen (STT)") {
                        ForEach(visibleTranscriptionProviders) { provider in
                            actionRow(
                                title: provider.label,
                                systemImageName: draftTranscriptionProviderID == provider ? "checkmark.circle" : "circle",
                                subtitle: sttProviderSubtitle(for: provider)
                            ) {
                                draftTranscriptionProviderID = provider
                            }
                            .disabled(isSTTMethodLocked)
                        }
                    }
                    if draftTranscriptionProviderID == .mainModel {
                        Text(mainModelVoiceEndpointStatusText)
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                    if draftTranscriptionProviderID == .localEndpoint && !localVoiceAvailability.sttReady {
                        Text("No local model connected — Klick listens with the Mac voice.")
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                }

                if draftTranscriptionProviderID == .localEndpoint {
                    settingsGroup("Local STT endpoint") {
                        textFieldRow(
                            title: "Base URL",
                            subtitle: "Address of the local speech server on this Mac. No API key needed.",
                            systemImageName: "network",
                            placeholder: "http://127.0.0.1:11434/v1",
                            text: Binding(
                                get: { localEndpointSTTBaseURL },
                                set: { newValue in
                                    localEndpointSTTBaseURL = newValue
                                }
                            ),
                            focusGroup: .stt
                        )
                        .disabled(isSTTMethodLocked)
                        textFieldRow(
                            title: "Model ID",
                            subtitle: "Model name the local server expects.",
                            systemImageName: "cpu",
                            placeholder: "whisper-1",
                            text: Binding(
                                get: { localEndpointSTTModelID },
                                set: { newValue in
                                    localEndpointSTTModelID = newValue
                                }
                            ),
                            focusGroup: .stt
                        )
                        .disabled(isSTTMethodLocked)
                    }
                }

                if draftTranscriptionProviderID == .cloud {
                    settingsGroup("Cloud STT endpoint") {
                        textFieldRow(
                            title: "Base URL",
                            subtitle: "Address of the cloud speech server. Leave empty to use the main model endpoint.",
                            systemImageName: "network",
                            placeholder: "https://api.openai.com/v1",
                            text: Binding(
                                get: { cloudSTTBaseURL },
                                set: { newValue in
                                    cloudSTTBaseURL = newValue
                                }
                            ),
                            focusGroup: .stt
                        )
                        .disabled(isSTTMethodLocked)
                        textFieldRow(
                            title: "Model ID",
                            subtitle: "Model name the server expects. Leave empty to use the main model.",
                            systemImageName: "cpu",
                            placeholder: "whisper-1",
                            text: Binding(
                                get: { cloudSTTModelID },
                                set: { newValue in
                                    cloudSTTModelID = newValue
                                }
                            ),
                            focusGroup: .stt
                        )
                        .disabled(isSTTMethodLocked)
                        secureFieldRow(
                            title: "API key",
                            subtitle: "Kept on this Mac only. Leave empty to use the main model API key.",
                            systemImageName: "key",
                            placeholder: "sk-…",
                            text: Binding(
                                get: { cloudSTTAPIKey },
                                set: { newValue in
                                    cloudSTTAPIKey = newValue
                                }
                            ),
                            focusGroup: .stt
                        )
                        .disabled(isSTTMethodLocked)
                    }
                }

                HStack(spacing: 8) {
                    Spacer()
                    Button("Edit") {
                        isSTTMethodLocked = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!isSTTMethodLocked)
                    Button("Apply") {
                        applySTTMethodSelection()
                    }
                    .modifier(KlickApplyButtonAppearance(isActive: !isSTTMethodLocked && sttMethodDraftHasChanges))
                    .disabled(isSTTMethodLocked || !sttMethodDraftHasChanges)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
        }
        .onAppear {
            if isEndpointLocked {
                draftReasoningEffort = companionManager.selectedReasoningEffort
                appliedReasoningEffort = companionManager.selectedReasoningEffort
            }
            if isTTSMethodLocked {
                draftTTSProvider = visibleTTSSource(companionManager.selectedTTSProvider)
                appliedTTSProvider = draftTTSProvider
            }
            if isSTTMethodLocked {
                draftTranscriptionProviderID = visibleSTTSource(selectedTranscriptionProviderID)
                appliedSTTProvider = draftTranscriptionProviderID
            }
            localVoiceAvailability.refresh()
            triggerReasoningEffortRefresh()
        }
        .onChange(of: companionManager.selectedModel) { _, _ in
            triggerReasoningEffortRefresh()
        }
        .onDisappear {
            reasoningEffortRefreshTask?.cancel()
            reasoningEffortRefreshTask = nil
        }
    }

    private var reasoningEffortGroup: some View {
        settingsGroup("Reasoning effort") {
            if companionManager.isLoadingReasoningEfforts {
                HStack(spacing: 12) {
                    rowIcon("hourglass")
                        .foregroundColor(.secondary)
                    Text("Loading available levels…")
                        .font(appUIFont(size: bodyFontSize, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .disabled(true)
            } else if !companionManager.availableReasoningEfforts.isEmpty {
                ForEach(companionManager.availableReasoningEfforts, id: \.self) { level in
                    actionRow(
                        title: Self.reasoningEffortLabel(for: level),
                        systemImageName: draftReasoningEffort?.caseInsensitiveCompare(level) == .orderedSame
                            ? "checkmark.circle"
                            : "circle"
                    ) {
                        draftReasoningEffort = level
                    }
                    .disabled(isEndpointLocked)
                }
            } else if companionManager.reasoningEffortDiscoveryFailed {
                HStack(spacing: 12) {
                    rowIcon("exclamationmark.circle")
                        .foregroundColor(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Could not reach endpoint")
                            .font(appUIFont(size: bodyFontSize, weight: .medium))
                            .foregroundColor(.secondary)
                        Text("Server did not respond to GET /v1/models.")
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Retry") {
                        triggerReasoningEffortRefresh(forceRefresh: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            } else {
                HStack(spacing: 12) {
                    rowIcon("minus.circle")
                        .foregroundColor(.secondary)
                    Text("Not available for this model")
                        .font(appUIFont(size: bodyFontSize, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .disabled(true)
            }
        }
    }

    private static func reasoningEffortLabel(for level: String) -> String {
        let trimmed = level.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return level }
        if trimmed.lowercased() == "xhigh" {
            return "Extra high"
        }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    private func triggerReasoningEffortRefresh(
        forceRefresh: Bool = false,
        syncCodexConfigOnFinish: Bool = false
    ) {
        reasoningEffortRefreshTask?.cancel()
        let draftBaseURL: URL?
        let draftModelID: String?
        if mainModelSource == .localEndpoint,
           let validatedLocalURL = ClickyCodexBackend.validatedWorkerBaseURL(codexAgentBaseURL) {
            draftBaseURL = validatedLocalURL
            draftModelID = customProviderModelID
        } else {
            draftBaseURL = nil
            draftModelID = nil
        }
        reasoningEffortRefreshTask = Task { @MainActor in
            _ = await companionManager.resolveReasoningEfforts(
                customBaseURL: draftBaseURL,
                customModelID: draftModelID,
                forceRefresh: forceRefresh
            )
            guard !Task.isCancelled else { return }
            if isEndpointLocked
                || Self.normalizedReasoningEffort(draftReasoningEffort)
                    == Self.normalizedReasoningEffort(appliedReasoningEffort) {
                draftReasoningEffort = companionManager.selectedReasoningEffort
                appliedReasoningEffort = companionManager.selectedReasoningEffort
            }
            if syncCodexConfigOnFinish {
                _ = try? session.syncProviderConfigurationFromCurrentSettings()
            }
        }
    }

    private var appliedCustomEndpointStatusText: String {
        let trimmed = codexAgentBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = ClickyCodexBackend.validatedWorkerBaseURL(trimmed)?.host ?? trimmed
        let modelID = customProviderModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelID.isEmpty ? "the built-in model" : modelID
        return "Applied. Requests go to \(host) with model \(model)."
    }

    private var customEndpointStatusText: String {
        if codexConfigSyncMessage.hasPrefix("Saved to ") {
            return appliedCustomEndpointStatusText
        }
        if codexConfigSyncMessage.hasPrefix("Not saved:") {
            return "Not applied. Enter a full http:// or https:// address, then press Apply."
        }
        if isEndpointLocked {
            return appliedCustomEndpointStatusText
        }
        return "Not applied yet. Enter the address and model, then press Apply."
    }

    private var codexAgentEndpointSummary: String {
        let trimmed = codexAgentBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "OpenAI by default (model: \(session.resolvedModel)). Uses your ChatGPT sign-in unless an OpenAI key is set."
        }
        guard let url = ClickyCodexBackend.validatedWorkerBaseURL(trimmed) else {
            return "Enter a full http:// or https:// address before saving. Agent Mode keeps the previous working setup until then."
        }
        let endpoint = ClickyCodexConfigTemplate(workerBaseURL: url).openAICompatibleEndpoint.absoluteString
        let resolvedModel = ClickyCodexBackend.resolvedModelID(
            for: session.model,
            workerBaseURL: url,
            customModelID: customProviderModelID
        )
        return "Custom server to apply when saving: \(endpoint) (model: \(resolvedModel))"
    }

    private var systemPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            permissionsPanel
            connectionsPanel
        }
    }

    private var permissionsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("Core permissions") {
                permissionRow(
                    title: "Accessibility",
                    isGranted: companionManager.hasAccessibilityPermission,
                    settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                )
                permissionRow(
                    title: "Screen Recording",
                    isGranted: companionManager.hasScreenRecordingPermission,
                    settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
                )
                .klickTutorialAnchor(.screenRecording)
                permissionRow(
                    title: "Screen Content",
                    isGranted: companionManager.hasScreenContentPermission,
                    actionTitle: "Grant",
                    action: { companionManager.requestScreenContentPermission() }
                )
                permissionRow(
                    title: "Microphone",
                    isGranted: companionManager.hasMicrophonePermission,
                    settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
                )
                .klickTutorialAnchor(.microphone)
                permissionRow(
                    title: "Speech Recognition",
                    isGranted: companionManager.hasSpeechRecognitionPermission,
                    actionTitle: "Grant",
                    action: { companionManager.requestSpeechRecognitionPermission() }
                )
                permissionRow(
                    title: "Camera",
                    isGranted: companionManager.hasCameraPermission,
                    settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!
                )
                permissionRow(
                    title: "Full Disk Access",
                    isGranted: companionManager.hasFullDiskAccessPermission,
                    settingsURL: KlickMacPrivacyPermissionProbe.fullDiskAccessSettingsURL
                )
                permissionRow(
                    title: "System Events Automation",
                    statusText: companionManager.hasSystemEventsAutomationPermission ? "Granted for System Events" : "Needs Automation approval",
                    isGranted: companionManager.hasSystemEventsAutomationPermission,
                    settingsURL: KlickMacPrivacyPermissionProbe.automationSettingsURL
                )
                valueRow(
                    title: "System volume commands",
                    subtitle: "Works without any extra macOS permission.",
                    systemImageName: "speaker.wave.2"
                )
            }
            .klickTourAnchor(.settingsPermissionsSection)

            settingsGroup("Control other apps") {
                permissionRow(
                    title: "Control other apps",
                    statusText: controlOtherAppsStatusText,
                    isGranted: controlOtherAppsGranted,
                    actionTitle: "Request",
                    action: { requestControlOtherAppsPermission() }
                )
                permissionRow(
                    title: "Clicking and typing in other apps",
                    statusText: clickingAndTypingReady
                        ? "Ready"
                        : "Needs Control other apps, Accessibility and Screen Recording",
                    isGranted: clickingAndTypingReady,
                    actionTitle: "Open Settings",
                    action: { openPrivacyAndSecuritySettings() }
                )
                valueRow(
                    title: "How do I allow all apps?",
                    subtitle: "Ask Klick — for example: \u{201C}How do I set up Klick\u{2019}s permissions?\u{201D} It explains every step.",
                    systemImageName: "questionmark.circle"
                )
                actionRow(title: "Open Privacy & Security settings", systemImageName: "gearshape.2") {
                    openPrivacyAndSecuritySettings()
                }
            }

            settingsGroup("Desktop notifications") {
                permissionRow(
                    title: "Notifications",
                    statusText: notificationAuthorizationSummary,
                    isGranted: notificationAuthorizationGranted,
                    settingsURL: Self.notificationSettingsURL
                )
                toggleRow(
                    title: "Task-complete notifications",
                    subtitle: "Shows native macOS banners when Klick background agents finish, stop, or are cancelled.",
                    systemImageName: "bell.badge",
                    isOn: Binding(
                        get: { desktopNotificationsEnabled },
                        set: { newValue in
                            desktopNotificationsEnabled = newValue
                            if newValue {
                                KlickDesktopNotificationCenter.shared.requestAuthorizationForUserAction { _ in
                                    refreshNotificationAuthorizationStatus()
                                }
                            }
                        }
                    )
                )
                toggleRow(
                    title: "Task-complete voice",
                    subtitle: "Speaks a short finish summary after a Klick background agent completes. Handoff speech stays separate.",
                    systemImageName: "speaker.wave.2",
                    isOn: $agentCompletionVoiceEnabled
                )
                actionRow(title: "Request notification permission", systemImageName: "bell.badge") {
                    desktopNotificationsEnabled = true
                    KlickDesktopNotificationCenter.shared.requestAuthorizationForUserAction { _ in
                        refreshNotificationAuthorizationStatus()
                    }
                }
                actionRow(title: "Send test notification", systemImageName: "bell") {
                    desktopNotificationsEnabled = true
                    KlickDesktopNotificationCenter.shared.postTestNotification()
                    refreshNotificationAuthorizationStatus()
                }
            }

            settingsGroup("Permission actions", id: "settings-group-actions-permissions") {
                actionRow(
                    title: "Check permissions again",
                    systemImageName: "checklist",
                    subtitle: "Asks macOS for the current status of every permission above."
                ) {
                    companionManager.refreshAllPermissions()
                }
                actionRow(
                    title: "Ask macOS to allow System Events",
                    systemImageName: "gearshape.2",
                    subtitle: "Shows the macOS prompt for controlling menus and windows through System Events."
                ) {
                    companionManager.requestSystemEventsAutomationPermission()
                }
            }
        }
    }

    private var usesSystemAndAppProtectionOverridePane: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3)
    }

    private var clickingAndTypingReady: Bool {
        let permissions = nativeComputerUseController.status.permissions
        return permissions.accessibilityGranted && permissions.screenRecordingGranted
    }

    private var controlOtherAppsFullAccess: Bool {
        guard usesSystemAndAppProtectionOverridePane else {
            return companionManager.hasAccessibilityPermission
        }
        return companionManager.hasAccessibilityPermission && KlickPostEventAccessProbe.isGranted
    }

    private var controlOtherAppsGranted: Bool {
        companionManager.hasAccessibilityPermission
    }

    private var controlOtherAppsStatusText: String {
        guard companionManager.hasAccessibilityPermission else {
            return usesSystemAndAppProtectionOverridePane
                ? "Needs approval — press Request, then add Klick with +"
                : "Needs permission"
        }
        guard usesSystemAndAppProtectionOverridePane else { return "Granted" }
        if controlOtherAppsFullAccess { return "Full Access" }
        let allowedApps = KlickPostEventAccessProbe.allowedAppNames()
        if allowedApps.isEmpty { return "Chosen apps — none yet" }
        return "Chosen apps: \(allowedApps.joined(separator: ", "))"
    }

    private func openPrivacyAndSecuritySettings() {
        if usesSystemAndAppProtectionOverridePane {
            NSWorkspace.shared.open(KlickPostEventAccessProbe.overrideSettingsURL)
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }

    private func requestControlOtherAppsPermission() {
        // Triggers the macOS request for this app: on macOS 27.2 and earlier the
        // system alert appears; on 27.3+ it registers Klick so the app shows up
        // in the System & App Protection Override list under "Recently requested".
        _ = WindowPositionManager.requestAccessibilityPermission()
        if usesSystemAndAppProtectionOverridePane {
            KlickPostEventAccessProbe.request()
            NSWorkspace.shared.open(KlickPostEventAccessProbe.overrideSettingsURL)
        }
        companionManager.refreshAllPermissions()
    }

    private var computerUsePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("How Klick controls apps") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(KlickComputerUseBackendID.allCases) { backend in
                        optionButton(
                            title: backend.label,
                            subtitle: backend.subtitle,
                            isSelected: companionManager.selectedComputerUseBackendID == backend.rawValue,
                            action: { companionManager.setSelectedComputerUseBackend(backend.rawValue) }
                        )
                    }
                }
                .padding(14)
            }

            settingsGroup("Let Klick click and type") {
                toggleRow(
                    title: "Let Klick click and type for me",
                    subtitle: "Klick looks at the app you are using and can click, type and press keys there. Needs Accessibility and Screen Recording for Klick.",
                    systemImageName: "macwindow.and.cursorarrow",
                    isOn: Binding(
                        get: { nativeComputerUseController.isEnabled },
                        set: { companionManager.setNativeComputerUseEnabled($0) }
                    )
                )

                valueRow(
                    title: "Status",
                    subtitle: nativeComputerUseController.status.summary,
                    systemImageName: nativeComputerUseController.status.isReadyForComputerUse ? "checkmark.circle" : "exclamationmark.triangle"
                )

                valueRow(
                    title: "Current window",
                    subtitle: nativeComputerUseController.status.focusedTargetSummary,
                    systemImageName: "scope"
                )
            }

            settingsGroup("Actions", id: "settings-group-actions-computer-use") {
                actionRow(title: "Check current window now", systemImageName: "arrow.clockwise") {
                    companionManager.refreshNativeComputerUseFocusedTarget()
                }
                actionRow(title: "Check permissions again", systemImageName: "checklist") {
                    companionManager.refreshNativeComputerUseStatus()
                }
                actionRow(title: "Open Accessibility settings", systemImageName: "hand.raised") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                actionRow(title: "Open Screen Recording settings", systemImageName: "rectangle.on.rectangle") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            }

            settingsGroup("Automation access") {
                permissionRow(
                    title: "System Events",
                    statusText: companionManager.hasSystemEventsAutomationPermission ? "Ready for menu, process, and UI scripting probes" : "Needed for System Events UI scripting fallbacks",
                    isGranted: companionManager.hasSystemEventsAutomationPermission,
                    settingsURL: KlickMacPrivacyPermissionProbe.automationSettingsURL
                )
                valueRow(
                    title: "Useful System Events routes",
                    subtitle: "Frontmost app, app processes, menu items, keystroke fallbacks, and guarded UI scripting.",
                    systemImageName: "list.bullet.rectangle"
                )
                actionRow(title: "Request System Events access", systemImageName: "gearshape.2") {
                    companionManager.requestSystemEventsAutomationPermission()
                }
            }
        }
    }

    private var integrationsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("Google Workspace") {
                googleConnectionHeader

                valueRow(
                    title: "Google helper (gogcli)",
                    subtitle: gogCLIStatus.isInstalled
                        ? "\(gogCLIStatus.version ?? "Installed") — \(gogCLIStatus.executablePath ?? "gog")"
                        : "Not installed. In Terminal run: brew install gogcli",
                    systemImageName: gogCLIStatus.isInstalled ? "checkmark.circle" : "exclamationmark.triangle"
                )

                valueRow(
                    title: "Google sign-in file",
                    subtitle: gogCLIStatus.credentialsExist
                        ? "Sign-in file saved."
                        : "No sign-in file yet. Add one from Google Cloud: gog auth credentials <file>",
                    systemImageName: gogCLIStatus.credentialsExist ? "checkmark.seal" : "key"
                )

                valueRow(
                    title: "Account",
                    subtitle: gogCLIStatus.accountEmail ?? "No Google account connected yet.",
                    systemImageName: gogCLIStatus.isReadyForUserAccount ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.exclamationmark"
                )

                valueRow(
                    title: "Storage",
                    subtitle: gogCLIStatus.configPath ?? "The Google helper keeps its settings on this Mac.",
                    systemImageName: "externaldrive.badge.person.crop",
                    openPath: gogCLIStatus.configPath
                )

                actionRow(title: isRefreshingGogCLIStatus ? "Refresh Google status…" : "Refresh Google status", systemImageName: "arrow.clockwise") {
                    refreshGogCLIStatus()
                }

                if !gogCLIStatus.isInstalled || !gogCLIStatus.credentialsExist {
                    actionRow(title: "Copy Google setup commands", systemImageName: "doc.on.doc") {
                        copyGoogleWorkspaceSetupCommands()
                    }
                }
            }

            if KlickHarnessAccess.showsHarnessSettings {
                settingsGroup("MCP servers") {
                    toggleRow(
                        title: "OpenAI developer docs",
                        subtitle: "Optional. Lets agents look up OpenAI docs. Can slow startup.",
                        systemImageName: "book.pages",
                        isOn: Binding(
                            get: { mcpDeveloperDocsEnabled },
                            set: { newValue in
                                mcpDeveloperDocsEnabled = newValue
                                syncCodexMCPSettings()
                            }
                        )
                    )

                    toggleRow(
                        title: "Composio connected apps",
                        subtitle: "Optional. Lets agents use GitHub and other apps through Composio.",
                        systemImageName: "link.badge.plus",
                        isOn: Binding(
                            get: { mcpComposioConnectEnabled },
                            set: { newValue in
                                mcpComposioConnectEnabled = newValue
                                syncCodexMCPSettings()
                            }
                        )
                    )

                    toggleRow(
                        title: "Klick computer-use MCP",
                        subtitle: "Optional. Lets agents click and type on your Mac through Klick. Needs the separate cuaDriver helper.",
                        systemImageName: "cursorarrow.motionlines",
                        isOn: Binding(
                            get: { mcpComputerUseEnabled },
                            set: { newValue in
                                mcpComputerUseEnabled = newValue
                                syncCodexMCPSettings()
                            }
                        )
                    )

                    textFieldRow(
                        title: "cuaDriver path",
                        subtitle: mcpCuaDriverStatusText,
                        systemImageName: "terminal",
                        placeholder: CuaDriverMCPConfiguration.resolvedCommandPath() ?? "/Applications/CuaDriver.app/Contents/MacOS/cua-driver",
                        text: Binding(
                            get: { mcpCuaDriverCommand },
                            set: { newValue in
                                mcpCuaDriverCommand = newValue
                                syncCodexMCPSettings()
                            }
                        ),
                        openPath: { mcpCuaDriverEffectiveCommand }
                    )

                    valueRow(
                        title: "Agent settings file",
                        subtitle: companionManager.codexHomeManager.codexHomeDirectory.appendingPathComponent("config.toml", isDirectory: false).path,
                        systemImageName: "doc.text",
                        openPath: companionManager.codexHomeManager.codexHomeDirectory.appendingPathComponent("config.toml", isDirectory: false).path
                    )

                    valueRow(
                        title: "Sync status",
                        subtitle: codexConfigSyncMessage,
                        systemImageName: "checkmark.circle"
                    )

                    actionRow(title: "Save MCP settings", systemImageName: "arrow.clockwise") {
                        syncCodexMCPSettings()
                    }
                }
            }
        }
    }

    private var connectionsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("Persona & memory") {
                memoryPathRow(
                    title: "SOUL file",
                    subtitle: companionManager.codexHomeManager.soulFile.path,
                    systemImageName: "text.book.closed",
                    url: companionManager.codexHomeManager.soulFile
                )
                toggleRow(
                    title: "Allow the assistant to edit SOUL.md",
                    subtitle: "Off: only you can edit it. On: Klick may edit it when you ask.",
                    systemImageName: "lock.open",
                    isOn: Binding(
                        get: { UserDefaults.standard.bool(forKey: CodexHomeManager.soulEditingAllowedDefaultsKey) },
                        set: { UserDefaults.standard.set($0, forKey: CodexHomeManager.soulEditingAllowedDefaultsKey) }
                    )
                )
                memoryPathRow(
                    title: "Memory file",
                    subtitle: companionManager.codexHomeManager.persistentMemoryFile.path,
                    systemImageName: "doc.text",
                    url: companionManager.codexHomeManager.persistentMemoryFile
                )
                memoryPathRow(
                    title: "Skills folder",
                    subtitle: companionManager.codexHomeManager.learnedSkillsDirectory.path,
                    systemImageName: "wand.and.stars",
                    url: companionManager.codexHomeManager.learnedSkillsDirectory,
                    showsEditButton: false
                )
                actionRow(title: "Memory browser", systemImageName: "books.vertical") {
                    companionManager.showMemoryWindow()
                }
            }

            settingsGroup("Logs") {
                actionRow(title: "Logs folder", systemImageName: "folder") {
                    openLogsFolder()
                }
            }

            settingsGroup("Support") {
                actionRow(title: "Report issues on GitHub", systemImageName: "star.bubble") {
                    openFeedbackInbox()
                }
            }

            settingsGroup("App") {
                actionRow(title: "Quit Klick", systemImageName: "power", role: .destructive) {
                    CompanionAppDelegate.requestRealQuit(reason: "settings_quit_button")
                }
            }
        }
    }

    private var googleConnectionHeader: some View {
        HStack(alignment: .top, spacing: 13) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.045))
                    .overlay(
                        Circle()
                            .stroke(
                                AngularGradient(
                                    colors: [.blue, .red, .yellow, .green, .blue],
                                    center: .center
                                ),
                                lineWidth: 3
                            )
                    )
                Text("G")
                    .clickyInterfaceFont(size: 18, weight: .bold, design: .rounded)
                    .foregroundStyle(.primary)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 4) {
                Text(gogCLIStatus.readinessTitle)
                    .clickyInterfaceFont(size: 14, weight: .semibold)
                Text(gogCLIStatus.readinessDetail)
                    .clickyInterfaceFont(size: 11)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var agentsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("Harness required") {
                valueRow(
                    title: "Agents need a harness",
                    subtitle: KlickHarnessAccess.harnessOnlyMessage,
                    systemImageName: "lock.fill"
                )
            }

            VStack(alignment: .leading, spacing: 14) {
                settingsGroup("Agent Mode") {
                    valueRow(
                        title: "Active model",
                        subtitle: session.resolvedModel,
                        systemImageName: "cpu"
                    )

                    valueRow(
                        title: "Endpoint",
                        subtitle: codexAgentEndpointSummary,
                        systemImageName: "network"
                    )

                    textFieldRow(
                        title: "Working directory",
                        subtitle: "Default folder used by new agent turns.",
                        systemImageName: "folder",
                        placeholder: FileManager.default.homeDirectoryForCurrentUser.path,
                        text: Binding(
                            get: { session.workingDirectoryPath },
                            set: { newValue in
                                session.workingDirectoryPath = newValue
                                UserDefaults.standard.set(newValue, forKey: "clickyCodexWorkingDirectory")
                            }
                        ),
                        openPath: { session.workingDirectoryPath }
                    )
                }

                settingsGroup("Agent dock position") {
                    AgentParkingPositionPicker(
                        selection: Binding(
                            get: { companionManager.agentParkingPosition },
                            set: { companionManager.setAgentParkingPosition($0) }
                        ),
                        calibrationChanged: { position, offset in
                            companionManager.setAgentParkingCalibrationOffset(offset, for: position)
                        }
                    )
                    .padding(.horizontal, 4)
                    .padding(.vertical, 10)
                }

                KlickAgentsSettingsSection(companion: companionManager)

                KlickAutomationsSettingsSection(companion: companionManager)
                    .id("settings-group-Scheduled prompts")
            }
        }
    }

    private var mcpCuaDriverEffectiveCommand: String {
        let trimmed = mcpCuaDriverCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return CuaDriverMCPConfiguration.resolvedCommandPath() ?? ""
    }

    private var mcpCuaDriverStatusText: String {
        guard mcpComputerUseEnabled else {
            return "Off. Turn on Klick computer-use MCP above to use it."
        }

        let command = mcpCuaDriverEffectiveCommand
        guard !command.isEmpty else {
            return "cuaDriver helper not found. Install it or paste its full path."
        }

        if FileManager.default.fileExists(atPath: normalizedSettingsPath(command)) {
            return "Found: \(command)"
        }

        return "Saved, but nothing exists at that path yet."
    }

    private func commitCodexAgentBaseURLDraft() throws -> URL {
        let trimmed = codexAgentBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: "clickyAgentBaseURL")
            codexAgentBaseURL = ""
            return ClickyCodexBackend.defaultOpenAIBaseURL
        }

        guard let url = ClickyCodexBackend.validatedWorkerBaseURL(trimmed) else {
            throw KlickSettingsValidationError.invalidAgentBaseURL
        }

        let normalized = url.absoluteString
        UserDefaults.standard.set(normalized, forKey: "clickyAgentBaseURL")
        codexAgentBaseURL = normalized
        return url
    }

    private func settingsCodexHomeManager() -> CodexHomeManager {
        CodexHomeManager(
            applicationSupportDirectory: companionManager.codexHomeManager.applicationSupportDirectory,
            workerBaseURL: ClickyCodexBackend.configuredWorkerBaseURL(),
            model: session.resolvedModel,
            reasoningEffort: UserDefaults.standard.string(forKey: "clickyCodexReasoningEffort") ?? "medium"
        )
    }

    private func syncCodexProviderSettings() {
        do {
            let workerBaseURL = try commitCodexAgentBaseURLDraft()
            companionManager.setCustomProviderModelID(customProviderModelID)
            customProviderModelID = companionManager.customProviderModelID
            companionManager.refreshCustomProviderConfiguration(workerBaseURL: workerBaseURL)
            let configFile = try session.syncProviderConfigurationFromCurrentSettings()
            if customEndpointAPIKey != appliedEndpointAPIKey {
                companionManager.setCodexAgentAPIKey(customEndpointAPIKey)
            }
            if let draft = draftReasoningEffort,
               Self.normalizedReasoningEffort(draft) != Self.normalizedReasoningEffort(appliedReasoningEffort) {
                companionManager.setSelectedReasoningEffort(draft)
            }
            let endpoint = ClickyCodexConfigTemplate(workerBaseURL: workerBaseURL).openAICompatibleEndpoint.absoluteString
            codexConfigSyncMessage = "Saved to \(configFile.path). Next Agent Mode session uses \(endpoint) · \(session.resolvedModel)."
            isEndpointLocked = true
            focusedEditGroup = nil
            appliedEndpointBaseURL = codexAgentBaseURL
            appliedEndpointModelID = customProviderModelID
            appliedEndpointAPIKey = customEndpointAPIKey
            appliedReasoningEffort = draftReasoningEffort
            triggerReasoningEffortRefresh(forceRefresh: true, syncCodexConfigOnFinish: true)
        } catch KlickSettingsValidationError.invalidAgentBaseURL {
            codexConfigSyncMessage = "Not saved: enter a full http:// or https:// URL. Endpoint unchanged."
        } catch {
            codexConfigSyncMessage = "Not saved: \(error.localizedDescription)"
        }
    }

    private func syncCodexMCPSettings() {
        do {
            let configFile = try settingsCodexHomeManager().writeCodexConfigFromSettings()
            codexConfigSyncMessage = "Tool settings saved to \(configFile.path). Restart running agents to apply."
        } catch {
            codexConfigSyncMessage = "Tool settings not saved: \(error.localizedDescription)"
        }
    }

    private func refreshGogCLIStatus() {
        guard !isRefreshingGogCLIStatus else { return }
        isRefreshingGogCLIStatus = true
        Task {
            let status = await KlickGogCLIStatusResolver.refresh()
            gogCLIStatus = status
            isRefreshingGogCLIStatus = false
        }
    }

    private func copyGoogleWorkspaceSetupCommands() {
        let commands = """
        # Install gogcli if needed
        brew install gogcli

        # Store a Google Cloud Desktop OAuth client JSON locally in gogcli
        gog auth credentials ~/Downloads/client_secret_....json

        # Authorize least-privilege scopes for common agent reads
        gog auth add you@example.com --services gmail,drive --gmail-scope readonly --drive-scope readonly
        gog auth add you@example.com --services calendar,tasks --readonly

        # Optional Workspace alias
        gog auth alias set work you@example.com
        gog auth status --json
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(commands, forType: .string)
    }

    private func openURL(_ rawURL: String) {
        guard let url = URL(string: rawURL) else { return }
        NSWorkspace.shared.open(url)
    }

    private func openSettingsPath(_ rawPath: String) {
        let path = normalizedSettingsPath(rawPath)
        guard !path.isEmpty else { return }

        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            NSWorkspace.shared.open(url)
            return
        }

        openSettingsFile(url)
    }

    private func normalizedSettingsPath(_ rawPath: String) -> String {
        let path = rawPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\ ", with: " ")
            .replacingOccurrences(of: "file://", with: "")

        return (path as NSString).expandingTildeInPath
    }

    private func openSettingsFile(_ url: URL) {
        if ["md", "markdown", "mdown", "mkd"].contains(url.pathExtension.lowercased()) {
            companionManager.openOpenClickyDocument(url)
            return
        }

        let textEditURL = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        guard FileManager.default.fileExists(atPath: textEditURL.path) else {
            NSWorkspace.shared.open(url)
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([url], withApplicationAt: textEditURL, configuration: configuration) { _, error in
            if error != nil {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func settingsGroup<Content: View>(
        _ title: String,
        id: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(appUIFont(size: bodyFontSize, weight: .semibold))
                .foregroundColor(.secondary)
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(0.025))
            )
            .glassEffect(
                .regular.tint(DS.Colors.accent.opacity(0.035)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .id(id ?? "settings-group-\(title)")
    }

    private func fontSizeSliderRow(
        title: String,
        subtitle: String,
        systemImageName: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        suffix: String = " pt"
    ) -> some View {
        editableFieldRow(title: title, subtitle: subtitle, systemImageName: systemImageName) {
            HStack(spacing: 10) {
                Slider(value: value, in: range, step: 1)
                Text("\(Int(value.wrappedValue.rounded()))\(suffix)")
                    .font(appUIFont(size: subtextFontSize, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }

    private func settingsOptionColumns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private func voiceRouteStep(title: String, value: String, systemImageName: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: systemImageName)
                    .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .semibold))
                    .foregroundColor(.accentColor)
                    .frame(width: 16)
                Text(title.uppercased())
                    .clickyInterfaceFont(size: 10, weight: .bold)
                    .foregroundColor(.secondary)
                    .tracking(0.6)
            }

            Text(value)
                .clickyInterfaceFont(size: 13, weight: .semibold)
                .foregroundColor(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
        )
    }

    private func toggleRow(title: String, subtitle: String, systemImageName: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            rowIcon(systemImageName)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(appUIFont(size: bodyFontSize, weight: .medium))
                Text(subtitle).font(appUIFont(size: subtextFontSize, weight: .regular)).foregroundColor(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func valueRow(title: String, subtitle: String, systemImageName: String, openPath: String? = nil) -> some View {
        HStack(spacing: 12) {
            rowIcon(systemImageName)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(appUIFont(size: bodyFontSize, weight: .medium))
                Text(subtitle)
                    .font(appUIFont(size: subtextFontSize, weight: .regular))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer()
            if let openPath, !openPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settingsPathOpenButton(openPath)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func memoryPathRow(
        title: String,
        subtitle: String,
        systemImageName: String,
        url: URL,
        showsEditButton: Bool = true
    ) -> some View {
        HStack(spacing: 12) {
            rowIcon(systemImageName)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(appUIFont(size: bodyFontSize, weight: .medium))
                Text(subtitle)
                    .font(appUIFont(size: subtextFontSize, weight: .regular))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer()
            HStack(spacing: 6) {
                if showsEditButton {
                    Button {
                        openSettingsFile(url)
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .help("Edit file")
                    .accessibilityLabel("Edit file")
                }
                Button {
                    revealSettingsPathInFinder(url)
                } label: {
                    Image(systemName: "folder")
                        .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func revealSettingsPathInFinder(_ url: URL) {
        let soulPath = companionManager.codexHomeManager.soulFile.path
        let memoryPath = companionManager.codexHomeManager.persistentMemoryFile.path
        if url.path == soulPath || url.path == memoryPath {
            _ = try? companionManager.codexHomeManager.ensurePersonaFiles(bundle: .main)
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            NSWorkspace.shared.open(url)
            return
        }
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }

    private func warningRow(title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            rowIcon("exclamationmark.triangle")
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(appUIFont(size: bodyFontSize, weight: .medium))
                Text(subtitle)
                    .font(appUIFont(size: subtextFontSize, weight: .regular))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func textFieldRow(
        title: String,
        subtitle: String,
        systemImageName: String,
        placeholder: String,
        text: Binding<String>,
        openPath: (() -> String)? = nil,
        focusGroup: SettingsEditGroup? = nil
    ) -> some View {
        editableFieldRow(title: title, subtitle: subtitle, systemImageName: systemImageName) {
            HStack(spacing: 8) {
                applyEditGroupFocus(
                    TextField(placeholder, text: text)
                        .textFieldStyle(.roundedBorder)
                        .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular)),
                    focusGroup: focusGroup
                )
                if let openPath {
                    settingsPathOpenButton(openPath())
                }
            }
        }
    }

    private func dropdownRow(
        title: String,
        subtitle: String,
        systemImageName: String,
        selection: String,
        options: [String],
        emptyOptionTitle: String? = nil,
        customPrompt: String,
        customPlaceholder: String,
        isCustomEntry: Binding<Bool>,
        isLoading: Bool = false,
        footerNote: String? = nil,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        let trimmedSelection = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedOptions = normalizedDropdownOptions(options, including: trimmedSelection)
        let pickerSelection = Binding<String>(
            get: { trimmedSelection },
            set: { newValue in
                if newValue == Self.localAudioCustomEntrySentinel {
                    isCustomEntry.wrappedValue = true
                } else {
                    onSelect(newValue)
                }
            }
        )

        return editableFieldRow(title: title, subtitle: subtitle, systemImageName: systemImageName) {
            VStack(alignment: .leading, spacing: 6) {
                if isCustomEntry.wrappedValue {
                    HStack(spacing: 8) {
                        TextField(
                            customPlaceholder,
                            text: Binding(
                                get: { selection },
                                set: { onSelect($0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular))

                        Button("Show list") {
                            isCustomEntry.wrappedValue = false
                        }
                        .controlSize(.small)
                    }
                } else {
                    HStack(spacing: 8) {
                        Picker("", selection: pickerSelection) {
                            if let emptyOptionTitle {
                                Text(emptyOptionTitle).tag("")
                                if !resolvedOptions.isEmpty {
                                    Divider()
                                }
                            } else if trimmedSelection.isEmpty {
                                Text(customPlaceholder).tag("")
                            }

                            ForEach(resolvedOptions, id: \.self) { option in
                                Text(option).tag(option)
                            }

                            Divider()
                            Text(customPrompt).tag(Self.localAudioCustomEntrySentinel)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular))

                        if isLoading {
                            ProgressView()
                                .controlSize(.small)
                        }

                        Spacer(minLength: 0)
                    }
                }

                if let footerNote, !footerNote.isEmpty {
                    Text(footerNote)
                        .font(appUIFont(size: subtextFontSize, weight: .regular))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func normalizedDropdownOptions(_ options: [String], including currentValue: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in options + [currentValue] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed != Self.localAudioCustomEntrySentinel,
                  seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result.sorted { lhs, rhs in
            let comparison = lhs.localizedCaseInsensitiveCompare(rhs)
            if comparison == .orderedSame {
                return lhs < rhs
            }
            return comparison == .orderedAscending
        }
    }

    private func secureFieldRow(
        title: String,
        subtitle: String,
        systemImageName: String,
        placeholder: String,
        text: Binding<String>,
        focusGroup: SettingsEditGroup? = nil
    ) -> some View {
        editableFieldRow(title: title, subtitle: subtitle, systemImageName: systemImageName) {
            applyEditGroupFocus(
                SecureField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .regular)),
                focusGroup: focusGroup
            )
        }
    }

    @ViewBuilder
    private func applyEditGroupFocus<Content: View>(
        _ content: Content,
        focusGroup: SettingsEditGroup?
    ) -> some View {
        if let focusGroup {
            content.focused($focusedEditGroup, equals: focusGroup)
        } else {
            content
        }
    }

    private func editableFieldRow<Field: View>(
        title: String,
        subtitle: String,
        systemImageName: String,
        @ViewBuilder field: () -> Field
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            rowIcon(systemImageName)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(appUIFont(size: bodyFontSize, weight: .medium))
                Text(subtitle).font(appUIFont(size: subtextFontSize, weight: .regular)).foregroundColor(.secondary)
                field()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func actionRow(title: String, systemImageName: String, subtitle: String? = nil, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 12) {
                rowIcon(systemImageName)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(appUIFont(size: bodyFontSize, weight: .medium))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(appUIFont(size: subtextFontSize, weight: .regular))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .clickyInterfaceFont(size: 11, weight: .semibold)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func settingsPathOpenButton(_ rawPath: String) -> some View {
        Button {
            openSettingsPath(rawPath)
        } label: {
            Image(systemName: settingsPathOpenIconName(for: rawPath))
                .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .semibold))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .help(settingsPathOpenHelpText(for: rawPath))
        .accessibilityLabel(settingsPathOpenHelpText(for: rawPath))
    }

    private func settingsPathOpenIconName(for rawPath: String) -> String {
        var isDirectory: ObjCBool = false
        let path = normalizedSettingsPath(rawPath)
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            return "folder"
        }
        if ["md", "markdown", "mdown", "mkd"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()) {
            return "doc.richtext"
        }
        return "square.and.pencil"
    }

    private func settingsPathOpenHelpText(for rawPath: String) -> String {
        var isDirectory: ObjCBool = false
        let path = normalizedSettingsPath(rawPath)
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            return "Open folder"
        }
        if ["md", "markdown", "mdown", "mkd"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()) {
            return "Open in Klick Markdown viewer"
        }
        return "Open in TextEdit"
    }

    private func applyWakeWordDraft() {
        companionManager.setWakeWordPhrase(wakeWordDraft)
        wakeWordDraft = companionManager.wakeWordPhrase
        appliedWakeWordPhrase = companionManager.wakeWordPhrase
        isWakeWordLocked = true
        focusedEditGroup = nil
    }

    private func refreshNotificationAuthorizationStatus() {
        KlickDesktopNotificationCenter.shared.refreshAuthorizationStatus { summary, isGranted in
            DispatchQueue.main.async {
                notificationAuthorizationSummary = summary
                notificationAuthorizationGranted = isGranted
            }
        }
    }

    private func permissionRow(
        title: String,
        isGranted: Bool,
        settingsURL: URL? = nil,
        actionTitle: String = "Open Settings",
        action: (() -> Void)? = nil
    ) -> some View {
        permissionRow(
            title: title,
            statusText: isGranted ? "Granted" : "Needs permission",
            isGranted: isGranted,
            settingsURL: settingsURL,
            actionTitle: actionTitle,
            action: action
        )
    }

    private func permissionRow(
        title: String,
        statusText: String,
        isGranted: Bool,
        settingsURL: URL? = nil,
        actionTitle: String = "Open Settings",
        action: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 12) {
            rowIcon(isGranted ? "checkmark.circle" : "exclamationmark.triangle")
                .foregroundColor(isGranted ? .green : .orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(appUIFont(size: bodyFontSize, weight: .medium))
                Text(statusText)
                    .font(appUIFont(size: subtextFontSize, weight: .regular))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button(actionTitle) {
                if let action {
                    action()
                } else if let settingsURL {
                    NSWorkspace.shared.open(settingsURL)
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func modelOptionGrid(
        options: [KlickModelOption],
        selectedModelID: String,
        columns: Int = 2,
        select: @escaping (String) -> Void
    ) -> some View {
        LazyVGrid(columns: settingsOptionColumns(columns), spacing: 8) {
            ForEach(options) { option in
                optionButton(
                    title: option.label,
                    subtitle: option.provider.displayName,
                    isSelected: selectedModelID == option.id,
                    action: { select(option.id) }
                )
            }
        }
        .padding(14)
    }

    private func optionButton(title: String, subtitle: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(appUIFont(size: max(11, bodyFontSize - 1), weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(subtitle)
                        .font(appUIFont(size: max(9, subtextFontSize - 1), weight: .regular))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.accentColor)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }


    private var currentCursorAvatarStyle: ClickyCursorAvatarStyle {
        ClickyCursorAvatarStyle(storageValue: avatarStyleRawValue)
    }

    private func cursorColorButton(_ accentTheme: ClickyAccentTheme) -> some View {
        let isSelected = selectedAccentThemeID == accentTheme.rawValue
        return Button {
            selectedAccentThemeID = accentTheme.rawValue
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(accentTheme.cursorColor.opacity(0.15))
                    Triangle()
                        .fill(accentTheme.cursorColor)
                        .frame(width: 18, height: 18)
                        .rotationEffect(.degrees(-25))
                }
                .frame(width: 46, height: 46)

                Text(accentTheme.title)
                    .font(appUIFont(size: max(10, subtextFontSize), weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? accentTheme.cursorColor.opacity(0.12) : Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? accentTheme.cursorColor.opacity(0.8) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }


    private func cursorAvatarButton(_ style: ClickyCursorAvatarStyle, label: String) -> some View {
        let isSelected = currentCursorAvatarStyle == style
        let accent = (ClickyAccentTheme(rawValue: selectedAccentThemeID) ?? .blue).cursorColor

        return Button {
            avatarStyleRawValue = style.storageValue
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? accent.opacity(0.16) : Color.primary.opacity(0.045))
                        .frame(width: 46, height: 46)

                    switch style {
                    case .triangleFilled:
                        Triangle()
                            .fill(accent)
                            .frame(width: 19, height: 19)
                            .rotationEffect(.degrees(-25))
                            .shadow(color: accent.opacity(0.55), radius: 7)
                    case .triangleOutline:
                        Triangle()
                            .stroke(accent, lineWidth: 2.2)
                            .frame(width: 19, height: 19)
                            .rotationEffect(.degrees(-25))
                    case .pet:
                        EmptyView()
                    }
                }

                Text(label)
                    .font(appUIFont(size: max(10, subtextFontSize), weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.12) : Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? accent.opacity(0.8) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func cursorPetButton(_ pet: ClickyBuddyPet) -> some View {
        let style = ClickyCursorAvatarStyle.pet(id: pet.id)
        let isSelected = currentCursorAvatarStyle == style
        let accent = (ClickyAccentTheme(rawValue: selectedAccentThemeID) ?? .blue).cursorColor

        return Button {
            avatarStyleRawValue = style.storageValue
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? accent.opacity(0.16) : Color.primary.opacity(0.045))
                        .frame(width: 46, height: 46)
                    ClickyPetThumbnailView(pet: pet)
                        .frame(width: 34, height: 36)
                }

                Text(pet.displayName)
                    .font(appUIFont(size: max(10, subtextFontSize), weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.12) : Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? accent.opacity(0.8) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(pet.petDescription)
    }

    private var installedFirstOpenPets: [OpenPetsCatalogPet] {
        let installedIDs = Set(petLibrary.pets.map(\.id))
        let visible = openPetsCatalog.visiblePets
        guard !installedIDs.isEmpty else { return visible }
        return visible.filter { installedIDs.contains($0.id) } + visible.filter { !installedIDs.contains($0.id) }
    }

    private var openPetsCatalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("OpenPets gallery")
                        .font(appUIFont(size: bodyFontSize, weight: .semibold))
                    Text("Browse installable pets from openpets.dev. Installed packs land in the same local pet library Klick already watches.")
                        .font(appUIFont(size: subtextFontSize, weight: .regular))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Button(openPetsCatalog.isLoading ? "Loading…" : "Refresh") {
                    openPetsCatalog.refreshCatalog()
                }
                .disabled(openPetsCatalog.isLoading)
                .controlSize(.small)
            }

            TextField("Search loaded OpenPets", text: $openPetsCatalog.searchText)
                .textFieldStyle(.roundedBorder)
                .font(appUIFont(size: bodyFontSize, weight: .regular))

            if let error = openPetsCatalog.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(appUIFont(size: subtextFontSize, weight: .regular))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(installedFirstOpenPets) { pet in
                    openPetsCatalogCard(pet)
                }
            }

            HStack {
                let loaded = max(openPetsCatalog.pets.count, openPetsCatalog.visiblePets.count)
                Text(openPetsCatalog.totalCount > 0 ? "\(loaded) of \(openPetsCatalog.totalCount) OpenPets loaded" : "OpenPets catalog")
                    .font(appUIFont(size: subtextFontSize, weight: .regular))
                    .foregroundColor(.secondary)

                Spacer()

                if openPetsCatalog.loadedPageCount < openPetsCatalog.pageCount {
                    Button(openPetsCatalog.isLoading ? "Loading…" : "Load more") {
                        openPetsCatalog.loadMore()
                    }
                    .disabled(openPetsCatalog.isLoading)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .onAppear {
            openPetsCatalog.loadInitialCatalogIfNeeded()
        }
        .confirmationDialog(
            "Delete this pet?",
            isPresented: Binding(
                get: { pendingPetDeletion != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingPetDeletion = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let pet = pendingPetDeletion {
                Button("Delete \(pet.displayName)", role: .destructive) {
                    deleteOpenPetsCatalogPet(pet)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let pet = pendingPetDeletion {
                Text("Klick will remove \(pet.displayName) from disk. You can install it again from the OpenPets gallery.")
            }
        }
    }

    private func deleteOpenPetsCatalogPet(_ pet: OpenPetsCatalogPet) {
        pendingPetDeletion = nil
        openPetsCatalog.uninstall(pet, from: petLibrary)
        if avatarStyleRawValue == ClickyCursorAvatarStyle.pet(id: pet.id).storageValue {
            avatarStyleRawValue = ClickyCursorAvatarStyle.default.storageValue
        }
    }

    private func openPetsCatalogCard(_ pet: OpenPetsCatalogPet) -> some View {
        let isInstalled = petLibrary.pet(withID: pet.id) != nil
        let isInstalling = openPetsCatalog.installingPetIDs.contains(pet.id)
        let accent = (ClickyAccentTheme(rawValue: selectedAccentThemeID) ?? .blue).cursorColor

        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                    .frame(height: 76)

                if let url = pet.previewURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .interpolation(.none)
                                .scaledToFit()
                        case .failure:
                            Image(systemName: "pawprint")
                                .foregroundColor(.secondary)
                        case .empty:
                            ProgressView()
                                .controlSize(.small)
                        @unknown default:
                            EmptyView()
                        }
                    }
                    .frame(width: 58, height: 62)
                } else {
                    Image(systemName: "pawprint")
                        .foregroundColor(.secondary)
                }
            }

            Text(pet.displayName)
                .font(appUIFont(size: max(10, subtextFontSize), weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(pet.description)
                .font(appUIFont(size: max(9, subtextFontSize - 1), weight: .regular))
                .foregroundColor(.secondary)
                .lineLimit(2)

            HStack(spacing: 6) {
                Button {
                    if isInstalled {
                        avatarStyleRawValue = ClickyCursorAvatarStyle.pet(id: pet.id).storageValue
                    } else {
                        openPetsCatalog.install(pet, into: petLibrary)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isInstalled ? "checkmark.circle.fill" : "arrow.down.circle")
                        Text(isInstalled ? "Use" : isInstalling ? "Installing…" : "Install")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isInstalled ? accent : DS.Colors.accent)
                .controlSize(.small)
                .disabled(isInstalling)

                if isInstalled {
                    Button {
                        pendingPetDeletion = pet
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.red)
                    .help("Uninstall \(pet.displayName)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .help(pet.description)
    }

    private var emptyPetLibraryTile: some View {
        VStack(spacing: 7) {
            Image(systemName: "pawprint")
                .clickyInterfaceFont(size: 17, weight: .semibold)
                .foregroundColor(.secondary)
            Text("No pets")
                .font(appUIFont(size: max(10, subtextFontSize), weight: .medium))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }

    private func rowIcon(_ systemImageName: String) -> some View {
        Image(systemName: systemImageName)
            .font(appUIFont(size: bodyFontSize + 1, weight: .medium))
    }

    private func openFeedbackInbox() {
        guard let url = URL(string: "https://github.com/Mykola-Zhmurko/openclickyWithAllModells/issues") else { return }
        NSWorkspace.shared.open(url)
    }

    private func openLogsFolder() {
        KlickMessageLogStore.shared.append(
            lane: "app",
            direction: "internal",
            event: "settings.open_logs_folder"
        )
        NSWorkspace.shared.open(KlickMessageLogStore.shared.logDirectory)
    }
}

// MARK: - AgentParkingPositionPicker

/// A screen-shaped preview with eight tappable anchor points. Tapping
/// any dot selects that parking position and updates the binding.
struct AgentParkingPositionPicker: View {
    @Binding var selection: AgentParkingPosition
    var calibrationChanged: (AgentParkingPosition, CGSize) -> Void = { _, _ in }
    @State private var activeDragPosition: AgentParkingPosition?
    @State private var dragPreviewOffsets: [AgentParkingPosition: CGSize] = [:]

    private let dotSize: CGFloat = 18
    private let hitTargetSize: CGFloat = 36
    private let outlineColor = Color.secondary.opacity(0.55)
    private let selectedColor = Color.accentColor
    private let coordinateSpaceName = "AgentParkingPositionPreview"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where agents park")
                .font(.headline)

            Text("Pick where the agent dock parks, or drag a dot to fine-tune the corner.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            GeometryReader { proxy in
                let frame = previewRect(in: proxy.size)
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(outlineColor, lineWidth: 1.5)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)

                    Rectangle()
                        .fill(outlineColor.opacity(0.25))
                        .frame(width: frame.width, height: 6)
                        .position(x: frame.midX, y: frame.minY + 3)

                    ForEach(AgentParkingPosition.allCases) { position in
                        let dotPosition = absolutePoint(for: position, in: frame)
                        Button {
                            selection = position
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color.primary.opacity(0.001))
                                    .frame(width: hitTargetSize, height: hitTargetSize)

                                Circle()
                                    .fill(position == selection ? selectedColor : Color.clear)
                                    .overlay(
                                        Circle().stroke(
                                            position == selection ? selectedColor : outlineColor,
                                            lineWidth: position == selection ? 0 : 1.5
                                        )
                                    )
                                    .frame(width: dotSize, height: dotSize)

                                if position == selection || position == activeDragPosition {
                                    ParkingCornerDragIndicator(
                                        tint: position == activeDragPosition ? selectedColor : outlineColor.opacity(0.82),
                                        isActive: position == activeDragPosition
                                    )
                                }
                            }
                            .frame(width: hitTargetSize, height: hitTargetSize)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(position.label)
                        .position(x: dotPosition.x, y: dotPosition.y)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named(coordinateSpaceName))
                                .onChanged { value in
                                    let clampedLocation = CGPoint(
                                        x: min(max(value.location.x, frame.minX), frame.maxX),
                                        y: min(max(value.location.y, frame.minY), frame.maxY)
                                    )
                                    let basePoint = baseAbsolutePoint(for: position, in: frame)
                                    let previewOffset = CGSize(
                                        width: clampedLocation.x - basePoint.x,
                                        height: clampedLocation.y - basePoint.y
                                    )
                                    selection = position
                                    activeDragPosition = position
                                    dragPreviewOffsets[position] = previewOffset
                                    calibrationChanged(
                                        position,
                                        screenOffset(from: previewOffset, previewFrame: frame)
                                    )
                                }
                                .onEnded { _ in
                                    activeDragPosition = nil
                                }
                        )
                    }
                }
                .coordinateSpace(name: coordinateSpaceName)
            }
            .frame(height: 176)
            .padding(.vertical, 6)

            Text(activeDragPosition == selection ? "\(selection.label) — drag to correct placement" : selection.label)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
    }

    private var mainScreenAspectRatio: CGFloat {
        guard let frame = NSScreen.main?.frame, frame.width > 0, frame.height > 0 else {
            return 16.0 / 10.0
        }
        return frame.width / frame.height
    }

    private func previewRect(in size: CGSize) -> CGRect {
        let availableHeight = size.height
        let availableWidth = size.width
        let aspectRatio = mainScreenAspectRatio
        let widthFromHeight = availableHeight * aspectRatio
        let heightFromWidth = availableWidth / aspectRatio
        let width: CGFloat
        let height: CGFloat
        if widthFromHeight <= availableWidth {
            width = widthFromHeight
            height = availableHeight
        } else {
            width = availableWidth
            height = heightFromWidth
        }
        let originX = (availableWidth - width) / 2
        let originY = (availableHeight - height) / 2
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    private func absolutePoint(for position: AgentParkingPosition, in frame: CGRect) -> CGPoint {
        let basePoint = baseAbsolutePoint(for: position, in: frame)
        let previewOffset = dragPreviewOffsets[position]
            ?? previewOffset(from: AgentParkingPosition.calibrationOffset(for: position), previewFrame: frame)
        return CGPoint(
            x: min(max(basePoint.x + previewOffset.width, frame.minX), frame.maxX),
            y: min(max(basePoint.y + previewOffset.height, frame.minY), frame.maxY)
        )
    }

    private func baseAbsolutePoint(for position: AgentParkingPosition, in frame: CGRect) -> CGPoint {
        let anchor = position.normalizedAnchor
        return CGPoint(
            x: frame.minX + anchor.x * frame.width,
            y: frame.minY + anchor.y * frame.height
        )
    }

    private func previewOffset(from screenOffset: CGSize, previewFrame frame: CGRect) -> CGSize {
        CGSize(
            width: screenOffset.width * frame.width / max(mainScreenSize.width, 1),
            height: -screenOffset.height * frame.height / max(mainScreenSize.height, 1)
        )
    }

    private func screenOffset(from previewOffset: CGSize, previewFrame frame: CGRect) -> CGSize {
        CGSize(
            width: previewOffset.width / max(frame.width, 1) * mainScreenSize.width,
            height: -previewOffset.height / max(frame.height, 1) * mainScreenSize.height
        )
    }

    private var mainScreenSize: CGSize {
        guard let frame = NSScreen.main?.frame, frame.width > 0, frame.height > 0 else {
            return CGSize(width: 1600, height: 1000)
        }
        return frame.size
    }
}

private struct ParkingCornerDragIndicator: View {
    let tint: Color
    let isActive: Bool

    var body: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { index in
                ParkingCornerBracket()
                    .stroke(tint, style: StrokeStyle(lineWidth: isActive ? 2.2 : 1.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 14)
                    .rotationEffect(.degrees(Double(index) * 90))
                    .offset(x: index == 0 || index == 3 ? -13 : 13, y: index < 2 ? -13 : 13)
            }
        }
        .frame(width: 44, height: 44)
        .opacity(isActive ? 1 : 0.72)
    }
}

private struct ParkingCornerBracket: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        return path
    }
}

private enum KlickTutorialAnchor: String, Hashable {
    case voiceModel, microphone, screenRecording, voiceControls, sidebar
}

private struct KlickTutorialStep {
    let section: KlickSettingsSection
    let anchor: KlickTutorialAnchor?
    let title: String
    let body: String
}

private struct KlickTutorialAnchorPreferenceKey: PreferenceKey {
    static let defaultValue: [KlickTutorialAnchor: CGRect] = [:]

    static func reduce(
        value: inout [KlickTutorialAnchor: CGRect],
        nextValue: () -> [KlickTutorialAnchor: CGRect]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct KlickTutorialAnchorModifier: ViewModifier {
    let anchor: KlickTutorialAnchor?

    func body(content: Content) -> some View {
        content.background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: KlickTutorialAnchorPreferenceKey.self,
                    value: anchor.map { [$0: proxy.frame(in: .named("klickTutorialSpace"))] } ?? [:]
                )
            }
        )
    }
}

private extension View {
    func klickTutorialAnchor(_ anchor: KlickTutorialAnchor) -> some View {
        modifier(KlickTutorialAnchorModifier(anchor: anchor))
    }

    func klickTutorialAnchor(_ anchor: KlickTutorialAnchor, isActive: Bool) -> some View {
        modifier(KlickTutorialAnchorModifier(anchor: isActive ? anchor : nil))
    }
}

private struct KlickTutorialOverlay: View {
    let steps: [KlickTutorialStep]
    let stepIndex: Int
    let anchorFrames: [KlickTutorialAnchor: CGRect]
    let isTransitioningSection: Bool
    let onBack: () -> Void
    let onNext: () -> Void
    let onSkip: () -> Void

    @State private var cardSize: CGSize = CGSize(width: 300, height: 156)

    private let cardWidth: CGFloat = 300
    private let spotlightPadding: CGFloat = 6
    private let spotlightCornerRadius: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            if !steps.isEmpty {
                let safeIndex = min(max(stepIndex, 0), steps.count - 1)
                let step = steps[safeIndex]
                let rawRect = step.anchor.flatMap { anchorFrames[$0] } ?? .zero
                let hasValidAnchor = !isTransitioningSection
                    && rawRect != .zero
                    && rawRect.width > 1
                    && rawRect.height > 1
                let cutoutRect = hasValidAnchor
                    ? rawRect.insetBy(dx: -spotlightPadding, dy: -spotlightPadding)
                    : .zero

                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.45)

                        if hasValidAnchor {
                            RoundedRectangle(cornerRadius: spotlightCornerRadius, style: .continuous)
                                .fill(Color.black)
                                .frame(width: cutoutRect.width, height: cutoutRect.height)
                                .position(x: cutoutRect.midX, y: cutoutRect.midY)
                                .blendMode(.destinationOut)
                        }
                    }
                    .compositingGroup()
                    .allowsHitTesting(false)

                    if hasValidAnchor {
                        RoundedRectangle(cornerRadius: spotlightCornerRadius, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.85), lineWidth: 2)
                            .frame(width: cutoutRect.width, height: cutoutRect.height)
                            .position(x: cutoutRect.midX, y: cutoutRect.midY)
                            .allowsHitTesting(false)
                    }

                    if !isTransitioningSection {
                        tutorialCard(step: step, stepIndex: safeIndex, totalSteps: steps.count)
                            .frame(width: cardWidth)
                            .background(
                                GeometryReader { cardProxy in
                                    Color.clear
                                        .onAppear {
                                            cardSize = cardProxy.size
                                        }
                                        .onChange(of: cardProxy.size) { _, newSize in
                                            cardSize = newSize
                                        }
                                }
                            )
                            .position(cardPosition(for: cutoutRect, in: geometry.size))
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        }
    }

    private func tutorialCard(step: KlickTutorialStep, stepIndex: Int, totalSteps: Int) -> some View {
        let isLastStep = stepIndex >= totalSteps - 1
        return VStack(alignment: .leading, spacing: 10) {
            Text("Step \(stepIndex + 1) of \(totalSteps)")
                .clickyInterfaceFont(size: 11, weight: .medium)
                .foregroundColor(.secondary)

            Text(step.title)
                .clickyInterfaceFont(size: 15, weight: .semibold)
                .foregroundColor(.primary)

            Text(step.body)
                .clickyInterfaceFont(size: 13, weight: .regular)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Skip", action: onSkip)
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)

                Spacer()

                Button("Back", action: onBack)
                    .buttonStyle(.bordered)
                    .disabled(stepIndex == 0)

                Button(isLastStep ? "Done" : "Next", action: onNext)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 18, x: 0, y: 8)
    }

    private func cardPosition(for cutoutRect: CGRect, in containerSize: CGSize) -> CGPoint {
        let margin: CGFloat = 16
        let gap: CGFloat = 14
        let effectiveWidth = cardWidth
        let effectiveHeight = cardSize.height > 1 ? cardSize.height : 156

        guard cutoutRect != .zero else {
            return CGPoint(x: containerSize.width / 2, y: containerSize.height / 2)
        }

        let minX = margin + effectiveWidth / 2
        let maxX = max(minX, containerSize.width - margin - effectiveWidth / 2)
        let clampedX = min(max(cutoutRect.midX, minX), maxX)

        let minY = margin + effectiveHeight / 2
        let maxY = max(minY, containerSize.height - margin - effectiveHeight / 2)

        let aboveY = cutoutRect.minY - gap - effectiveHeight / 2
        let belowY = cutoutRect.maxY + gap + effectiveHeight / 2

        let chosenY: CGFloat
        if cutoutRect.minY - gap - effectiveHeight >= margin {
            chosenY = aboveY
        } else if cutoutRect.maxY + gap + effectiveHeight <= containerSize.height - margin {
            chosenY = belowY
        } else {
            let spaceAbove = cutoutRect.minY - margin
            let spaceBelow = containerSize.height - cutoutRect.maxY - margin
            chosenY = spaceBelow >= spaceAbove ? belowY : aboveY
        }

        let clampedY = min(max(chosenY, minY), maxY)
        return CGPoint(x: clampedX, y: clampedY)
    }
}

private struct KlickApplyButtonAppearance: ViewModifier {
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(isActive ? Color.green : Color.secondary.opacity(0.35))
            .foregroundStyle(isActive ? Color.white : Color.secondary)
            .shadow(
                color: isActive ? Color.green.opacity(0.35) : Color.clear,
                radius: isActive ? 4 : 0,
                y: isActive ? 1 : 0
            )
            .animation(.easeInOut(duration: 0.15), value: isActive)
    }
}
