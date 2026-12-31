//
//  CompanionPersistence.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 3 structural refactoring).
//  Hosts settings persistence, provider/model/reasoning-effort configuration,
//  API-key persistence, voice conversation archive restoration/compaction,
//  agent parking position persistence, and bundled knowledge-index loading.
//

import AppKit
import Foundation
import OCComputerUseCore
import OCCore

@MainActor
protocol CompanionPersistenceDependencies: AnyObject {
    var persistenceSelectedTTSProvider: KlickTTSProvider { get set }
    var persistenceEffectiveTTSProvider: KlickTTSProvider { get }
    var persistenceSelectedSpeechModel: String { get set }
    var persistenceSpeculativePreFireEnabled: Bool { get set }
    var persistenceSelectedModel: String { get set }
    var persistenceSelectedComputerUseModel: String { get set }
    var persistenceCustomProviderModelID: String { get set }
    var persistenceSelectedReasoningEffort: String? { get set }
    var persistenceAvailableReasoningEfforts: [String] { get set }
    var persistenceReasoningEffortSource: String { get set }
    var persistenceReasoningEffortDiscoveryFailed: Bool { get set }
    var persistenceIsLoadingReasoningEfforts: Bool { get set }
    var persistenceSelectedComputerUseBackendID: String { get set }
    var persistenceIsAdvancedModeEnabled: Bool { get set }
    var persistenceAgentParkingPosition: AgentParkingPosition { get set }
    var persistenceIsClickyCursorEnabled: Bool { get set }
    var persistenceIsSelfSettingsChangeEnabled: Bool { get set }
    var persistenceIsActivationShortcutEnabled: Bool { get set }
    var persistenceVoiceActivationMode: KlickVoiceActivationMode { get set }
    var persistenceIsOverlayVisible: Bool { get set }
    var persistenceIsWakeWordPausedByShortcut: Bool { get set }
    var persistenceConversationHistory: [VoiceConversationExchange] { get set }
    var persistenceIsCompressingContext: Bool { get set }
    var persistenceLastVoiceUserTranscript: String? { get }
    var persistenceLastVoiceUserTranscriptAt: Date? { get }
    var persistencePreviousVoiceUserTranscript: String? { get }
    var persistencePreviousVoiceUserTranscriptAt: Date? { get }
    var persistenceBundledKnowledgeIndex: OCCore.WikiManager.Index { get set }
    var persistenceShouldUseLocalMLXAudioTTS: Bool { get }
    var persistenceShouldUseSystemVoiceTTS: Bool { get }
    var persistenceShouldBypassOpenAIRealtimeForCustomEndpoint: Bool { get }
    var persistenceShouldBypassOpenAIRealtimeForLocalAudio: Bool { get }
    var persistenceBuddyDictationManager: BuddyDictationManager { get }
    var persistenceLocalMLXAudioServerController: LocalMLXAudioServerController { get }
    var persistenceLocalMLXAudioTTSClient: LocalMLXAudioTTSClient { get }
    var persistenceVoiceTTSClient: any KlickTTSClient { get }
    var persistenceOpenAIRealtimeSpeechClient: OpenAIRealtimeSpeechClient { get }
    var persistenceOpenAIRealtimeSpeechClientIfInitialized: OpenAIRealtimeSpeechClient? { get }
    var persistenceDeepgramVoiceAgentClient: DeepgramVoiceAgentClient { get }
    var persistenceMicrosoftEdgeTTSClient: MicrosoftEdgeTTSClient { get }
    var persistenceCartesiaTTSClient: CartesiaTTSClient { get }
    var persistenceElevenLabsTTSClient: ElevenLabsTTSClient { get }
    var persistenceClaudeAPI: ClaudeAPI { get }
    var persistenceOpenAIAPI: OpenAIAPI { get }
    var persistenceClaudeAgentSDKAPI: ClaudeAgentSDKAPI? { get }
    var persistenceCodexVoiceSession: CodexVoiceSession { get }
    var persistenceCodexHomeManager: CodexHomeManager { get }
    var persistenceCodexAgentSession: CodexAgentSession { get }
    var persistenceCodexAgentSessions: [CodexAgentSession] { get }
    var persistenceBackgroundComputerUseController: KlickBackgroundComputerUseController { get }
    var persistenceCodexHUDWindowManager: CodexHUDWindowManager { get }
    var persistenceOverlayWindowManager: OverlayWindowManager { get }
    var persistenceGlobalPushToTalkShortcutMonitor: GlobalPushToTalkShortcutMonitor { get }
    var persistenceWakeWordManager: KlickWakeWordManager { get }
    func persistenceNotifyObjectWillChange()
    func persistenceInvalidateDeepgramTTSClient(reason: String)
    func persistenceWarmDeepgramTTSClientIfActive()
    func persistenceStopSystemVoiceSpeech()
    func persistenceSyncLocalMLXAudioServerLifecycle(stopReason: String, fromMainModelSwitch: Bool)
    func persistenceWarmRealtimeVoiceInputIfNeeded(reason: String)
    func persistenceDiscardActiveSpeculativeFire(reason: String)
    func persistenceShowAgentDockWindowNearCurrentScreenIfShowing()
    func persistenceCurrentVoiceResponseSystemPrompt() -> String
    func persistenceCancelTransientHideTask()
    func persistenceShowCursorOverlayIfAvailable()
    func persistenceStartWakeWordListeningIfNeeded(reason: String)
    func persistenceAnalyzeVoiceResponseForContextSummary(systemPrompt: String, userPrompt: String) async throws -> String
    func persistenceIsReferentialAgentInstruction(_ instruction: String) -> Bool
}

/// Hosts settings persistence, state restoration, conversation-archive
/// compaction, and bundled knowledge-index loading extracted from
/// `CompanionManager`.
@MainActor
final class CompanionPersistence {
    private weak var dependencies: (any CompanionPersistenceDependencies)?

    init(dependencies: any CompanionPersistenceDependencies) {
        self.dependencies = dependencies
    }

    var compactedVoiceConversationArchive: String?
    private var isCompressingVoiceArchive = false
    static let activeVoiceConversationHistoryLimit = 8
    static let compactedVoiceConversationArchiveCharacterLimit = 2_400
    static let compactedVoiceConversationArchiveDefaultsKey = "openClickyCompactedVoiceConversationArchive"
    static let compactedVoiceConversationArchiveUpdatedAtDefaultsKey = "openClickyCompactedVoiceConversationArchiveUpdatedAt"
    private var reasoningEffortResolutionGeneration: UInt64 = 0

    // MARK: - Local Audio / Cloud / Local-Endpoint / TTS Voice & Provider Settings

    func setLocalAudioPythonPath(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioPythonPathDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalAudioPythonPathDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalAudioHost(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioHostDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalAudioHostDefaultsKey)
        }
        syncLocalAudioBaseURLFromHostAndPort(
            hostOverride: trimmed.isEmpty ? AppBundleConfiguration.defaultLocalAudioHost : trimmed,
            portOverride: nil
        )
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalAudioPort(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioPortDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalAudioPortDefaultsKey)
        }
        let portOverride: Int?
        if trimmed.isEmpty {
            portOverride = AppBundleConfiguration.defaultLocalAudioPort
        } else if let parsed = Int(trimmed), (1...65535).contains(parsed) {
            portOverride = parsed
        } else {
            portOverride = nil
        }
        syncLocalAudioBaseURLFromHostAndPort(hostOverride: nil, portOverride: portOverride)
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    private func syncLocalAudioBaseURLFromHostAndPort(hostOverride: String?, portOverride: Int?) {
        let hasHost = UserDefaults.standard.string(forKey: AppBundleConfiguration.userLocalAudioHostDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let hasPort = UserDefaults.standard.string(forKey: AppBundleConfiguration.userLocalAudioPortDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false

        if !hasHost && !hasPort {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioBaseURLDefaultsKey)
            return
        }

        let host = hostOverride ?? AppBundleConfiguration.localAudioHost()
        let port = portOverride ?? AppBundleConfiguration.localAudioPort()
        let baseURL = AppBundleConfiguration.localAudioBaseURLString(host: host, port: port)
        UserDefaults.standard.set(baseURL, forKey: AppBundleConfiguration.userLocalAudioBaseURLDefaultsKey)
    }

    func setLocalAudioBaseURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioBaseURLDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalAudioBaseURLDefaultsKey)
        }
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalAudioTTSModelID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioTTSModelIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalAudioTTSModelIDDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalAudioTTSVoice(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioTTSVoiceDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalAudioTTSVoiceDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalAudioSTTModelID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalAudioSTTModelIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalAudioSTTModelIDDefaultsKey)
        }
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudTTSBaseURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userCloudTTSBaseURLDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userCloudTTSBaseURLDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudTTSModelID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userCloudTTSModelIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userCloudTTSModelIDDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudTTSVoice(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userCloudTTSVoiceDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userCloudTTSVoiceDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudTTSVoice(_ value: String, forLanguageCode code: String) {
        let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LocalMLXAudioTTSClient.supportedCloudTTSLanguageCodes.contains(normalizedCode) else {
            return
        }
        let key = AppBundleConfiguration.userCloudTTSVoiceDefaultsKey(forLanguageCode: normalizedCode)
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(trimmed, forKey: key)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudTTSLanguage(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userCloudTTSLanguageDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userCloudTTSLanguageDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudTTSAPIKey(_ apiKey: String) {
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userCloudTTSAPIKeyDefaultsKey)
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudSTTBaseURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userCloudSTTBaseURLDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userCloudSTTBaseURLDefaultsKey)
        }
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudSTTModelID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userCloudSTTModelIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userCloudSTTModelIDDefaultsKey)
        }
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setCloudSTTAPIKey(_ apiKey: String) {
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userCloudSTTAPIKeyDefaultsKey)
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalEndpointTTSBaseURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalEndpointTTSBaseURLDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalEndpointTTSBaseURLDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalEndpointTTSModelID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalEndpointTTSModelIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalEndpointTTSModelIDDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalEndpointTTSVoice(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalEndpointTTSVoiceDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalEndpointTTSVoiceDefaultsKey)
        }
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalEndpointTTSAPIKey(_ apiKey: String) {
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userLocalEndpointTTSAPIKeyDefaultsKey)
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalEndpointSTTBaseURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalEndpointSTTBaseURLDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalEndpointSTTBaseURLDefaultsKey)
        }
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalEndpointSTTModelID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userLocalEndpointSTTModelIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userLocalEndpointSTTModelIDDefaultsKey)
        }
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    func setLocalEndpointSTTAPIKey(_ apiKey: String) {
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userLocalEndpointSTTAPIKeyDefaultsKey)
        dependencies?.persistenceBuddyDictationManager.refreshTranscriptionProvider()
        dependencies?.persistenceNotifyObjectWillChange()
    }

    /// Description of the saved sample for the current model + voice, nil when none exists.
    func localAudioVoiceSampleInfo() -> String? {
        let sample = TTSVoiceSampleStore.load(
            modelID: AppBundleConfiguration.localAudioTTSModelID(),
            voice: AppBundleConfiguration.localAudioTTSVoice()
        )
        guard let sample else { return nil }
        return Self.voiceSampleDescription(sample)
    }

    func localAudioVoiceSampleFolderPath() -> String {
        TTSVoiceSampleStore.directoryURL.path
    }

    /// Plays the saved sample at once; builds it only when there is none or on request.
    /// A replay never starts the server and never loads a model.
    func playOrCreateLocalAudioVoiceSample(regenerate: Bool) async -> Result<String, Error> {
        guard let dependencies else {
            return .failure(LocalMLXAudioTTSError(code: LocalMLXAudioTTSError.httpFailureCode, message: "Klick is not ready"))
        }
        let sample = TTSVoiceSampleStore.load(
            modelID: AppBundleConfiguration.localAudioTTSModelID(),
            voice: AppBundleConfiguration.localAudioTTSVoice()
        )

        if !regenerate, let sample {
            do {
                try await dependencies.persistenceLocalMLXAudioTTSClient.playSavedVoiceSample(sample)
                return .success("Saved sample played — no model load. \(Self.voiceSampleDescription(sample))")
            } catch {
                return .failure(error)
            }
        }

        if case .failure(let error) = await dependencies.persistenceLocalMLXAudioServerController.awaitReadyForRequest() {
            return .failure(error)
        }

        do {
            let created = try await dependencies.persistenceLocalMLXAudioTTSClient.createVoiceSample()
            return .success("Sample saved and played. \(Self.voiceSampleDescription(created))")
        } catch {
            let diagnostics = dependencies.persistenceLocalMLXAudioServerController.diagnosticsSummary
            let message = diagnostics.isEmpty
                ? error.localizedDescription
                : "\(error.localizedDescription)\n\nServer: \(diagnostics)"
            return .failure(LocalMLXAudioTTSError(code: LocalMLXAudioTTSError.httpFailureCode, message: message))
        }
    }

    private static let voiceSampleDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    /// Example: "11/29/26, 4:32 PM · 3.4 s · Eric"
    private static func voiceSampleDescription(_ sample: TTSVoiceSample) -> String {
        let voice = (AppBundleConfiguration.localAudioTTSVoice() ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let voiceLabel = voice.isEmpty ? "model default" : voice
        return "\(voiceSampleDateFormatter.string(from: sample.recordedAt)) · \(String(format: "%.1f", sample.seconds)) s · \(voiceLabel)"
    }

    func testLocalAudioSTT() async -> Result<String, Error> {
        await LocalMLXAudioTranscriptionProvider.testConnection()
    }

    func setDeepgramTTSVoice(_ voice: String) {
        guard let dependencies else { return }
        let trimmed = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userDeepgramTTSVoiceDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userDeepgramTTSVoiceDefaultsKey)
        }
        dependencies.persistenceInvalidateDeepgramTTSClient(reason: "deepgram_voice_updated")
        dependencies.persistenceDeepgramVoiceAgentClient.updateConfiguration(
            apiKey: AppBundleConfiguration.deepgramAPIKey(),
            voiceID: AppBundleConfiguration.deepgramTTSVoice(),
            thinkModel: AppBundleConfiguration.deepgramVoiceAgentThinkModel()
        )
        dependencies.persistenceWarmDeepgramTTSClientIfActive()
    }

    func setMicrosoftEdgeVoiceID(_ voiceID: String) {
        guard let dependencies else { return }
        let trimmed = voiceID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userMicrosoftEdgeVoiceIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userMicrosoftEdgeVoiceIDDefaultsKey)
        }
        dependencies.persistenceMicrosoftEdgeTTSClient.updateConfiguration(
            apiKey: nil,
            voiceID: AppBundleConfiguration.microsoftEdgeVoiceID()
        )
        if dependencies.persistenceSelectedTTSProvider == .microsoftEdge {
            FillerPhraseLibrary.shared.prepare(client: dependencies.persistenceMicrosoftEdgeTTSClient)
        }
    }

    func setTTSProvider(_ provider: KlickTTSProvider) {
        guard let dependencies else { return }
        let resolvedProvider = KlickTTSProvider.resolve(provider.rawValue)
        guard dependencies.persistenceSelectedTTSProvider != resolvedProvider else {
            if resolvedProvider == .localMLXAudio || resolvedProvider == .localEndpoint || resolvedProvider == .mainModel || resolvedProvider == .cloud || resolvedProvider == .systemVoice {
                DispatchQueue.main.async { [weak self] in
                    self?.dependencies?.persistenceSyncLocalMLXAudioServerLifecycle(stopReason: "provider_switched", fromMainModelSwitch: false)
                }
            }
            return
        }
        // Defer the @Published mutation to the next runloop tick — the
        // SwiftUI Picker invokes this from within a view update, and
        // setting `selectedTTSProvider` synchronously triggers a publish
        // mid-render ("Publishing changes from within view updates...").
        DispatchQueue.main.async { [weak self] in
            guard let self, let dependencies = self.dependencies else { return }
            dependencies.persistenceVoiceTTSClient.stopPlayback()
            dependencies.persistenceWakeWordManager.stopWakePlayback()
            dependencies.persistenceStopSystemVoiceSpeech()
            dependencies.persistenceSelectedTTSProvider = resolvedProvider
            UserDefaults.standard.set(resolvedProvider.rawValue, forKey: AppBundleConfiguration.userTTSProviderDefaultsKey)
            if resolvedProvider == .deepgram {
                dependencies.persistenceInvalidateDeepgramTTSClient(reason: "tts_provider_switched")
            }
            if !dependencies.persistenceShouldUseLocalMLXAudioTTS && !dependencies.persistenceShouldUseSystemVoiceTTS && dependencies.persistenceEffectiveTTSProvider != .cloud && dependencies.persistenceEffectiveTTSProvider != .localEndpoint {
                dependencies.persistenceVoiceTTSClient.warmUpConnection()
                FillerPhraseLibrary.shared.prepare(client: dependencies.persistenceVoiceTTSClient)
            }
            dependencies.persistenceSyncLocalMLXAudioServerLifecycle(stopReason: "provider_switched", fromMainModelSwitch: false)
        }
    }

    func setSelectedSpeechModel(_ model: String) {
        guard let dependencies else { return }
        let resolvedModel = KlickModelCatalog.speechModel(withID: model).id
        dependencies.persistenceSelectedSpeechModel = resolvedModel
        UserDefaults.standard.set(resolvedModel, forKey: "openClickySpeechModel")
        if dependencies.persistenceSelectedTTSProvider != .localMLXAudio && dependencies.persistenceSelectedTTSProvider != .localEndpoint && dependencies.persistenceSelectedTTSProvider != .mainModel && dependencies.persistenceSelectedTTSProvider != .cloud && dependencies.persistenceSelectedTTSProvider != .systemVoice {
            dependencies.persistenceOpenAIRealtimeSpeechClient.model = resolvedModel
            setTTSProvider(.openAIRealtime)
            dependencies.persistenceWarmRealtimeVoiceInputIfNeeded(reason: "speech_model_selected")
        }
    }

    func setOpenAIRealtimeVoiceID(_ voiceID: String) {
        guard let dependencies else { return }
        let trimmed = voiceID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userOpenAIRealtimeVoiceIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userOpenAIRealtimeVoiceIDDefaultsKey)
        }
        dependencies.persistenceOpenAIRealtimeSpeechClient.updateConfiguration(
            apiKey: AppBundleConfiguration.openAIAPIKey(),
            voiceID: AppBundleConfiguration.openAIRealtimeVoiceID()
        )
        if dependencies.persistenceSelectedTTSProvider == .openAIRealtime && !dependencies.persistenceShouldBypassOpenAIRealtimeForCustomEndpoint {
            FillerPhraseLibrary.shared.prepare(client: dependencies.persistenceOpenAIRealtimeSpeechClient)
        }
    }

    func setSpeculativePreFireEnabled(_ enabled: Bool) {
        guard let dependencies else { return }
        dependencies.persistenceSpeculativePreFireEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppBundleConfiguration.userSpeculativePreFireDefaultsKey)
        if !enabled { dependencies.persistenceDiscardActiveSpeculativeFire(reason: "disabled") }
    }

    func setCartesiaAPIKey(_ apiKey: String) {
        guard let dependencies else { return }
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userCartesiaAPIKeyDefaultsKey)
        dependencies.persistenceCartesiaTTSClient.updateConfiguration(
            apiKey: AppBundleConfiguration.cartesiaAPIKey(),
            voiceID: AppBundleConfiguration.cartesiaVoiceID()
        )
        if dependencies.persistenceSelectedTTSProvider == .cartesia {
            FillerPhraseLibrary.shared.prepare(client: dependencies.persistenceCartesiaTTSClient)
        }
    }

    func setCartesiaVoiceID(_ voiceID: String) {
        guard let dependencies else { return }
        let trimmed = voiceID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userCartesiaVoiceIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: AppBundleConfiguration.userCartesiaVoiceIDDefaultsKey)
        }
        dependencies.persistenceCartesiaTTSClient.updateConfiguration(
            apiKey: AppBundleConfiguration.cartesiaAPIKey(),
            voiceID: AppBundleConfiguration.cartesiaVoiceID()
        )
        if dependencies.persistenceSelectedTTSProvider == .cartesia {
            FillerPhraseLibrary.shared.prepare(client: dependencies.persistenceCartesiaTTSClient)
        }
    }

    // MARK: - Voice Conversation Archive Restoration, Expiry, Compaction & Summarization

    func restoreCompactedVoiceConversationArchive() {
        let restoredVoiceArchive = UserDefaults.standard
            .string(forKey: Self.compactedVoiceConversationArchiveDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let restoredVoiceArchive, !restoredVoiceArchive.isEmpty {
            compactedVoiceConversationArchive = restoredVoiceArchive
        }
    }

    func voiceConversationHistoryForAPI() -> [(userPlaceholder: String, assistantResponse: String)] {
        guard let dependencies else { return [] }
        var history: [(userPlaceholder: String, assistantResponse: String)] = []
        if let compactedVoiceConversationArchive,
           !compactedVoiceConversationArchive.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            history.append((
                userPlaceholder: "[earlier Klick voice context]",
                assistantResponse: compactedVoiceConversationArchive
            ))
        }
        history.append(contentsOf: dependencies.persistenceConversationHistory.map { entry in
            (userPlaceholder: entry.userTranscript, assistantResponse: entry.assistantResponse)
        })
        return Self.voiceConversationHistoryIncludingRecentUnpairedPrompts(
            baseHistory: history,
            lastPrompt: dependencies.persistenceLastVoiceUserTranscript,
            lastPromptAt: dependencies.persistenceLastVoiceUserTranscriptAt,
            previousPrompt: dependencies.persistencePreviousVoiceUserTranscript,
            previousPromptAt: dependencies.persistencePreviousVoiceUserTranscriptAt,
            isReferentialInstruction: { [weak dependencies] text in
                dependencies?.persistenceIsReferentialAgentInstruction(text) ?? false
            }
        )
    }

    static func voiceConversationHistoryIncludingRecentUnpairedPrompts(
        baseHistory: [(userPlaceholder: String, assistantResponse: String)],
        lastPrompt: String?,
        lastPromptAt: Date?,
        previousPrompt: String?,
        previousPromptAt: Date?,
        now: Date = Date(),
        isReferentialInstruction: (String) -> Bool
    ) -> [(userPlaceholder: String, assistantResponse: String)] {
        var history = baseHistory
        var seenPrompts = Set(history.map { SpokenText.normalizedSpokenCommandText($0.userPlaceholder) })
        let candidates: [(String?, Date?)] = [
            (previousPrompt, previousPromptAt),
            (lastPrompt, lastPromptAt)
        ]

        for (candidate, candidateAt) in candidates {
            guard let candidate,
                  let candidateAt,
                  now.timeIntervalSince(candidateAt) <= AgentOrchestrator.pendingAgentVoiceFollowUpTTL else {
                continue
            }
            let trimmedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedCandidate = SpokenText.normalizedSpokenCommandText(trimmedCandidate)
            guard !trimmedCandidate.isEmpty,
                  !seenPrompts.contains(normalizedCandidate),
                  !isReferentialInstruction(trimmedCandidate) else {
                continue
            }
            history.append((
                userPlaceholder: trimmedCandidate,
                assistantResponse: "Klick routed that voice request into the app or Agent Mode, so keep it as the current conversation topic."
            ))
            seenPrompts.insert(normalizedCandidate)
        }

        return history
    }

    /// One-shot plain-text summary through the same route a normal answer uses.
    func summarizeContextText(_ text: String, purpose: String, maxCharacters: Int) async -> String? {
        guard let dependencies else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxCharacters > 0 else { return nil }
        guard !dependencies.persistenceIsCompressingContext else { return nil }
        dependencies.persistenceIsCompressingContext = true
        defer { dependencies.persistenceIsCompressingContext = false }
        let systemPrompt = """
        You condense stored context of the Klick app. Summarize the text your user sends in at most \(maxCharacters) characters.
        Keep stable facts, user preferences, decisions, names, numbers, file paths, technical details and open questions.
        Drop small talk, repetition and raw log noise. Never invent facts. Keep the language of the input.
        Reply with the summary text only — no preamble, no markdown heading, no code fence.
        """
        do {
            let summary = try await dependencies.persistenceAnalyzeVoiceResponseForContextSummary(
                systemPrompt: systemPrompt,
                userPrompt: trimmed
            )
            let cleaned = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "context.compression.failed",
                fields: ["purpose": purpose, "error": error.localizedDescription]
            )
            return nil
        }
    }

    /// Drops the compacted chat archive when it has not been updated for `days`.
    @discardableResult
    func clearExpiredCompactedVoiceArchive(olderThanDays days: Int = CodexHomeManager.retentionDays, now: Date = Date()) -> Bool {
        let defaults = UserDefaults.standard
        let stamp = defaults.double(forKey: Self.compactedVoiceConversationArchiveUpdatedAtDefaultsKey)
        guard stamp > 0 else {
            // Archive written before this feature: start its retention clock now.
            defaults.set(now.timeIntervalSince1970, forKey: Self.compactedVoiceConversationArchiveUpdatedAtDefaultsKey)
            return false
        }
        guard now.timeIntervalSince1970 - stamp >= Double(days) * 86_400 else { return false }
        compactedVoiceConversationArchive = nil
        defaults.removeObject(forKey: Self.compactedVoiceConversationArchiveDefaultsKey)
        defaults.removeObject(forKey: Self.compactedVoiceConversationArchiveUpdatedAtDefaultsKey)
        return true
    }

    func compactVoiceConversationHistoryIfNeeded(reason: String) {
        guard let dependencies else { return }
        let activeLimit = Self.activeVoiceConversationHistoryLimit
        guard dependencies.persistenceConversationHistory.count > activeLimit else { return }

        let archiveCount = dependencies.persistenceConversationHistory.count - activeLimit
        let archivedEntries = Array(dependencies.persistenceConversationHistory.prefix(archiveCount))
        dependencies.persistenceConversationHistory.removeFirst(archiveCount)

        let archiveChunk = archivedEntries.map { entry in
            "User: \(Self.voiceArchiveSnippet(entry.userTranscript))\nKlick: \(Self.voiceArchiveSnippet(entry.assistantResponse))"
        }.joined(separator: "\n")

        let mergedArchive: String
        if let existing = compactedVoiceConversationArchive,
           !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            mergedArchive = existing + "\n" + archiveChunk
        } else {
            mergedArchive = archiveChunk
        }
        compactedVoiceConversationArchive = Self.trailingCharacters(
            of: mergedArchive,
            limit: Self.compactedVoiceConversationArchiveCharacterLimit
        )
        persistCompactedVoiceConversationArchive(
            archiveChunk: archiveChunk,
            reason: reason,
            archivedExchangeCount: archivedEntries.count
        )

        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.conversation_history.compacted",
            fields: [
                "reason": reason,
                "archivedExchangeCount": archivedEntries.count,
                "activeHistoryCount": dependencies.persistenceConversationHistory.count,
                "archiveSummaryLength": compactedVoiceConversationArchive?.count ?? 0
            ]
        )

        guard mergedArchive.count > Self.compactedVoiceConversationArchiveCharacterLimit,
              !isCompressingVoiceArchive,
              !dependencies.persistenceIsCompressingContext else { return }
        isCompressingVoiceArchive = true
        Task { @MainActor in
            let before = mergedArchive.count
            let summary = await self.summarizeContextText(
                mergedArchive,
                purpose: "conversation",
                maxCharacters: 600
            )
            self.isCompressingVoiceArchive = false
            guard let summary, !summary.isEmpty else { return }
            // keep the existing raw fallback if the model shrank nothing meaningful
            guard summary.count < before else { return }
            self.compactedVoiceConversationArchive = summary
            UserDefaults.standard.set(summary, forKey: Self.compactedVoiceConversationArchiveDefaultsKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.compactedVoiceConversationArchiveUpdatedAtDefaultsKey)
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "voice.conversation_history.summarized",
                fields: [
                    "reason": reason,
                    "beforeCharacters": before,
                    "afterCharacters": summary.count
                ]
            )
        }
    }

    private func persistCompactedVoiceConversationArchive(archiveChunk: String, reason: String, archivedExchangeCount: Int) {
        let savedArchive = compactedVoiceConversationArchive?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !savedArchive.isEmpty else { return }

        UserDefaults.standard.set(savedArchive, forKey: Self.compactedVoiceConversationArchiveDefaultsKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.compactedVoiceConversationArchiveUpdatedAtDefaultsKey)
    }

    static func voiceArchiveSnippet(_ text: String, limit: Int = 220) -> String {
        let normalized = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count > limit else { return normalized }
        return String(normalized.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func trailingCharacters(of text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return "…\n" + String(text.suffix(limit))
    }

    // MARK: - Model, Custom Provider, Reasoning Effort, Agent Parking & Computer-Use Backend Settings

    func setAgentParkingPosition(_ position: AgentParkingPosition) {
        guard let dependencies else { return }
        guard dependencies.persistenceAgentParkingPosition != position else { return }
        dependencies.persistenceAgentParkingPosition = position
        UserDefaults.standard.set(position.rawValue, forKey: AgentParkingPosition.userDefaultsKey)
        // Re-park the dock immediately if it's already on screen so the
        // user sees the change without having to spawn a new agent.
        dependencies.persistenceShowAgentDockWindowNearCurrentScreenIfShowing()
    }

    func setAgentParkingCalibrationOffset(_ offset: CGSize, for position: AgentParkingPosition) {
        AgentParkingPosition.setCalibrationOffset(offset, for: position)
        dependencies?.persistenceShowAgentDockWindowNearCurrentScreenIfShowing()
    }

    static func initialVoiceResponseModelID() -> String {
        let defaults = UserDefaults.standard
        let storedModel = defaults.string(forKey: "selectedVoiceResponseModel")
        let storedSpeechModel = defaults.string(forKey: "openClickySpeechModel")

        let requestedModel = storedModel
            ?? defaults.string(forKey: "selectedClaudeModel")
            ?? KlickModelCatalog.defaultVoiceResponseModelID
        let resolvedModel = KlickModelCatalog.voiceResponseModel(withID: requestedModel).id

        // Persist alias migrations (e.g. gpt-realtime-2 → gpt-realtime-2.1-mini)
        // so Settings and speech paths stop carrying retired IDs.
        if storedModel != resolvedModel {
            defaults.set(resolvedModel, forKey: "selectedVoiceResponseModel")
        }
        if KlickModelCatalog.isSpeechModelID(resolvedModel),
           storedSpeechModel != resolvedModel {
            defaults.set(resolvedModel, forKey: "openClickySpeechModel")
        }

        return resolvedModel
    }

    func setSelectedModel(_ model: String) {
        guard let dependencies else { return }
        let previousProvider = KlickModelCatalog.voiceResponseModel(withID: dependencies.persistenceSelectedModel).provider
        let selectedVoiceResponseModel = KlickModelCatalog.voiceResponseModel(withID: model)
        let resolvedModel = selectedVoiceResponseModel.id
        dependencies.persistenceSelectedModel = resolvedModel
        UserDefaults.standard.set(resolvedModel, forKey: "selectedVoiceResponseModel")
        defer {
            if previousProvider != selectedVoiceResponseModel.provider {
                dependencies.persistenceSyncLocalMLXAudioServerLifecycle(stopReason: "provider_switched", fromMainModelSwitch: true)
            }
        }

        if KlickModelCatalog.isSpeechModelID(resolvedModel) {
            dependencies.persistenceSelectedSpeechModel = resolvedModel
            UserDefaults.standard.set(resolvedModel, forKey: "openClickySpeechModel")
            if dependencies.persistenceShouldUseLocalMLXAudioTTS || dependencies.persistenceSelectedTTSProvider == .localEndpoint || dependencies.persistenceSelectedTTSProvider == .mainModel || dependencies.persistenceSelectedTTSProvider == .cloud {
                let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: resolvedModel)
                applyVoiceResponseModelSettings(analysisModel)
                return
            }
            if selectedVoiceResponseModel.provider == .openAI {
                dependencies.persistenceOpenAIRealtimeSpeechClient.model = resolvedModel
                setTTSProvider(.openAIRealtime)
                if dependencies.persistenceShouldBypassOpenAIRealtimeForCustomEndpoint {
                    let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: resolvedModel)
                    let endpoint = OpenAIEndpointResolver.resolve(modelID: analysisModel.id)
                    dependencies.persistenceOpenAIAPI.model = endpoint.modelID
                    dependencies.persistenceOpenAIAPI.maxOutputTokens = analysisModel.maxOutputTokens
                    dependencies.persistenceOpenAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: endpoint)
                    dependencies.persistenceOpenAIAPI.warmUpTLSConnection()
                } else {
                    dependencies.persistenceOpenAIRealtimeSpeechClient.warmUpConnection()
                    dependencies.persistenceWarmRealtimeVoiceInputIfNeeded(reason: "voice_model_selected")
                }
            } else if selectedVoiceResponseModel.provider == .deepgram {
                dependencies.persistenceDeepgramVoiceAgentClient.updateConfiguration(
                    apiKey: AppBundleConfiguration.deepgramAPIKey(),
                    voiceID: AppBundleConfiguration.deepgramTTSVoice(),
                    thinkModel: AppBundleConfiguration.deepgramVoiceAgentThinkModel()
                )
                dependencies.persistenceDeepgramVoiceAgentClient.warmUpConnection()
            }
            return
        }

        if dependencies.persistenceSelectedTTSProvider == .openAIRealtime {
            setTTSProvider(.localMLXAudio)
        }

        applyVoiceResponseModelSettings(selectedVoiceResponseModel)
        switch selectedVoiceResponseModel.provider {
        case .apple:
            // On-device — nothing to warm.
            break
        case .anthropic:
            // SDK is the primary Claude path — warm it whenever available.
            dependencies.persistenceClaudeAgentSDKAPI?.warmUp(systemPrompt: dependencies.persistenceCurrentVoiceResponseSystemPrompt())
        case .openAI, .codex:
            if selectedVoiceResponseModel.provider == .codex || AppBundleConfiguration.openAIAPIKey() == nil {
                dependencies.persistenceCodexVoiceSession.warmUp(systemPrompt: dependencies.persistenceCurrentVoiceResponseSystemPrompt())
            }
        case .deepgram:
            dependencies.persistenceDeepgramVoiceAgentClient.warmUpConnection()
        }
    }

    /// Select a terminal-first backend family, mapping to its default model.
    /// Unavailable families are ignored so selection stays discovery-gated.
    func setSelectedVoiceBackendFamily(_ family: KlickVoiceBackendFamily) {
        guard KlickProviderDiscovery.isAvailable(family) else { return }
        setSelectedModel(family.defaultModelID)
    }

    func setSelectedComputerUseModel(_ model: String) {
        guard let dependencies else { return }
        let resolvedModel = KlickModelCatalog.computerUseModel(withID: model).id
        dependencies.persistenceSelectedComputerUseModel = resolvedModel
        UserDefaults.standard.set(resolvedModel, forKey: "selectedComputerUseModel")
    }

    func setCustomProviderModelID(_ value: String) {
        guard let dependencies else { return }
        ClickyCodexBackend.setCustomProviderModelID(value)
        dependencies.persistenceCustomProviderModelID = ClickyCodexBackend.configuredCustomProviderModelID()
        let workerBaseURL = ClickyCodexBackend.configuredWorkerBaseURL()
        let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: dependencies.persistenceSelectedModel)
        let endpoint = OpenAIEndpointResolver.resolve(modelID: analysisModel.id, workerBaseURL: workerBaseURL)
        dependencies.persistenceOpenAIAPI.model = endpoint.modelID
        dependencies.persistenceOpenAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: endpoint)
        dependencies.persistenceCodexVoiceSession.model = ClickyCodexBackend.resolvedModelID(
            for: KlickModelCatalog.codexVoiceSessionModel(withID: dependencies.persistenceSelectedModel).id,
            workerBaseURL: workerBaseURL
        )
        dependencies.persistenceCodexHomeManager.model = ClickyCodexBackend.resolvedModelID(
            for: dependencies.persistenceCodexAgentSession.model,
            workerBaseURL: workerBaseURL
        )
        dependencies.persistenceCodexAgentSessions.forEach { $0.refreshCustomProviderModel() }
    }

    func refreshCustomProviderConfiguration(workerBaseURL: URL = ClickyCodexBackend.configuredWorkerBaseURL()) {
        guard let dependencies else { return }
        dependencies.persistenceNotifyObjectWillChange()
        dependencies.persistenceCustomProviderModelID = ClickyCodexBackend.configuredCustomProviderModelID()
        dependencies.persistenceCodexHomeManager.workerBaseURL = workerBaseURL
        dependencies.persistenceCodexHomeManager.model = ClickyCodexBackend.resolvedModelID(
            for: dependencies.persistenceCodexAgentSession.model,
            workerBaseURL: workerBaseURL
        )
        dependencies.persistenceCodexAgentSessions.forEach { $0.setWorkerBaseURL(workerBaseURL) }
        let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: dependencies.persistenceSelectedModel)
        let endpoint = OpenAIEndpointResolver.resolve(modelID: analysisModel.id, workerBaseURL: workerBaseURL)
        dependencies.persistenceOpenAIAPI.model = endpoint.modelID
        dependencies.persistenceOpenAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: endpoint)
        dependencies.persistenceOpenAIAPI.warmUpTLSConnection()
        dependencies.persistenceCodexVoiceSession.model = ClickyCodexBackend.resolvedModelID(
            for: KlickModelCatalog.codexVoiceSessionModel(withID: dependencies.persistenceSelectedModel).id,
            workerBaseURL: workerBaseURL
        )
        dependencies.persistenceCodexVoiceSession.refreshProviderConfiguration(workerBaseURL: workerBaseURL)
        if OpenAIEndpointResolver.usesCustomBaseURL(workerBaseURL: workerBaseURL) {
            dependencies.persistenceOpenAIRealtimeSpeechClientIfInitialized?.cancelBidirectionalVoiceTurn()
            dependencies.persistenceOpenAIRealtimeSpeechClientIfInitialized?.stopPlayback()
            if dependencies.persistenceSelectedTTSProvider != .localEndpoint && dependencies.persistenceSelectedTTSProvider != .mainModel && dependencies.persistenceSelectedTTSProvider != .cloud {
                setTTSProvider(.localMLXAudio)
            }
        }
        dependencies.persistenceSyncLocalMLXAudioServerLifecycle(stopReason: "provider_switched", fromMainModelSwitch: true)
    }

    func resolvedVoiceResponseModelID(for catalogModelID: String) -> String {
        let modelOption = KlickModelCatalog.voiceResponseModel(withID: catalogModelID)
        switch modelOption.provider {
        case .codex:
            return OpenAIEndpointResolver.resolve(modelID: modelOption.id).modelID
        case .openAI where !KlickModelCatalog.isSpeechModelID(modelOption.id):
            return OpenAIEndpointResolver.resolve(modelID: modelOption.id).modelID
        case .openAI where dependencies?.persistenceShouldBypassOpenAIRealtimeForLocalAudio == true:
            let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: modelOption.id)
            return OpenAIEndpointResolver.resolve(modelID: analysisModel.id).modelID
        case .apple, .anthropic, .openAI, .deepgram:
            return modelOption.id
        }
    }

    /// Resolves the context window once per launch for a custom endpoint so the
    /// Home meter shows the endpoint's real window before Settings is opened.
    /// Cache-only consumers keep working; a failed query leaves the catalog fallback.
    func refreshModelContextWindowIfCustomEndpoint() {
        guard let dependencies else { return }
        let endpoint = OpenAIEndpointResolver.resolve(modelID: dependencies.persistenceSelectedModel)
        guard endpoint.usesCustomBaseURL else { return }
        let apiKey = AppBundleConfiguration.openAIAPIKey()
        Task {
            _ = await KlickReasoningEffortDiscovery.discoverHTTPContextWindow(
                baseURL: endpoint.baseURL,
                modelID: endpoint.modelID,
                apiKey: apiKey
            )
        }
    }

    func applyVoiceResponseModelSettings(_ modelOption: KlickModelOption) {
        guard let dependencies else { return }
        switch modelOption.provider {
        case .apple:
            break
        case .anthropic:
            dependencies.persistenceClaudeAPI.model = modelOption.id
            dependencies.persistenceClaudeAPI.maxOutputTokens = modelOption.maxOutputTokens
            dependencies.persistenceClaudeAgentSDKAPI?.model = modelOption.id
            dependencies.persistenceClaudeAgentSDKAPI?.maxOutputTokens = modelOption.maxOutputTokens
        case .openAI:
            let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: modelOption.id)
            let endpoint = OpenAIEndpointResolver.resolve(modelID: analysisModel.id)
            dependencies.persistenceOpenAIAPI.model = endpoint.modelID
            dependencies.persistenceOpenAIAPI.maxOutputTokens = analysisModel.maxOutputTokens
            dependencies.persistenceOpenAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: endpoint)
            dependencies.persistenceCodexVoiceSession.model = ClickyCodexBackend.resolvedModelID(
                for: KlickModelCatalog.codexVoiceSessionModel(withID: analysisModel.id).id
            )
        case .codex:
            dependencies.persistenceCodexVoiceSession.model = ClickyCodexBackend.resolvedModelID(
                for: KlickModelCatalog.codexVoiceSessionModel(withID: modelOption.id).id
            )
        case .deepgram:
            dependencies.persistenceDeepgramVoiceAgentClient.updateConfiguration(
                apiKey: AppBundleConfiguration.deepgramAPIKey(),
                voiceID: AppBundleConfiguration.deepgramTTSVoice(),
                thinkModel: AppBundleConfiguration.deepgramVoiceAgentThinkModel()
            )
        }
    }

    static func initialReasoningEffort() -> String? {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: KlickReasoningEffortDiscovery.selectedReasoningEffortDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }
        if let legacy = defaults.string(forKey: KlickReasoningEffortDiscovery.codexLegacyReasoningEffortDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !legacy.isEmpty {
            return legacy
        }
        return nil
    }

    private static func effectiveReasoningWorkerBaseURL() -> URL {
        if let raw = UserDefaults.standard.string(forKey: "clickyAgentBaseURL"),
           let url = ClickyCodexBackend.validatedWorkerBaseURL(raw) {
            return url
        }
        return ClickyCodexBackend.configuredWorkerBaseURL()
    }

    /// Reads ONLY the in-memory HTTP discovery cache (never performs network I/O).
    /// Returns a validated reasoning effort only when `GET /v1/models` previously
    /// reported non-empty `reasoning_efforts` for this `(baseURL, modelID)`.
    func cachedHTTPReasoningEffort(for endpoint: OpenAIEndpointResolver.ResolvedEndpoint) -> String? {
        guard case let .levels(levels, defaultLevel) = KlickReasoningEffortDiscovery.cachedHTTPDiscoveryOutcome(
            baseURL: endpoint.baseURL,
            modelID: endpoint.modelID
        ), !levels.isEmpty else {
            return nil
        }
        let candidate = dependencies?.persistenceSelectedReasoningEffort
            ?? UserDefaults.standard.string(forKey: KlickReasoningEffortDiscovery.selectedReasoningEffortDefaultsKey)
        return KlickReasoningEffortDiscovery.validatedReasoningEffort(
            candidate,
            availableLevels: levels,
            defaultLevel: defaultLevel
        )
    }

    /// Resolves available reasoning-effort levels for the current main model / custom endpoint
    /// from the live transport source (Codex `models_cache.json` or HTTP `GET /v1/models`).
    /// Updates published Settings state and validates/persists `selectedReasoningEffort`.
    @discardableResult
    func resolveReasoningEfforts(
        modelOption: KlickModelOption? = nil,
        customBaseURL: URL? = nil,
        customModelID: String? = nil,
        forceRefresh: Bool = false
    ) async -> (levels: [String], source: String) {
        guard let dependencies else { return ([], "none") }
        reasoningEffortResolutionGeneration &+= 1
        let generation = reasoningEffortResolutionGeneration
        dependencies.persistenceIsLoadingReasoningEfforts = true

        let effectiveModelOption = modelOption ?? KlickModelCatalog.voiceResponseModel(withID: dependencies.persistenceSelectedModel)
        let workerBaseURL = customBaseURL ?? Self.effectiveReasoningWorkerBaseURL()
        let effectiveCustomModelID = customModelID ?? ClickyCodexBackend.configuredCustomProviderModelID()
        let codexHomeDirectory = dependencies.persistenceCodexHomeManager.codexHomeDirectory
        let isCodexRuntimeAvailable = CodexRuntimeLocator.isRuntimeAvailable()
        let apiKey = AppBundleConfiguration.openAIAPIKey()

        let resolution = await KlickReasoningEffortDiscovery.resolve(
            modelOption: effectiveModelOption,
            codexHomeDirectory: codexHomeDirectory,
            workerBaseURL: workerBaseURL,
            customModelID: effectiveCustomModelID,
            apiKey: apiKey,
            isCodexRuntimeAvailable: isCodexRuntimeAvailable,
            forceRefresh: forceRefresh
        )

        guard generation == reasoningEffortResolutionGeneration else {
            return (resolution.levels, resolution.source)
        }

        dependencies.persistenceAvailableReasoningEfforts = resolution.levels
        dependencies.persistenceReasoningEffortSource = resolution.source
        dependencies.persistenceReasoningEffortDiscoveryFailed = resolution.discoveryFailed
        dependencies.persistenceIsLoadingReasoningEfforts = false

        let candidate = dependencies.persistenceSelectedReasoningEffort
            ?? UserDefaults.standard.string(forKey: KlickReasoningEffortDiscovery.selectedReasoningEffortDefaultsKey)
            ?? UserDefaults.standard.string(forKey: KlickReasoningEffortDiscovery.codexLegacyReasoningEffortDefaultsKey)
        let validated = KlickReasoningEffortDiscovery.validatedReasoningEffort(
            candidate,
            availableLevels: resolution.levels,
            defaultLevel: resolution.defaultLevel
        )
        dependencies.persistenceSelectedReasoningEffort = validated

        if let validated {
            persistValidatedReasoningEffort(
                validated,
                availableLevels: resolution.levels,
                source: resolution.source,
                writeCodexConfig: resolution.source == "codex-catalog" || resolution.source == "codex-config-fallback"
            )
        } else if effectiveModelOption.provider == .openAI {
            let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: effectiveModelOption.id)
            let endpoint = OpenAIEndpointResolver.resolve(modelID: analysisModel.id, workerBaseURL: workerBaseURL)
            dependencies.persistenceOpenAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: endpoint)
        }

        return (resolution.levels, resolution.source)
    }

    func setSelectedReasoningEffort(_ effort: String) {
        guard let dependencies else { return }
        guard let validated = KlickReasoningEffortDiscovery.validatedReasoningEffort(
            effort,
            availableLevels: dependencies.persistenceAvailableReasoningEfforts
        ) else {
            dependencies.persistenceSelectedReasoningEffort = nil
            return
        }
        dependencies.persistenceSelectedReasoningEffort = validated
        persistValidatedReasoningEffort(
            validated,
            availableLevels: dependencies.persistenceAvailableReasoningEfforts,
            source: dependencies.persistenceReasoningEffortSource,
            writeCodexConfig: true
        )
    }

    private func persistValidatedReasoningEffort(
        _ validated: String,
        availableLevels: [String],
        source: String,
        writeCodexConfig: Bool
    ) {
        guard let dependencies else { return }
        UserDefaults.standard.set(
            validated,
            forKey: KlickReasoningEffortDiscovery.selectedReasoningEffortDefaultsKey
        )

        // Keep legacy `clickyCodexReasoningEffort` synchronized for existing Codex readers,
        // validated against the Codex model catalog / 5-value Codex config schema so
        // non-Codex levels such as `none` or `max` never enter Codex config.toml.
        let codexAllowed: [String]?
        if source == "codex-catalog" {
            codexAllowed = availableLevels
        } else {
            let lookup = CodexHomeManager.readCodexCatalogReasoningEfforts(
                forModelSlug: dependencies.persistenceCodexHomeManager.model,
                in: dependencies.persistenceCodexHomeManager.codexHomeDirectory,
                fileManager: dependencies.persistenceCodexHomeManager.fileManager
            )
            codexAllowed = lookup.foundInCatalog && !lookup.levels.isEmpty ? lookup.levels : nil
        }
        let codexEffort = ClickyCodexConfigTemplate.validatedCodexReasoningEffort(
            validated,
            allowedLevels: codexAllowed
        )
        UserDefaults.standard.set(
            codexEffort,
            forKey: KlickReasoningEffortDiscovery.codexLegacyReasoningEffortDefaultsKey
        )
        dependencies.persistenceCodexHomeManager.reasoningEffort = codexEffort
        dependencies.persistenceCodexAgentSessions.forEach { $0.setReasoningEffort(codexEffort) }
        if writeCodexConfig {
            _ = try? dependencies.persistenceCodexHomeManager.writeCodexConfigFromSettings()
        }

        let currentModelOption = KlickModelCatalog.voiceResponseModel(withID: dependencies.persistenceSelectedModel)
        if currentModelOption.provider == .openAI {
            let analysisModel = KlickModelCatalog.voiceAnalysisModel(withID: currentModelOption.id)
            let endpoint = OpenAIEndpointResolver.resolve(modelID: analysisModel.id)
            dependencies.persistenceOpenAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: endpoint)
        }
    }

    func setSelectedComputerUseBackend(_ backendID: String) {
        guard let dependencies else { return }
        let backend = KlickComputerUseBackendID.resolving(backendID)
        dependencies.persistenceSelectedComputerUseBackendID = backend.rawValue
        UserDefaults.standard.set(backend.rawValue, forKey: AppBundleConfiguration.userComputerUseBackendDefaultsKey)
        if backend == .backgroundComputerUse {
            dependencies.persistenceBackgroundComputerUseController.refreshStatus()
        }
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "internal",
            event: "computer_use.backend_selected",
            fields: [
                "backend": backend.rawValue,
                "executor": backend.executorID
            ]
        )
    }

    // MARK: - API Keys, Core Behavior Toggles & Bundled Knowledge Index Restoration

    func setAdvancedModeEnabled(_ enabled: Bool) {
        guard let dependencies else { return }
        dependencies.persistenceIsAdvancedModeEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppBundleConfiguration.userAdvancedModeDefaultsKey)
        if !enabled {
            dependencies.persistenceCodexHUDWindowManager.hide()
        }
    }

    func setAnthropicAPIKey(_ apiKey: String) {
        guard let dependencies else { return }
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userAnthropicAPIKeyDefaultsKey)
        dependencies.persistenceClaudeAPI.setAPIKey(AppBundleConfiguration.anthropicAPIKey())
    }

    func setElevenLabsAPIKey(_ apiKey: String) {
        guard let dependencies else { return }
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userElevenLabsAPIKeyDefaultsKey)
        dependencies.persistenceElevenLabsTTSClient.updateConfiguration(
            apiKey: AppBundleConfiguration.elevenLabsAPIKey(),
            voiceID: AppBundleConfiguration.elevenLabsVoiceID()
        )
    }

    func setElevenLabsVoiceID(_ voiceID: String) {
        guard let dependencies else { return }
        persistOptionalSecret(voiceID, defaultsKey: AppBundleConfiguration.userElevenLabsVoiceIDDefaultsKey)
        dependencies.persistenceElevenLabsTTSClient.updateConfiguration(
            apiKey: AppBundleConfiguration.elevenLabsAPIKey(),
            voiceID: AppBundleConfiguration.elevenLabsVoiceID()
        )
    }

    func setAssemblyAIAPIKey(_ apiKey: String) {
        guard let dependencies else { return }
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userAssemblyAIAPIKeyDefaultsKey)
        dependencies.persistenceBuddyDictationManager.setTranscriptionProvider(dependencies.persistenceBuddyDictationManager.transcriptionProviderID)
    }

    func setDeepgramAPIKey(_ apiKey: String) {
        guard let dependencies else { return }
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userDeepgramAPIKeyDefaultsKey)
        dependencies.persistenceBuddyDictationManager.setTranscriptionProvider(dependencies.persistenceBuddyDictationManager.transcriptionProviderID)
        dependencies.persistenceInvalidateDeepgramTTSClient(reason: "deepgram_key_updated")
        dependencies.persistenceDeepgramVoiceAgentClient.updateConfiguration(
            apiKey: AppBundleConfiguration.deepgramAPIKey(),
            voiceID: AppBundleConfiguration.deepgramTTSVoice(),
            thinkModel: AppBundleConfiguration.deepgramVoiceAgentThinkModel()
        )
        dependencies.persistenceWarmDeepgramTTSClientIfActive()
    }

    func setDeepgramVoiceAgentThinkModel(_ model: String) {
        guard let dependencies else { return }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: AppBundleConfiguration.userDeepgramVoiceAgentThinkModelDefaultsKey)
        } else {
            UserDefaults.standard.set(AppBundleConfiguration.normalizeDeepgramVoiceAgentThinkModel(trimmed), forKey: AppBundleConfiguration.userDeepgramVoiceAgentThinkModelDefaultsKey)
        }
        dependencies.persistenceDeepgramVoiceAgentClient.updateConfiguration(
            apiKey: AppBundleConfiguration.deepgramAPIKey(),
            voiceID: AppBundleConfiguration.deepgramTTSVoice(),
            thinkModel: AppBundleConfiguration.deepgramVoiceAgentThinkModel()
        )
    }

    func setVoiceTranscriptionProvider(_ providerID: String) {
        guard let dependencies else { return }
        dependencies.persistenceBuddyDictationManager.setTranscriptionProvider(providerID)
        DispatchQueue.main.async { [weak self] in
            self?.dependencies?.persistenceSyncLocalMLXAudioServerLifecycle(stopReason: "provider_switched", fromMainModelSwitch: false)
        }
    }

    func setCodexAgentAPIKey(_ apiKey: String) {
        guard let dependencies else { return }
        persistOptionalSecret(apiKey, defaultsKey: AppBundleConfiguration.userCodexAgentAPIKeyDefaultsKey)
        KlickReasoningEffortDiscovery.clearHTTPDiscoveryCache()
        dependencies.persistenceOpenAIAPI.setAPIKey(AppBundleConfiguration.openAIAPIKey())
        dependencies.persistenceOpenAIRealtimeSpeechClientIfInitialized?.updateConfiguration(
            apiKey: AppBundleConfiguration.openAIAPIKey(),
            voiceID: AppBundleConfiguration.openAIRealtimeVoiceID()
        )
        dependencies.persistenceCodexAgentSessions.forEach { $0.stop(reason: "api_key_reconfigured") }
    }

    private func persistOptionalSecret(_ value: String, defaultsKey: String) {
        AppBundleConfiguration.persistSecret(value, defaultsKey: defaultsKey)
    }

    func setClickyCursorEnabled(_ enabled: Bool) {
        guard let dependencies else { return }
        dependencies.persistenceIsClickyCursorEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "isClickyCursorEnabled")
        dependencies.persistenceCancelTransientHideTask()

        if enabled {
            dependencies.persistenceShowCursorOverlayIfAvailable()
        } else {
            dependencies.persistenceOverlayWindowManager.hideOverlay()
            dependencies.persistenceIsOverlayVisible = false
        }
    }

    func setSelfSettingsChangeEnabled(_ enabled: Bool) {
        guard let dependencies else { return }
        dependencies.persistenceIsSelfSettingsChangeEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "clickySelfSettingsChangeEnabled")
    }

    func setActivationShortcutEnabled(_ enabled: Bool) {
        guard let dependencies else { return }
        dependencies.persistenceIsActivationShortcutEnabled = enabled
        dependencies.persistenceGlobalPushToTalkShortcutMonitor.setActivationShortcutEnabled(enabled)
        if !enabled {
            dependencies.persistenceIsWakeWordPausedByShortcut = true
            dependencies.persistenceWakeWordManager.stop(reason: "activation_shortcut_disabled")
        } else {
            dependencies.persistenceIsWakeWordPausedByShortcut = false
            dependencies.persistenceStartWakeWordListeningIfNeeded(reason: "activation_shortcut_enabled")
        }
    }

    func setVoiceActivationMode(_ mode: KlickVoiceActivationMode) {
        guard let dependencies else { return }
        guard dependencies.persistenceVoiceActivationMode != mode else { return }
        dependencies.persistenceVoiceActivationMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: AppBundleConfiguration.userVoiceActivationModeDefaultsKey)
        if mode.usesWakeWord {
            dependencies.persistenceIsWakeWordPausedByShortcut = false
            dependencies.persistenceStartWakeWordListeningIfNeeded(reason: "mode_changed")
        } else {
            dependencies.persistenceIsWakeWordPausedByShortcut = false
            dependencies.persistenceWakeWordManager.stop(reason: "push_to_talk_mode")
        }
    }

    func setWakeWordPhrase(_ raw: String) {
        guard let dependencies else { return }
        dependencies.persistenceWakeWordManager.setWakePhrase(raw)
        guard dependencies.persistenceVoiceActivationMode.usesWakeWord else { return }
        dependencies.persistenceIsWakeWordPausedByShortcut = false
        dependencies.persistenceWakeWordManager.stop(reason: "wake_phrase_changed")
        dependencies.persistenceStartWakeWordListeningIfNeeded(reason: "wake_phrase_changed")
    }

    func loadBundledKnowledgeIndex() {
        guard let dependencies else { return }
        let memoriesDirectory = dependencies.persistenceCodexHomeManager.memoriesDirectory
        let learnedSkillsDirectory = dependencies.persistenceCodexHomeManager.learnedSkillsDirectory

        Task.detached(priority: .utility) {
            let bundledIndex = OCCore.WikiManager.Index.loadForAppBundle()
            let resolvedIndex: OCCore.WikiManager.Index

            do {
                try FileManager.default.createDirectory(at: memoriesDirectory, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: learnedSkillsDirectory, withIntermediateDirectories: true)
                let memoryIndex = try OCCore.WikiManager.Index.load(articleRoots: [memoriesDirectory], skillRoots: [learnedSkillsDirectory])
                resolvedIndex = bundledIndex.combined(with: memoryIndex)
            } catch {
                print("⚠️ OpenClicky memory index load failed: \(error)")
                resolvedIndex = bundledIndex
            }

            await MainActor.run { [weak self] in
                self?.dependencies?.persistenceBundledKnowledgeIndex = resolvedIndex
            }
        }
    }
}
