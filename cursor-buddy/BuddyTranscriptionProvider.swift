//
//  BuddyTranscriptionProvider.swift
//  cursor-buddy
//
//  Shared protocol surface for voice transcription backends.
//

import AVFoundation
import Foundation

enum BuddyTranscriptionProviderID: String, CaseIterable, Identifiable {
    case localMLXAudio = "local_mlx_audio"
    case localEndpoint = "local_endpoint"
    case mainModel = "main_model"
    case cloud = "cloud"
    case automatic = "automatic"
    case parakeet = "parakeet"
    case appleSpeech = "apple"
    case assemblyAI = "assemblyai"
    case deepgram = "deepgram"
    case openAI = "openai"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .localMLXAudio:
            return "Local"
        case .localEndpoint:
            return "Local"
        case .mainModel:
            return "Main model"
        case .cloud:
            return "Cloud"
        case .automatic:
            return "Automatic"
        case .parakeet:
            return "Parakeet"
        case .appleSpeech:
            return "Mac speech"
        case .assemblyAI:
            return "AssemblyAI"
        case .deepgram:
            return "Deepgram"
        case .openAI:
            return "Whisper"
        }
    }

    var subtitle: String {
        switch self {
        case .localMLXAudio:
            return "Runs on this Mac, e.g. mlx-audio or another local service."
        case .localEndpoint:
            return "Ollama or another local server. API key optional."
        case .mainModel:
            return "Follows main model"
        case .cloud:
            return "Cloud speech model"
        case .automatic:
            return "Local-first"
        case .parakeet:
            return "Local Parakeet"
        case .appleSpeech:
            return "Built-in macOS speech recognition. No server, no API key."
        case .assemblyAI:
            return "Streaming"
        case .deepgram:
            return "Streaming"
        case .openAI:
            return "OpenAI listening"
        }
    }
}

protocol BuddyStreamingTranscriptionSession: AnyObject {
    var finalTranscriptFallbackDelaySeconds: TimeInterval { get }
    func appendAudioBuffer(_ audioBuffer: AVAudioPCMBuffer)
    func requestFinalTranscript()
    func cancel()
}

protocol BuddyTranscriptionProvider {
    var displayName: String { get }
    var requiresSpeechRecognitionPermission: Bool { get }
    var shouldStartAudioCaptureBeforeProviderReady: Bool { get }
    var isConfigured: Bool { get }
    var unavailableExplanation: String? { get }

    func startStreamingSession(
        keyterms: [String],
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) async throws -> any BuddyStreamingTranscriptionSession
}

extension BuddyTranscriptionProvider {
    var shouldStartAudioCaptureBeforeProviderReady: Bool { true }
}

enum BuddyTranscriptionProviderFactory {
    nonisolated static let customEndpointMissingLocalSTTMessage = "Spracheingabe braucht einen lokalen STT-Anbieter; Text funktioniert."

    struct ProviderSelection {
        let requestedProviderID: BuddyTranscriptionProviderID
        let displayedProviderID: BuddyTranscriptionProviderID
        let provider: any BuddyTranscriptionProvider
    }

    static func makeDefaultProvider() -> any BuddyTranscriptionProvider {
        let selection = resolveProviderSelection(preferredProvider: selectedProviderID())
        print("Transcription: using \(selection.provider.displayName)")
        return selection.provider
    }

    static func makeProvider(preferredProviderID: String) -> any BuddyTranscriptionProvider {
        let selection = resolveProviderSelection(
            preferredProvider: BuddyTranscriptionProviderID(rawValue: preferredProviderID)
        )
        print("Transcription: using \(selection.provider.displayName)")
        return selection.provider
    }

    static func currentProviderSelection() -> ProviderSelection {
        resolveProviderSelection(preferredProvider: selectedProviderID())
    }

    static func providerSelection(preferredProviderID: String) -> ProviderSelection {
        resolveProviderSelection(
            preferredProvider: BuddyTranscriptionProviderID(rawValue: preferredProviderID)
        )
    }

    static func providerIDsForSelectionGrid() -> [BuddyTranscriptionProviderID] {
        // Listening choices: Main model, Cloud, Local endpoint, and built-in Mac speech.
        [.mainModel, .cloud, .localEndpoint, .appleSpeech]
    }

    static func selectedProviderID() -> BuddyTranscriptionProviderID {
        let rawValue = UserDefaults.standard.string(
            forKey: AppBundleConfiguration.userVoiceTranscriptionProviderDefaultsKey
        )
        if rawValue == BuddyTranscriptionProviderID.localEndpoint.rawValue {
            return .localEndpoint
        }
        if rawValue == BuddyTranscriptionProviderID.mainModel.rawValue {
            return .mainModel
        }
        if rawValue == BuddyTranscriptionProviderID.cloud.rawValue {
            return .cloud
        }
        if rawValue == BuddyTranscriptionProviderID.appleSpeech.rawValue {
            return .appleSpeech
        }
        return .appleSpeech
    }

    private static var resolvedMainCloudEndpoint: OpenAIEndpointResolver.ResolvedEndpoint {
        let selectedModelID = UserDefaults.standard.string(forKey: "selectedVoiceResponseModel")
            ?? UserDefaults.standard.string(forKey: "selectedClaudeModel")
            ?? KlickModelCatalog.defaultVoiceResponseModelID
        return OpenAIEndpointResolver.resolve(modelID: selectedModelID)
    }

    private static var mainCloudBaseURLString: String {
        resolvedMainCloudEndpoint.baseURL.absoluteString
    }

    private static var mainCloudModelID: String {
        resolvedMainCloudEndpoint.modelID
    }

    private static var isMainModelOpenAICompatible: Bool {
        let selectedModelID = UserDefaults.standard.string(forKey: "selectedVoiceResponseModel")
            ?? UserDefaults.standard.string(forKey: "selectedClaudeModel")
            ?? KlickModelCatalog.defaultVoiceResponseModelID
        return KlickModelCatalog.voiceResponseModel(withID: selectedModelID).provider == .openAI
    }

    /// True when the main model is a cloud model that can actually transcribe
    /// audio (an OpenAI-compatible speech model). A generic text model chosen as
    /// "Main model" has no speech input, so listening falls back to Mac speech
    /// instead of a slow `/v1/responses` round-trip through the text model.
    private static var isMainModelCloudSpeechCapable: Bool {
        isMainModelOpenAICompatible && KlickModelCatalog.isSpeechModelID(mainCloudModelID)
    }

    private static func resolveProviderSelection(preferredProvider: BuddyTranscriptionProviderID? = nil) -> ProviderSelection {
        Task { @MainActor in
            KlickLocalVoiceAvailability.shared.refreshIfStale()
        }
        if preferredProvider == .localEndpoint {
            let provider: any BuddyTranscriptionProvider
            if KlickLocalVoiceAvailabilityStore.sttReady {
                provider = LocalMLXAudioTranscriptionProvider(
                    displayName: "Local",
                    baseURLString: AppBundleConfiguration.localEndpointSTTBaseURL() ?? "http://127.0.0.1:11434/v1",
                    modelID: AppBundleConfiguration.localEndpointSTTModelID() ?? "",
                    apiKey: AppBundleConfiguration.localEndpointSTTAPIKey(),
                    requiresLocalServer: false
                )
            } else {
                provider = AppleSpeechTranscriptionProvider()
            }
            return ProviderSelection(
                requestedProviderID: .localEndpoint,
                displayedProviderID: .localEndpoint,
                provider: provider
            )
        }
        if preferredProvider == .cloud {
            let trimmedCloudSTTModelID = AppBundleConfiguration.cloudSTTModelID()?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cloudSTTModelID = (trimmedCloudSTTModelID?.isEmpty == false) ? trimmedCloudSTTModelID : nil
            if cloudSTTModelID == nil, CompanionManager.isMainModelLocal() {
                // No cloud main model to ask: Mac speech is the only listener left.
                return ProviderSelection(
                    requestedProviderID: .cloud,
                    displayedProviderID: .cloud,
                    provider: AppleSpeechTranscriptionProvider()
                )
            }
            let provider: any BuddyTranscriptionProvider
            if let cloudSTTModelID {
                provider = LocalMLXAudioTranscriptionProvider(
                    displayName: "Cloud",
                    baseURLString: AppBundleConfiguration.cloudSTTBaseURL() ?? mainCloudBaseURLString,
                    modelID: cloudSTTModelID,
                    apiKey: AppBundleConfiguration.cloudSTTAPIKey() ?? AppBundleConfiguration.openAIAPIKey(),
                    requiresLocalServer: false
                )
            } else {
                provider = LocalMLXAudioTranscriptionProvider(
                    displayName: "Cloud",
                    baseURLString: AppBundleConfiguration.cloudSTTBaseURL() ?? mainCloudBaseURLString,
                    modelID: cloudSTTModelID ?? mainCloudModelID,
                    apiKey: AppBundleConfiguration.cloudSTTAPIKey() ?? AppBundleConfiguration.openAIAPIKey(),
                    requiresLocalServer: false,
                    transcribeViaResponsesAudioInput: true
                )
            }
            return ProviderSelection(
                requestedProviderID: .cloud,
                displayedProviderID: .cloud,
                provider: provider
            )
        }
        if preferredProvider == .appleSpeech {
            return ProviderSelection(
                requestedProviderID: .appleSpeech,
                displayedProviderID: .appleSpeech,
                provider: AppleSpeechTranscriptionProvider()
            )
        }
        if preferredProvider == .mainModel {
            if CompanionManager.isMainModelLocal() {
                let localProvider: any BuddyTranscriptionProvider = KlickLocalVoiceAvailabilityStore.sttReady
                    ? LocalMLXAudioTranscriptionProvider(
                        displayName: "Main model",
                        baseURLString: AppBundleConfiguration.localEndpointSTTBaseURL() ?? "http://127.0.0.1:11434/v1",
                        modelID: AppBundleConfiguration.localEndpointSTTModelID() ?? "",
                        apiKey: AppBundleConfiguration.localEndpointSTTAPIKey(),
                        requiresLocalServer: false
                    )
                    : AppleSpeechTranscriptionProvider()
                return ProviderSelection(
                    requestedProviderID: .mainModel,
                    displayedProviderID: .mainModel,
                    provider: localProvider
                )
            }
            let mainEndpoint = resolvedMainCloudEndpoint
            let trimmedCloudSTTModelID = AppBundleConfiguration.cloudSTTModelID()?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cloudSTTModelID = (trimmedCloudSTTModelID?.isEmpty == false) ? trimmedCloudSTTModelID : nil
            let provider: any BuddyTranscriptionProvider
            if let cloudSTTModelID {
                provider = LocalMLXAudioTranscriptionProvider(
                    displayName: "Main model",
                    baseURLString: AppBundleConfiguration.cloudSTTBaseURL() ?? mainCloudBaseURLString,
                    modelID: cloudSTTModelID,
                    apiKey: AppBundleConfiguration.cloudSTTAPIKey() ?? AppBundleConfiguration.openAIAPIKey(),
                    requiresLocalServer: false
                )
            } else {
                // The Cloud main model listens itself (audio via /v1/responses,
                // verified working with meta/muse-ember-1.1 on OpenRouter).
                let mainAPIKey = ClickyCodexBackend.isLoopbackBaseURL(mainEndpoint.baseURL)
                    ? nil
                    : AppBundleConfiguration.openAIAPIKey()
                provider = LocalMLXAudioTranscriptionProvider(
                    displayName: "Main model",
                    baseURLString: mainEndpoint.baseURL.absoluteString,
                    modelID: mainEndpoint.modelID,
                    apiKey: mainAPIKey,
                    requiresLocalServer: false,
                    transcribeViaResponsesAudioInput: true
                )
            }
            return ProviderSelection(
                requestedProviderID: .mainModel,
                displayedProviderID: .mainModel,
                provider: provider
            )
        }
        if preferredProvider == .localMLXAudio {
            let provider: any BuddyTranscriptionProvider = KlickLocalVoiceAvailabilityStore.sttReady
                ? LocalMLXAudioTranscriptionProvider()
                : AppleSpeechTranscriptionProvider()
            return ProviderSelection(
                requestedProviderID: .localMLXAudio,
                displayedProviderID: .localMLXAudio,
                provider: provider
            )
        }
        return ProviderSelection(
            requestedProviderID: .appleSpeech,
            displayedProviderID: .appleSpeech,
            provider: AppleSpeechTranscriptionProvider()
        )
    }
}
