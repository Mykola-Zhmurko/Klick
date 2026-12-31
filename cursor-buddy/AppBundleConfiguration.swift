//
//  AppBundleConfiguration.swift
//  cursor-buddy
//
//  Shared helper for reading runtime configuration from the built app bundle.
//

import Darwin
import Foundation
import OSLog
import Security

nonisolated enum KlickAnswerMode: String, CaseIterable, Identifiable {
    case automatic
    case textOnly
    case voiceOnly

    var id: String { rawValue }
    var label: String {
        switch self {
        case .automatic: return "Automatic (match input)"
        case .textOnly: return "Text only"  
        case .voiceOnly: return "Voice only"
        }
    }
}

nonisolated enum AppBundleConfiguration {
    private static let logger = Logger(subsystem: "com.jkneen.openclicky", category: "Configuration")
    #if DEBUG
    static let defaultAllowDevelopmentOverrides = true
    #else
    static let defaultAllowDevelopmentOverrides = false
    #endif

    /// Bundled setup reference (`OpenClickySetupReference.md`) appended to the
    /// API-mode main model prompt so Klick can explain and perform its own setup.
    static var bundledSetupReferenceText: String {
        guard let url = Bundle.main.url(forResource: "OpenClickySetupReference", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Validates that `candidateURL` resolves (after symlink expansion) to a
    /// regular file inside `bundleRootURL`, optionally verifying executability.
    /// Rejects paths or symlinks escaping the bundle root as well as
    /// directories, FIFOs, sockets, or missing paths.
    static func validatedBundledFileURL(
        at candidateURL: URL,
        withinBundleRoot bundleRootURL: URL,
        requireExecutable: Bool = true,
        fileManager: FileManager = .default
    ) -> URL? {
        let resolvedBundleRoot = bundleRootURL.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedCandidate = candidateURL.standardizedFileURL.resolvingSymlinksInPath()
        let bundlePrefix = resolvedBundleRoot.path.hasSuffix("/")
            ? resolvedBundleRoot.path
            : resolvedBundleRoot.path + "/"
        guard resolvedCandidate.path.hasPrefix(bundlePrefix) else {
            return nil
        }
        var st = stat()
        guard Darwin.lstat(resolvedCandidate.path, &st) == 0,
              (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            return nil
        }
        if requireExecutable {
            guard fileManager.isExecutableFile(atPath: resolvedCandidate.path) else {
                return nil
            }
        }
        return resolvedCandidate
    }

    static func validatedBundledFileURL(
        at candidateURL: URL,
        in bundle: Bundle = .main,
        requireExecutable: Bool = true,
        fileManager: FileManager = .default
    ) -> URL? {
        validatedBundledFileURL(
            at: candidateURL,
            withinBundleRoot: bundle.bundleURL,
            requireExecutable: requireExecutable,
            fileManager: fileManager
        )
    }
    static let userAnthropicAPIKeyDefaultsKey = "openClickyAnthropicAPIKey"
    static let userElevenLabsAPIKeyDefaultsKey = "openClickyElevenLabsAPIKey"
    static let userElevenLabsVoiceIDDefaultsKey = "openClickyElevenLabsVoiceID"
    static let userCartesiaAPIKeyDefaultsKey = "openClickyCartesiaAPIKey"
    static let userCartesiaVoiceIDDefaultsKey = "openClickyCartesiaVoiceID"
    static let userOpenAIRealtimeVoiceIDDefaultsKey = "openClickyOpenAIRealtimeVoiceID"
    static let userMicrosoftEdgeVoiceIDDefaultsKey = "openClickyMicrosoftEdgeVoiceID"
    /// Deepgram TTS reuses the existing Deepgram STT API key
    /// (`userDeepgramAPIKeyDefaultsKey`). Only the voice/model is
    /// TTS-specific.
    static let userDeepgramTTSVoiceDefaultsKey = "openClickyDeepgramTTSVoice"
    static let userDeepgramVoiceAgentThinkModelDefaultsKey = "openClickyDeepgramVoiceAgentThinkModel"
    static let userLocalAudioBaseURLDefaultsKey = "openClickyLocalAudioBaseURL"
    static let userLocalAudioPythonPathDefaultsKey = "openClickyLocalAudioPythonPath"
    static let userLocalAudioHostDefaultsKey = "openClickyLocalAudioHost"
    static let userLocalAudioPortDefaultsKey = "openClickyLocalAudioPort"
    static let userLocalAudioTTSModelIDDefaultsKey = "openClickyLocalAudioTTSModelID"
    static let userLocalAudioTTSVoiceDefaultsKey = "openClickyLocalAudioTTSVoice"
    static let userLocalAudioSTTModelIDDefaultsKey = "openClickyLocalAudioSTTModelID"
    static let userLocalAudioSTTLanguageDefaultsKey = "openClickyLocalAudioSTTLanguage"
    static let userCloudTTSBaseURLDefaultsKey = "openClickyCloudTTSBaseURL"
    static let userCloudTTSModelIDDefaultsKey = "openClickyCloudTTSModelID"
    static let userCloudTTSVoiceDefaultsKey = "openClickyCloudTTSVoice"
    static let userCloudTTSLanguageDefaultsKey = "openClickyCloudTTSLanguage"
    static let userCloudTTSVoiceByLanguageKeyPrefix = "openClickyCloudTTSVoice_"

    static func userCloudTTSVoiceDefaultsKey(forLanguageCode code: String) -> String {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(userCloudTTSVoiceByLanguageKeyPrefix)\(normalized)"
    }
    static let userCloudTTSAPIKeyDefaultsKey = "openClickyCloudTTSAPIKey"
    static let userCloudSTTBaseURLDefaultsKey = "openClickyCloudSTTBaseURL"
    static let userCloudSTTModelIDDefaultsKey = "openClickyCloudSTTModelID"
    static let userCloudSTTAPIKeyDefaultsKey = "openClickyCloudSTTAPIKey"
    static let userLocalEndpointTTSBaseURLDefaultsKey = "openClickyLocalEndpointTTSBaseURL"
    static let userLocalEndpointTTSModelIDDefaultsKey = "openClickyLocalEndpointTTSModelID"
    static let userLocalEndpointTTSVoiceDefaultsKey = "openClickyLocalEndpointTTSVoice"
    static let userLocalEndpointTTSAPIKeyDefaultsKey = "openClickyLocalEndpointTTSAPIKey"
    static let userLocalEndpointSTTBaseURLDefaultsKey = "openClickyLocalEndpointSTTBaseURL"
    static let userLocalEndpointSTTModelIDDefaultsKey = "openClickyLocalEndpointSTTModelID"
    static let userLocalEndpointSTTAPIKeyDefaultsKey = "openClickyLocalEndpointSTTAPIKey"
    static let defaultLocalAudioSTTLanguage = "de"
    static let defaultLocalAudioHost = "127.0.0.1"
    static let defaultLocalAudioPort = 8010
    static let defaultLocalAudioBaseURL = "http://127.0.0.1:8010"
    static let defaultLocalAudioPythonPrimaryDisplayPath = "~/clicky-audio/.venv/bin/python"
    static let defaultLocalAudioPythonFallbackDisplayPath = "~/clicky-audio/venv/bin/python"
    static let defaultLocalAudioTTSModelID = "mlx-community/Qwen3-TTS-12Hz-0.6B-CustomVoice-8bit"
    static let defaultLocalAudioSTTModelID = "mlx-community/parakeet-tdt-0.6b-v3"
    static let userTTSProviderDefaultsKey = "openClickyTTSProvider"
    static let defaultAnswerMode: KlickAnswerMode = .automatic
    static let userAnswerModeDefaultsKey = "openClickyAnswerMode"
    static let openClickyVoicePlaybackVolumeDefaultsKey = "openClickyVoicePlaybackVolume"
    static let defaultVoicePlaybackVolume = 0.45
    static let userSpeculativePreFireDefaultsKey = "openClickySpeculativePreFireEnabled"
    static let userVoiceResponseCaptionsEnabledDefaultsKey = "openClickyVoiceResponseCaptionsEnabled"
    static let userVoiceResponseCaptionFontDefaultsKey = "openClickyVoiceResponseCaptionFont"
    static let userVoiceResponseCaptionOpacityDefaultsKey = "openClickyVoiceResponseCaptionOpacity"
    static let defaultVoiceResponseCaptionOpacity = 0.92
    static let userAppFontDefaultsKey = "openClickyAppFont"
    static let userAppTitleFontSizeDefaultsKey = "openClickyAppTitleFontSize"
    static let userAppBodyFontSizeDefaultsKey = "openClickyAppBodyFontSize"
    static let userAppSubtextFontSizeDefaultsKey = "openClickyAppSubtextFontSize"
    static let userAppLineSpacingDefaultsKey = "openClickyAppLineSpacing"
    static let userAppBoldTextDefaultsKey = "openClickyAppBoldTextEnabled"
    static let userInterfaceTextSizeDefaultsKey = "openClickyInterfaceTextSize"
    static let userCodexAgentAPIKeyDefaultsKey = "openClickyCodexAgentAPIKey"
    static let userAssemblyAIAPIKeyDefaultsKey = "openClickyAssemblyAIAPIKey"
    static let userDeepgramAPIKeyDefaultsKey = "openClickyDeepgramAPIKey"
    static let userTripoAPIKeyDefaultsKey = "OpenClicky.Tripo3D.APIKey"
    static let userVoiceTranscriptionProviderDefaultsKey = "openClickyVoiceTranscriptionProvider"
    static let userVoiceActivationModeDefaultsKey = "openClickyVoiceActivationMode"
    static let userWakePhraseDefaultsKey = "openClickyWakeWordPhrase"
    static let userWakeWordSpeakingWaitSecondsDefaultsKey = "openClickyWakeWordSpeakingWaitSeconds"
    static let defaultWakeWordSpeakingWaitSeconds: TimeInterval = 3.0
    static let minimumWakeWordSpeakingWaitSeconds: TimeInterval = 1.0
    static let maximumWakeWordSpeakingWaitSeconds: TimeInterval = 10.0
    static let userCameraDeviceIDDefaultsKey = "openClickyCameraDeviceID"
    static let userCameraVoiceContextEnabledDefaultsKey = "openClickyCameraVoiceContextEnabled"
    static let userAdvancedModeDefaultsKey = "openClickyAdvancedModeEnabled"
    static let userComputerUseBackendDefaultsKey = "openClickyComputerUseBackend"
    static let userNativeComputerUseDefaultsKey = "openClickyNativeComputerUseEnabled"
    static let userMCPDeveloperDocsEnabledDefaultsKey = "openClickyMCPDeveloperDocsEnabled"
    static let userMCPComposioConnectEnabledDefaultsKey = "openClickyMCPComposioConnectEnabled"
    static let userMCPComputerUseEnabledDefaultsKey = "openClickyMCPComputerUseEnabled"
    static let userMCPCuaDriverCommandDefaultsKey = "openClickyMCPCuaDriverCommand"
    static let userExternalInferenceProxyEnabledDefaultsKey = "openClickyExternalInferenceProxyEnabled"
    static let userVisualDrawingOverlayToolsEnabledDefaultsKey = "openClickyVisualDrawingOverlayToolsEnabled"
    static let userGmailOAuthToolsEnabledDefaultsKey = "openClickyGmailOAuthToolsEnabled"
    static let userExternalControlBridgeTokenDefaultsKey = "openClickyExternalControlBridgeToken"
    static let userAgentPlaintextProviderSyncEnabledDefaultsKey = "openClickyAgentPlaintextProviderSyncEnabled"
    static let userDesktopNotificationsEnabledDefaultsKey = "openClickyDesktopNotificationsEnabled"
    static let userAgentCompletionVoiceEnabledDefaultsKey = "openClickyAgentCompletionVoiceEnabled"
    static let connectedCLIHarnessIDDefaultsKey = "connectedCLIHarnessID"
    static let userWidgetsEnabledDefaultsKey = "openClickyWidgetsEnabled"
    static let userWidgetsIncludeAgentTaskNamesDefaultsKey = "openClickyWidgetsIncludeAgentTaskNames"
    static let userWidgetsIncludeMemorySnippetsDefaultsKey = "openClickyWidgetsIncludeMemorySnippets"
    static let userWidgetsIncludeFocusedAppContextDefaultsKey = "openClickyWidgetsIncludeFocusedAppContext"
    static let userGlassOpacityDefaultsKey = "openClickyGlassOpacity"
    static let userGlassFrostingDefaultsKey = "openClickyGlassFrosting"
    static let userThemeDefaultsKey = "openClickyThemeAppearance"
    /// Hold push-to-talk and circle a region while speaking.
    static let userCircleWhileTalkingEnabledDefaultsKey = "openClickyCircleWhileTalkingEnabled"
    /// When true, sample only while the primary mouse button is dragged during PTT hold.
    /// When false (default), any mouse movement while holding the key draws — no click needed.
    static let userCircleWhileTalkingRequireClickDefaultsKey = "openClickyCircleWhileTalkingRequireClick"
    static let appGroupIdentifier = "group.com.jkneen.openclicky"

    static func registerDefaults() {
        // Theme setting removed; follow the macOS system appearance again.
        UserDefaults.standard.removeObject(forKey: userThemeDefaultsKey)
        UserDefaults.standard.register(defaults: [
            userAgentCompletionVoiceEnabledDefaultsKey: true,
            userWidgetsEnabledDefaultsKey: true,
            userWidgetsIncludeAgentTaskNamesDefaultsKey: true,
            userWidgetsIncludeMemorySnippetsDefaultsKey: true,
            userWidgetsIncludeFocusedAppContextDefaultsKey: true,
            userCircleWhileTalkingEnabledDefaultsKey: true,
            userCircleWhileTalkingRequireClickDefaultsKey: false,
            KlickUpdateChecker.automaticCheckDefaultsKey: true
        ])
    }

    static func isCircleWhileTalkingEnabled() -> Bool {
        userDefaultsBool(forKey: userCircleWhileTalkingEnabledDefaultsKey, defaultValue: true)
    }

    static func isCircleWhileTalkingRequireClickEnabled() -> Bool {
        // Hands-free by default: holding push-to-talk and moving the mouse is
        // enough to draw the selection. Click-and-drag only when a user
        // explicitly switched it on.
        userDefaultsBool(forKey: userCircleWhileTalkingRequireClickDefaultsKey, defaultValue: false)
    }

    static func connectedCLIHarnessID(defaults: UserDefaults = .standard) -> String? {
        normalizedConfigurationValue(defaults.string(forKey: connectedCLIHarnessIDDefaultsKey))
    }

    static func setConnectedCLIHarnessID(_ id: String?, defaults: UserDefaults = .standard) {
        if let normalized = normalizedConfigurationValue(id) {
            defaults.set(normalized, forKey: connectedCLIHarnessIDDefaultsKey)
        } else {
            defaults.removeObject(forKey: connectedCLIHarnessIDDefaultsKey)
        }
    }

    static func anthropicAPIKey() -> String? {
        let configuredAnthropicAPIKey = userDefaultsValue(forKey: userAnthropicAPIKeyDefaultsKey) ?? stringValue(
            forKey: "AnthropicAPIKey",
            environmentKeys: ["ANTHROPIC_API_KEY"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "ANTHROPIC_API_KEY")

        guard let configuredAnthropicAPIKey else { return nil }
        // A custom ANTHROPIC_BASE_URL (e.g. a MiniMax or other Anthropic-compatible
        // provider) implies keys won't follow Anthropic's own "sk-ant-api" prefix.
        if usesCustomAnthropicBaseURL {
            return configuredAnthropicAPIKey
        }
        return configuredAnthropicAPIKey.hasPrefix("sk-ant-api") ? configuredAnthropicAPIKey : nil
    }

    static let defaultAnthropicBaseURL = "https://api.anthropic.com"

    /// Base URL for Anthropic-compatible /v1/messages requests. Lets OpenClicky
    /// point at a compatible provider (e.g. MiniMax) instead of api.anthropic.com.
    /// Falls back to the default on anything that isn't a well-formed absolute
    /// https URL (or http on a loopback host), since callers build request URLs
    /// from this with a force-unwrapped `URL(string:)!` and plaintext http to a
    /// non-loopback host would expose API keys and payloads.
    static func anthropicBaseURL() -> String {
        let configured = stringValue(
            forKey: "AnthropicBaseURL",
            environmentKeys: ["ANTHROPIC_BASE_URL"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "ANTHROPIC_BASE_URL")
        return validatedAnthropicBaseURL(configured)
    }

    static func validatedAnthropicBaseURL(_ configured: String?) -> String {
        guard let configured else { return defaultAnthropicBaseURL }

        var trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return defaultAnthropicBaseURL }

        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }

        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              components.query == nil,
              components.fragment == nil,
              components.url != nil else {
            logger.warning("Ignoring invalid AnthropicBaseURL configuration; falling back to default HTTPS endpoint.")
            return defaultAnthropicBaseURL
        }

        if scheme == "http", !isLoopbackHost(host) {
            logger.warning("Rejecting insecure HTTP AnthropicBaseURL for non-loopback host \(host, privacy: .public); falling back to default HTTPS endpoint.")
            return defaultAnthropicBaseURL
        }

        return trimmed
    }

    private static func isLoopbackHost(_ host: String) -> Bool {
        var normalized = host.lowercased()
        if normalized.hasPrefix("["), normalized.hasSuffix("]"), normalized.count >= 2 {
            normalized.removeFirst()
            normalized.removeLast()
        }
        return normalized == "localhost" || normalized == "127.0.0.1" || normalized == "::1"
    }

    static var usesCustomAnthropicBaseURL: Bool {
        anthropicBaseURL() != defaultAnthropicBaseURL
    }

    static func openAIAPIKey() -> String? {
        userDefaultsValue(forKey: userCodexAgentAPIKeyDefaultsKey) ?? stringValue(
            forKey: "OpenAIAPIKey",
            environmentKeys: ["OPENAI_API_KEY"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENAI_API_KEY")
    }

    static func gogKeyringPassword() -> String? {
        stringValue(
            forKey: "GogKeyringPassword",
            environmentKeys: ["GOG_KEYRING_PASSWORD"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "GOG_KEYRING_PASSWORD")
    }

    static func gogAccount() -> String? {
        stringValue(
            forKey: "GogAccount",
            environmentKeys: ["GOG_ACCOUNT"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "GOG_ACCOUNT")
    }

    static func gogClient() -> String? {
        stringValue(
            forKey: "GogClient",
            environmentKeys: ["GOG_CLIENT"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "GOG_CLIENT")
    }

    static func gogExecutablePath() -> String? {
        stringValue(
            forKey: "OpenClickyGogPath",
            environmentKeys: ["OPENCLICKY_GOG_PATH"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_GOG_PATH")
    }

    static func mcpDeveloperDocsEnabled() -> Bool {
        userDefaultsBool(forKey: userMCPDeveloperDocsEnabledDefaultsKey, defaultValue: false)
    }

    static func mcpComposioConnectEnabled() -> Bool {
        userDefaultsBool(forKey: userMCPComposioConnectEnabledDefaultsKey, defaultValue: false)
    }

    static func mcpComputerUseEnabled() -> Bool {
        userDefaultsBool(forKey: userMCPComputerUseEnabledDefaultsKey, defaultValue: false)
    }

    static func mcpCuaDriverCommand(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        allowDevelopmentOverrides: Bool = defaultAllowDevelopmentOverrides
    ) -> String? {
        #if DEBUG
        if allowDevelopmentOverrides,
           let override = userDefaultsValue(forKey: userMCPCuaDriverCommandDefaultsKey)
               ?? stringValue(
                   forKey: "OpenClickyCuaDriverMCPCommand",
                   environmentKeys: [CuaDriverMCPConfiguration.environmentOverrideKey]
               )
               ?? localDevelopmentEnvironmentValue(forKey: CuaDriverMCPConfiguration.environmentOverrideKey) {
            return override
        }
        #endif
        return CuaDriverMCPConfiguration.resolvedCommandPath(
            fileManager: fileManager,
            bundle: bundle,
            allowDevelopmentOverrides: allowDevelopmentOverrides
        )
    }

    static func externalInferenceProxyEnabled() -> Bool {
        userDefaultsBool(forKey: userExternalInferenceProxyEnabledDefaultsKey, defaultValue: false)
            || normalizedConfigurationValue(ProcessInfo.processInfo.environment["OPENCLICKY_EXTERNAL_INFERENCE_PROXY_ENABLED"]) == "1"
            || normalizedConfigurationValue(ProcessInfo.processInfo.environment["OPENCLICKY_EXTERNAL_INFERENCE_PROXY_ENABLED"])?.lowercased() == "true"
    }

    static func visualDrawingOverlayToolsEnabled() -> Bool {
        let environmentValue = normalizedConfigurationValue(ProcessInfo.processInfo.environment["OPENCLICKY_VISUAL_DRAWING_OVERLAY_TOOLS_ENABLED"])
        return userDefaultsBool(forKey: userVisualDrawingOverlayToolsEnabledDefaultsKey, defaultValue: true)
            && environmentValue != "0"
            && environmentValue?.lowercased() != "false"
    }

    static func gmailOAuthToolsEnabled() -> Bool {
        let environmentValue = normalizedConfigurationValue(ProcessInfo.processInfo.environment["OPENCLICKY_GMAIL_OAUTH_TOOLS_ENABLED"])
        return userDefaultsBool(forKey: userGmailOAuthToolsEnabledDefaultsKey, defaultValue: false)
            || environmentValue == "1"
            || environmentValue?.lowercased() == "true"
    }

    static func externalControlBridgeToken() -> String? {
        userDefaultsValue(forKey: userExternalControlBridgeTokenDefaultsKey) ?? stringValue(
            forKey: "OpenClickyExternalControlBridgeToken",
            environmentKeys: ["OPENCLICKY_BRIDGE_TOKEN"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_BRIDGE_TOKEN")
    }

    static func setExternalControlBridgeToken(_ token: String?) {
        persistSecret(token ?? "", defaultsKey: userExternalControlBridgeTokenDefaultsKey)
    }

    static func agentPlaintextProviderSyncEnabled() -> Bool {
        userDefaultsBool(forKey: userAgentPlaintextProviderSyncEnabledDefaultsKey, defaultValue: false)
    }

    static func agentCompletionVoiceEnabled() -> Bool {
        userDefaultsBool(forKey: userAgentCompletionVoiceEnabledDefaultsKey, defaultValue: true)
    }

    static func assemblyAIAPIKey() -> String? {
        userDefaultsValue(forKey: userAssemblyAIAPIKeyDefaultsKey) ?? stringValue(
            forKey: "AssemblyAIAPIKey",
            environmentKeys: ["ASSEMBLYAI_API_KEY", "ASSEMBLY_AI_API_KEY"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "ASSEMBLYAI_API_KEY")
            ?? localDevelopmentEnvironmentValue(forKey: "ASSEMBLY_AI_API_KEY")
    }

    static func deepgramAPIKey() -> String? {
        userDefaultsValue(forKey: userDeepgramAPIKeyDefaultsKey) ?? stringValue(
            forKey: "DeepgramAPIKey",
            environmentKeys: ["DEEPGRAM_API_KEY"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "DEEPGRAM_API_KEY")
    }

    static func elevenLabsAPIKey() -> String? {
        userDefaultsValue(forKey: userElevenLabsAPIKeyDefaultsKey) ?? stringValue(
            forKey: "ElevenLabsAPIKey",
            environmentKeys: ["ELEVENLABS_API_KEY"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "ELEVENLABS_API_KEY")
    }

    static func elevenLabsVoiceID() -> String {
        userDefaultsValue(forKey: userElevenLabsVoiceIDDefaultsKey) ?? stringValue(
            forKey: "ElevenLabsVoiceID",
            environmentKeys: ["ELEVENLABS_VOICE_ID"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "ELEVENLABS_VOICE_ID")
        ?? "hpp4J3VqNfWAUOO0d1Us"
    }

    static func cartesiaAPIKey() -> String? {
        userDefaultsValue(forKey: userCartesiaAPIKeyDefaultsKey) ?? stringValue(
            forKey: "CartesiaAPIKey",
            environmentKeys: ["CARTESIA_API_KEY"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "CARTESIA_API_KEY")
    }

    static func tripoAPIKey() -> String? {
        userDefaultsValue(forKey: userTripoAPIKeyDefaultsKey)
            ?? stringValue(forKey: "TripoAPIKey", environmentKeys: ["TRIPO_API_KEY"])
    }

    /// Cartesia voice ID. Defaults to one of their public neutral voices.
    /// Users override via Settings → Voice → Cartesia voice ID.
    static func cartesiaVoiceID() -> String {
        userDefaultsValue(forKey: userCartesiaVoiceIDDefaultsKey) ?? stringValue(
            forKey: "CartesiaVoiceID",
            environmentKeys: ["CARTESIA_VOICE_ID"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "CARTESIA_VOICE_ID")
        ?? "a0e99841-438c-4a64-b679-ae501e7d6091"
    }

    /// OpenAI Realtime output voice. Realtime supports the built-in voice
    /// names directly; Settings stores the selected name here.
    static func openAIRealtimeVoiceID() -> String {
        userDefaultsValue(forKey: userOpenAIRealtimeVoiceIDDefaultsKey) ?? stringValue(
            forKey: "OpenAIRealtimeVoiceID",
            environmentKeys: ["OPENAI_REALTIME_VOICE_ID"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENAI_REALTIME_VOICE_ID")
        ?? "cedar"
    }

    static func cloudTTSBaseURL() -> String? {
        userDefaultsValue(forKey: userCloudTTSBaseURLDefaultsKey)
    }

    static func cloudTTSModelID() -> String? {
        userDefaultsValue(forKey: userCloudTTSModelIDDefaultsKey)
    }

    static func cloudTTSVoice() -> String? {
        userDefaultsValue(forKey: userCloudTTSVoiceDefaultsKey)
    }

    static func cloudTTSLanguage() -> String? {
        userDefaultsValue(forKey: userCloudTTSLanguageDefaultsKey)
    }

    static func cloudTTSVoice(forLanguageCode code: String) -> String? {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LocalMLXAudioTTSClient.supportedCloudTTSLanguageCodes.contains(normalized) else {
            return nil
        }
        return userDefaultsValue(forKey: userCloudTTSVoiceDefaultsKey(forLanguageCode: normalized))
    }

    static func cloudTTSVoicesByLanguageCode() -> [String: String] {
        var result: [String: String] = [:]
        for code in LocalMLXAudioTTSClient.supportedCloudTTSLanguageCodes {
            if let voice = cloudTTSVoice(forLanguageCode: code) {
                result[code] = voice
            }
        }
        return result
    }

    static func cloudTTSAPIKey() -> String? {
        userDefaultsValue(forKey: userCloudTTSAPIKeyDefaultsKey)
    }

    static func cloudSTTBaseURL() -> String? {
        userDefaultsValue(forKey: userCloudSTTBaseURLDefaultsKey)
    }

    static func cloudSTTModelID() -> String? {
        userDefaultsValue(forKey: userCloudSTTModelIDDefaultsKey)
    }

    static func cloudSTTAPIKey() -> String? {
        userDefaultsValue(forKey: userCloudSTTAPIKeyDefaultsKey)
    }

    static func localEndpointTTSBaseURL() -> String? {
        userDefaultsValue(forKey: userLocalEndpointTTSBaseURLDefaultsKey)
    }

    static func localEndpointTTSModelID() -> String? {
        userDefaultsValue(forKey: userLocalEndpointTTSModelIDDefaultsKey)
    }

    static func localEndpointTTSVoice() -> String? {
        userDefaultsValue(forKey: userLocalEndpointTTSVoiceDefaultsKey)
    }

    static func localEndpointTTSAPIKey() -> String? {
        userDefaultsValue(forKey: userLocalEndpointTTSAPIKeyDefaultsKey)
    }

    static func localEndpointSTTBaseURL() -> String? {
        userDefaultsValue(forKey: userLocalEndpointSTTBaseURLDefaultsKey)
    }

    static func localEndpointSTTModelID() -> String? {
        userDefaultsValue(forKey: userLocalEndpointSTTModelIDDefaultsKey)
    }

    static func localEndpointSTTAPIKey() -> String? {
        userDefaultsValue(forKey: userLocalEndpointSTTAPIKeyDefaultsKey)
    }

    /// Selected playback engine — defaults to "system_voice".
    static func ttsProviderRaw() -> String {
        userDefaultsValue(forKey: userTTSProviderDefaultsKey) ?? "system_voice"
    }

    /// Returns any explicitly configured Python path override (before tilde expansion),
    /// or `nil` when default discovery should be used (always `nil` in Release builds).
    static func configuredLocalAudioPythonPathOverride(
        allowDevelopmentOverrides: Bool = defaultAllowDevelopmentOverrides
    ) -> String? {
        #if DEBUG
        guard allowDevelopmentOverrides else { return nil }
        return userDefaultsValue(forKey: userLocalAudioPythonPathDefaultsKey) ?? stringValue(
            forKey: "LocalAudioPythonPath",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_PYTHON_PATH", "MLX_AUDIO_PYTHON"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_PYTHON_PATH")
        #else
        return nil
        #endif
    }

    static func bundledLocalAudioPythonCandidates(bundle: Bundle = .main) -> [URL] {
        var candidates: [URL] = []
        let relativeSubpaths = [
            ".venv/bin/python",
            "venv/bin/python",
            "bin/python",
            "bin/python3"
        ]
        if let runtime = bundle.url(forResource: "LocalAudioRuntime", withExtension: nil) {
            candidates.append(contentsOf: relativeSubpaths.map {
                runtime.appendingPathComponent($0, isDirectory: false)
            })
        }
        if let resourceURL = bundle.resourceURL {
            let runtime = resourceURL.appendingPathComponent("LocalAudioRuntime", isDirectory: true)
            candidates.append(contentsOf: relativeSubpaths.map {
                runtime.appendingPathComponent($0, isDirectory: false)
            })
        }
        return candidates
    }

    static func bundledLocalAudioPythonURL(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) -> URL? {
        for candidate in bundledLocalAudioPythonCandidates(bundle: bundle) {
            if let validated = validatedBundledFileURL(
                at: candidate,
                in: bundle,
                requireExecutable: true,
                fileManager: fileManager
            ) {
                return validated
            }
        }
        return nil
    }

    /// Validates a candidate Python binary path for `mlx_audio.server`.
    /// In Release builds only regular executable files residing inside `bundle`
    /// (after symlink resolution) are accepted.
    static func validatedLocalAudioPythonPath(
        _ rawPath: String,
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        allowDevelopmentOverrides: Bool = defaultAllowDevelopmentOverrides
    ) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        #if DEBUG
        if allowDevelopmentOverrides {
            let expanded = expandTildePreservingSymlinks(trimmed, fileManager: fileManager)
            guard fileManager.isExecutableFile(atPath: expanded) else { return nil }
            return expanded
        }
        #endif
        let candidateURL = URL(fileURLWithPath: trimmed, isDirectory: false)
        return validatedBundledFileURL(
            at: candidateURL,
            in: bundle,
            requireExecutable: true,
            fileManager: fileManager
        )?.path
    }

    /// Candidate default Python paths in priority order. Release builds only
    /// inspect bundle-relative candidates; Debug builds additionally fall back
    /// to `~/clicky-audio/.venv|venv/bin/python` (never resolving symlinks,
    /// because Python virtualenvs rely on `argv[0]` / symlink path for `sys.prefix`).
    static func defaultLocalAudioPythonCandidates(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        allowDevelopmentOverrides: Bool = defaultAllowDevelopmentOverrides
    ) -> [String] {
        var seen = Set<String>()
        var candidates: [String] = []
        for url in bundledLocalAudioPythonCandidates(bundle: bundle) {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted {
                candidates.append(path)
            }
        }
        #if DEBUG
        if allowDevelopmentOverrides {
            let home = fileManager.homeDirectoryForCurrentUser
            for path in [
                home.appendingPathComponent("clicky-audio/.venv/bin/python").path,
                home.appendingPathComponent("clicky-audio/venv/bin/python").path
            ] where seen.insert(path).inserted {
                candidates.append(path)
            }
        }
        #endif
        return candidates
    }

    /// Default Python executable path for `mlx_audio.server`.
    static func defaultLocalAudioPythonPath(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        allowDevelopmentOverrides: Bool = defaultAllowDevelopmentOverrides
    ) -> String {
        if let bundled = bundledLocalAudioPythonURL(bundle: bundle, fileManager: fileManager) {
            return bundled.path
        }
        #if DEBUG
        if allowDevelopmentOverrides {
            let home = fileManager.homeDirectoryForCurrentUser
            let devCandidates = [
                home.appendingPathComponent("clicky-audio/.venv/bin/python").path,
                home.appendingPathComponent("clicky-audio/venv/bin/python").path
            ]
            for candidate in devCandidates where fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
            return devCandidates[0]
        }
        #endif
        return ""
    }

    /// Resolved Python executable path for `mlx_audio.server`.
    /// In Release builds this only resolves a validated bundle-relative binary.
    static func localAudioPythonPath(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        allowDevelopmentOverrides: Bool = defaultAllowDevelopmentOverrides
    ) -> String {
        #if DEBUG
        if allowDevelopmentOverrides {
            if let override = configuredLocalAudioPythonPathOverride(allowDevelopmentOverrides: true) {
                return expandTildePreservingSymlinks(override, fileManager: fileManager)
            }
            return defaultLocalAudioPythonPath(
                bundle: bundle,
                fileManager: fileManager,
                allowDevelopmentOverrides: true
            )
        }
        #endif
        return bundledLocalAudioPythonURL(bundle: bundle, fileManager: fileManager)?.path ?? ""
    }

    /// Bind host for the local mlx-audio server (default `127.0.0.1`).
    static func localAudioHost() -> String {
        if let explicit = userDefaultsValue(forKey: userLocalAudioHostDefaultsKey) ?? stringValue(
            forKey: "LocalAudioHost",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_HOST", "MLX_AUDIO_HOST"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_HOST") {
            return explicit
        }
        if let legacyBaseURL = userDefaultsValue(forKey: userLocalAudioBaseURLDefaultsKey),
           let components = URLComponents(string: legacyBaseURL),
           let host = components.host,
           !host.isEmpty {
            return host
        }
        return defaultLocalAudioHost
    }

    /// Raw configured port text from UserDefaults, if any (used to validate user input honestly).
    static func rawLocalAudioPortOverride() -> String? {
        userDefaultsValue(forKey: userLocalAudioPortDefaultsKey) ?? stringValue(
            forKey: "LocalAudioPort",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_PORT", "MLX_AUDIO_PORT"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_PORT")
    }

    /// TCP port for the local mlx-audio server (default `8010`).
    static func localAudioPort() -> Int {
        if let rawPort = rawLocalAudioPortOverride(),
           let parsedPort = Int(rawPort),
           (1...65535).contains(parsedPort) {
            return parsedPort
        }
        if let legacyBaseURL = userDefaultsValue(forKey: userLocalAudioBaseURLDefaultsKey),
           let components = URLComponents(string: legacyBaseURL),
           let port = components.port,
           (1...65535).contains(port) {
            return port
        }
        return defaultLocalAudioPort
    }

    /// Builds `http://<host>:<port>` from host and port values.
    static func localAudioBaseURLString(host: String, port: Int) -> String {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedHost = trimmedHost.isEmpty ? defaultLocalAudioHost : trimmedHost
        let formattedHost: String
        if resolvedHost.contains(":"), !resolvedHost.hasPrefix("["), !resolvedHost.hasSuffix("]") {
            formattedHost = "[\(resolvedHost)]"
        } else {
            formattedHost = resolvedHost
        }
        return "http://\(formattedHost):\(port)"
    }

    /// Base URL for the local mlx-audio server (default `http://127.0.0.1:8010`).
    static func localAudioBaseURL() -> String {
        let hasExplicitHostOrPort = userDefaultsValue(forKey: userLocalAudioHostDefaultsKey) != nil
            || userDefaultsValue(forKey: userLocalAudioPortDefaultsKey) != nil
        if hasExplicitHostOrPort {
            return localAudioBaseURLString(host: localAudioHost(), port: localAudioPort())
        }
        return userDefaultsValue(forKey: userLocalAudioBaseURLDefaultsKey) ?? stringValue(
            forKey: "LocalAudioBaseURL",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_BASE_URL", "MLX_AUDIO_BASE_URL"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_BASE_URL")
        ?? localAudioBaseURLString(host: localAudioHost(), port: localAudioPort())
    }

    static func expandTildePreservingSymlinks(_ rawPath: String, fileManager: FileManager = .default) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("~") else { return trimmed }
        let homePath = fileManager.homeDirectoryForCurrentUser.path
        if trimmed == "~" {
            return homePath
        }
        if trimmed.hasPrefix("~/") {
            return homePath + "/" + String(trimmed.dropFirst(2))
        }
        return (trimmed as NSString).expandingTildeInPath
    }

    /// Model ID used for local mlx-audio TTS (`POST /v1/audio/speech`).
    static func localAudioTTSModelID() -> String {
        userDefaultsValue(forKey: userLocalAudioTTSModelIDDefaultsKey) ?? stringValue(
            forKey: "LocalAudioTTSModelID",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_TTS_MODEL"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_TTS_MODEL")
        ?? defaultLocalAudioTTSModelID
    }

    /// Optional voice name passed to local mlx-audio TTS (`POST /v1/audio/speech`).
    static func localAudioTTSVoice() -> String? {
        userDefaultsValue(forKey: userLocalAudioTTSVoiceDefaultsKey) ?? stringValue(
            forKey: "LocalAudioTTSVoice",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_TTS_VOICE"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_TTS_VOICE")
    }

    /// Model ID used for local mlx-audio STT (`POST /v1/audio/transcriptions`).
    static func localAudioSTTModelID() -> String {
        let resolved = userDefaultsValue(forKey: userLocalAudioSTTModelIDDefaultsKey) ?? stringValue(
            forKey: "LocalAudioSTTModelID",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_STT_MODEL"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_STT_MODEL")
        ?? defaultLocalAudioSTTModelID
        // whisper-small-mlx ships without preprocessor_config.json / tokenizer, so the
        // mlx-audio STT server answers "Processor not found". Fall back to the model
        // whose repo carries the tokenizer the loader needs.
        if resolved == "mlx-community/whisper-small-mlx" {
            return defaultLocalAudioSTTModelID
        }
        return resolved
    }

    /// ISO-639-1 language handed to the local STT request, so the engine cannot guess wrong.
    static func localAudioSTTLanguage() -> String {
        let resolved = userDefaultsValue(forKey: userLocalAudioSTTLanguageDefaultsKey) ?? stringValue(
            forKey: "LocalAudioSTTLanguage",
            environmentKeys: ["OPENCLICKY_LOCAL_AUDIO_STT_LANGUAGE"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "OPENCLICKY_LOCAL_AUDIO_STT_LANGUAGE")
        ?? defaultLocalAudioSTTLanguage
        let trimmed = resolved.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? defaultLocalAudioSTTLanguage : trimmed
    }

    static func voicePlaybackVolume() -> Double {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: openClickyVoicePlaybackVolumeDefaultsKey) != nil else {
            return defaultVoicePlaybackVolume
        }
        let volume = defaults.double(forKey: openClickyVoicePlaybackVolumeDefaultsKey)
        guard volume.isFinite else { return defaultVoicePlaybackVolume }
        return min(max(volume, 0.0), 1.0)
    }

    static func answerMode() -> KlickAnswerMode {
        guard let rawValue = userDefaultsValue(forKey: userAnswerModeDefaultsKey),
              let mode = KlickAnswerMode(rawValue: rawValue) else {
            return defaultAnswerMode
        }
        return mode
    }

    /// Deepgram TTS voice/model identifier. Defaults to Aura 2 Thalia
    /// (en). Verified against https://developers.deepgram.com (2026-04-26):
    /// auth uses the same `Authorization: Token <key>` as STT, model
    /// goes in `?model=` query param, output is PCM linear16 when
    /// requested via `encoding=linear16&sample_rate=22050&container=none`.
    static func deepgramTTSVoice() -> String {
        userDefaultsValue(forKey: userDeepgramTTSVoiceDefaultsKey) ?? stringValue(
            forKey: "DeepgramTTSVoice",
            environmentKeys: ["DEEPGRAM_TTS_VOICE"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "DEEPGRAM_TTS_VOICE")
        ?? "aura-2-thalia-en"
    }

    /// LLM model Deepgram Voice Agent should use for the think stage.
    static func deepgramVoiceAgentThinkModel() -> String {
        let rawModel = userDefaultsValue(forKey: userDeepgramVoiceAgentThinkModelDefaultsKey) ?? stringValue(
            forKey: "DeepgramVoiceAgentThinkModel",
            environmentKeys: ["DEEPGRAM_VOICE_AGENT_THINK_MODEL"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "DEEPGRAM_VOICE_AGENT_THINK_MODEL")
        ?? "gpt-4o-mini"
        return normalizeDeepgramVoiceAgentThinkModel(rawModel)
    }

    static func normalizeDeepgramVoiceAgentThinkModel(_ model: String) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "gpt-4o-mini" : trimmed.lowercased()
    }

    /// Microsoft Edge Read Aloud voice identifier. These are the free
    /// Edge online voices, not Azure Speech API keys.
    static func microsoftEdgeVoiceID() -> String {
        userDefaultsValue(forKey: userMicrosoftEdgeVoiceIDDefaultsKey) ?? stringValue(
            forKey: "MicrosoftEdgeVoiceID",
            environmentKeys: ["MICROSOFT_EDGE_VOICE_ID", "EDGE_TTS_VOICE"]
        ) ?? localDevelopmentEnvironmentValue(forKey: "MICROSOFT_EDGE_VOICE_ID")
            ?? localDevelopmentEnvironmentValue(forKey: "EDGE_TTS_VOICE")
        ?? "en-US-EmmaMultilingualNeural"
    }

    private static func userDefaultsBool(forKey key: String, defaultValue: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
        return UserDefaults.standard.bool(forKey: key)
    }

    private static func userDefaultsValue(forKey key: String) -> String? {
        if keychainBackedDefaultsKeys.contains(key) {
            if let keychainValue = keychainValue(forKey: key) {
                return keychainValue
            }
            if let migrated = normalizedConfigurationValue(UserDefaults.standard.string(forKey: key)) {
                _ = setKeychainValue(migrated, forKey: key)
                UserDefaults.standard.removeObject(forKey: key)
                return migrated
            }
            return nil
        }
        return normalizedConfigurationValue(UserDefaults.standard.string(forKey: key))
    }

    static func persistSecret(_ value: String, defaultsKey: String) {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedValue.isEmpty {
            deleteKeychainValue(forKey: defaultsKey)
        } else {
            _ = setKeychainValue(trimmedValue, forKey: defaultsKey)
        }
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    static func stringValue(forKey key: String, environmentKeys: [String] = []) -> String? {
        if let bundledInfoValue = normalizedConfigurationValue(Bundle.main.object(forInfoDictionaryKey: key) as? String) {
            return bundledInfoValue
        }

        guard let resourceInfoPath = Bundle.main.path(forResource: "Info", ofType: "plist"),
              let resourceInfo = NSDictionary(contentsOfFile: resourceInfoPath) else {
            return stringValueFromEnvironment(forKey: key, environmentKeys: environmentKeys)
        }

        if let resourceInfoValue = normalizedConfigurationValue(resourceInfo[key] as? String) {
            return resourceInfoValue
        }

        return stringValueFromEnvironment(forKey: key, environmentKeys: environmentKeys)
    }

    private static func stringValueFromEnvironment(forKey key: String, environmentKeys: [String]) -> String? {
        let candidateEnvironmentKeys = [key] + environmentKeys

        for environmentKey in candidateEnvironmentKeys {
            if let environmentValue = normalizedConfigurationValue(ProcessInfo.processInfo.environment[environmentKey]) {
                return environmentValue
            }
        }

        return nil
    }

    private static func localDevelopmentEnvironmentValue(forKey key: String) -> String? {
        for environmentFileURL in localDevelopmentEnvironmentFileURLs() {
            guard let fileContents = try? String(contentsOf: environmentFileURL, encoding: .utf8) else {
                continue
            }

            if let value = environmentValue(forKey: key, in: fileContents) {
                return value
            }
        }

        return nil
    }

    private static let keychainService = "com.jkneen.openclicky.secrets"

    private static let keychainBackedDefaultsKeys: Set<String> = [
        userAnthropicAPIKeyDefaultsKey,
        userElevenLabsAPIKeyDefaultsKey,
        userCartesiaAPIKeyDefaultsKey,
        userCodexAgentAPIKeyDefaultsKey,
        userCloudTTSAPIKeyDefaultsKey,
        userCloudSTTAPIKeyDefaultsKey,
        userLocalEndpointTTSAPIKeyDefaultsKey,
        userLocalEndpointSTTAPIKeyDefaultsKey,
        userAssemblyAIAPIKeyDefaultsKey,
        userDeepgramAPIKeyDefaultsKey,
        userTripoAPIKeyDefaultsKey,
        userExternalControlBridgeTokenDefaultsKey
    ]

    private static func keychainValue(forKey key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return normalizedConfigurationValue(String(data: data, encoding: .utf8))
    }

    @discardableResult
    private static func setKeychainValue(_ value: String, forKey key: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        if status != errSecItemNotFound { return false }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    private static func deleteKeychainValue(forKey key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func localDevelopmentEnvironmentFileURLs() -> [URL] {
        let fileManager = FileManager.default
        var urls: [URL] = []

        if let explicitSecretsFilePath = normalizedConfigurationValue(ProcessInfo.processInfo.environment["OPENCLICKY_SECRETS_FILE"]) {
            urls.append(URL(fileURLWithPath: explicitSecretsFilePath))
        }

        if let homeDirectory = fileManager.homeDirectoryForCurrentUser.path.removingPercentEncoding {
            urls.append(URL(fileURLWithPath: homeDirectory).appendingPathComponent(".config/openclicky/secrets.env"))
        }

        return urls
    }

    private static func environmentValue(forKey key: String, in fileContents: String) -> String? {
        for rawLine in fileContents.components(separatedBy: .newlines) {
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty, !trimmedLine.hasPrefix("#") else {
                continue
            }

            let lineWithoutExportPrefix: String
            if trimmedLine.hasPrefix("export ") {
                lineWithoutExportPrefix = String(trimmedLine.dropFirst("export ".count))
            } else {
                lineWithoutExportPrefix = trimmedLine
            }

            let keyValueParts = lineWithoutExportPrefix.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard keyValueParts.count == 2 else {
                continue
            }

            let parsedKey = keyValueParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard parsedKey == key else {
                continue
            }

            let rawValue = keyValueParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            return normalizedConfigurationValue(rawValue.trimmingMatchingQuotes())
        }

        return nil
    }

    private static func normalizedConfigurationValue(_ value: String?) -> String? {
        guard let value else { return nil }

        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else { return nil }

        // Xcode leaves unresolved build-setting placeholders in Info.plist as
        // literal strings. Treat those as missing configuration instead of
        // accidentally sending "$(KEY)" as an API key.
        if trimmedValue.hasPrefix("$("), trimmedValue.hasSuffix(")") {
            return nil
        }

        return trimmedValue
    }
}

private extension String {
    nonisolated func trimmingMatchingQuotes() -> String {
        guard count >= 2 else { return self }

        if hasPrefix("\""), hasSuffix("\"") {
            return String(dropFirst().dropLast())
        }

        if hasPrefix("'"), hasSuffix("'") {
            return String(dropFirst().dropLast())
        }

        return self
    }
}
