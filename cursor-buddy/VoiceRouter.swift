//
//  VoiceRouter.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 1 structural refactoring).
//  Hosts the voice-transcript routing cascade, provider-dispatch cascade,
//  pure voice-routing vocabulary, and SpokenText normalization helpers.
//

import AppKit
import Foundation

/// Spoken-transcript normalization utilities shared by the routing brain and
/// the rest of the app. Pure, `nonisolated`, side-effect-free. These form a
/// closed cluster: the only functions they call are each other.
nonisolated enum SpokenText {

    /// Lowercased, diacritic-folded, punctuation-stripped, single-spaced form
    /// of a transcript — the canonical surface the routing predicates match.
    static func normalizedSpokenCommandText(_ transcript: String) -> String {
        transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}\s]+"#, with: " ", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count
    }

    /// Strips leading filler ("hey", "ok clicky", "i said to", "let's try that
    /// again") and trailing punctuation so a raw transcript becomes a clean
    /// command candidate.
    static func normalizedCommandCandidate(from transcript: String) -> String {
        var candidate = transcript.trimmingCharacters(in: .whitespacesAndNewlines)

        let prefixPatterns = [
            #"(?i)^\s*(?:hey|ok|okay|right|so|yeah|yep|well)[\s,]+"#,
            #"(?i)^\s*(?:oh[\s,]+)?(?:no[\s,\.]+){1,3}"#,
            #"(?i)^\s*(?:clicky|openclicky)[\s,]+"#,
            #"(?i)^\s*(?:hey[\s,]+)?(?:klick|klicky|clicky|openclicky)\s*[,:]+\s*"#,
            #"(?i)^\s*(?:hey[\s,]+)?(?:klick|klicky|clicky|openclicky)(?:[\s,]+(?:bitte|mal))?[\s,]+(?=(?:kannst|k(?:ö|oe|o)nntest|w(?:ü|ue|u)rdest|bitte|(?:ö|oe|o)ffne|(?:ö|oe|o)ffnen|starte|starten|mache?|mach|klicke?|tippe?|dr(?:ü|ue|u)cke?|schreibe?|zeige?|geh|open|launch|click|type|press|please|can|could|would|will)\b)"#,
            #"(?i)^\s*i\s+(?:said|asked|told)\s+(?:for\s+you\s+to|you\s+to|to)\s+"#,
            #"(?i)^\s*(?:let's|lets)\s+try\s+(?:that|this)\s+again[\s,]+"#,
            #"(?i)^\s*(?:(?:can|could|would|will)\s+you\s+)?(?:do|use)\s+(?:the\s+)?computer[\s-]+use(?:\s+then)?\s+(?:to|and)\s+"#
        ]

        var didStripPrefix = true
        while didStripPrefix {
            didStripPrefix = false
            for pattern in prefixPatterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
                guard let match = regex.firstMatch(in: candidate, range: range),
                      let matchRange = Range(match.range, in: candidate) else { continue }
                candidate.removeSubrange(matchRange)
                candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                didStripPrefix = true
            }
        }

        return candidate.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t.,:;!?-–—…"))
    }

    /// Reduces a polite agent request ("can you...", "please...", "tell an
    /// agent to...") down to the bare instruction.
    static func normalizedAgentTaskInstruction(from instruction: String) -> String {
        let trimmedInstruction = normalizedCommandCandidate(from: instruction)
        guard !trimmedInstruction.isEmpty else { return trimmedInstruction }

        let pattern = #"(?i)^\s*(?:(?:can|could|would|will)\s+you\s+|please\s+|(?:ask|tell)\s+(?:an?\s+|the\s+)?agent\s+to\s+)(.+?)[\.\!\?]*\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: trimmedInstruction,
                range: NSRange(trimmedInstruction.startIndex..<trimmedInstruction.endIndex, in: trimmedInstruction)
              ),
              let taskRange = Range(match.range(at: 1), in: trimmedInstruction) else {
            return trimmedInstruction
        }

        return String(trimmedInstruction[taskRange])
            .trimmingCharacters(in: CharacterSet(charactersIn: " \n\t.,:;!?-"))
    }

    static func cleanedAgentTaskInstruction(_ instruction: String) -> String {
        instruction
            .trimmingCharacters(in: CharacterSet(charactersIn: " \n\t.,:;!?-"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
protocol VoiceProviderDispatching: AnyObject {
    var selectedModel: String { get }
    var selectedComputerUseModel: String { get }
    var selectedSpeechModel: String { get }
    var currentUtteranceLanguageHint: String? { get }
    var shouldUseSystemVoiceTTS: Bool { get }
    var shouldBypassOpenAIRealtimeForLocalAudio: Bool { get }
    var effectiveTTSProvider: KlickTTSProvider { get }
    var activeTTSControllerName: String { get }
    var voiceProviderRealtimeSpeechVoiceID: String { get }
    var voiceProviderDeepgramVoiceID: String { get }
    var voiceProviderDeepgramThinkModel: String { get }
    var claudeAPI: ClaudeAPI { get }
    var openAIAPI: OpenAIAPI { get }
    var claudeAgentSDKAPI: ClaudeAgentSDKAPI? { get }
    var codexVoiceSession: CodexVoiceSession { get }
    var openAIRealtimeSpeechClient: OpenAIRealtimeSpeechClient { get }
    func applyVoiceResponseModelSettings(_ modelOption: KlickModelOption)
    func resolvedVoiceResponseModelID(for catalogModelID: String) -> String
    func cachedHTTPReasoningEffort(for endpoint: OpenAIEndpointResolver.ResolvedEndpoint) -> String?
}

@MainActor
protocol VoiceTranscriptRoutingDelegate: AnyObject {
    var voiceRoutingActiveRequestID: String? { get }
    func routeHandlePendingAPIAgentConfirmationIfNeeded(from transcript: String) -> Bool
    func routeHandleAgentCancellationRequestIfNeeded(from transcript: String) -> Bool
    func routeHandleAgentStatusQuestionIfNeeded(from transcript: String) -> Bool
    func routeHandleClearOverlayAnnotationsRequestIfNeeded(from transcript: String) -> Bool
    func routeHandleVisualGuidanceCalibrationCursorSampleIfNeeded(from transcript: String) -> Bool
    func routeIsScreenCalibrationRequest(_ transcript: String) -> Bool
    func routeHandleAgentSelectionRequestIfNeeded(from transcript: String, source: String) -> Bool
    func routeAcceptPendingAgentOfferIfConfirmed(from transcript: String) -> Bool
    func routeSubmitPendingAgentVoiceFollowUp(_ transcript: String) -> Bool
    func routeStartExplicitAgentTaskIfRequested(from transcript: String) -> Bool
    func routeStartAPIAgentLoopIfNeeded(instruction: String, transcript: String, source: String) -> Bool
    func routeHandleDirectComputerUseRequest(from transcript: String, source: String) -> Bool
    func routeMarkDirectComputerUseHandledForActiveRequest()
    func routeHandleQuickLocalVoiceResponseIfNeeded(from transcript: String) -> Bool
    func routeSubmitContextualAgentFollowUp(_ transcript: String, source: String) -> Bool
    func routeClearPendingAgentOffer()
    func routeStartVoiceAgentTaskPlan(
        instruction: String,
        acknowledgement: String?,
        route: String,
        speakAcknowledgement: Bool,
        interruptVoiceResponse: Bool,
        voiceContextUserTranscript: String?
    )
    func routeDeferredLiveAgentRouteInstruction(partialTranscript: String, finalTranscript: String) -> String?
    func routeImplicitAgentTaskInstruction(from transcript: String) -> String?
    func routeSmartAgentRouteDecision(from transcript: String) -> VoiceRouter.SmartRouteDecision?
    func routeHybridAgentTaskInstruction(from transcript: String) -> String?
    func routeShouldEscalateVoiceResponseToAgent(responseText: String, transcript: String) -> Bool
    func routeImplicitFilesystemTaskInstruction(from transcript: String) -> String?
    func routeFilesystemTaskAcknowledgement(from transcript: String) -> String
}

/// Hosts the voice-routing cascade, provider-dispatch cascade, and pure
/// voice-routing classification vocabulary extracted from `CompanionManager`.
@MainActor
final class VoiceRouter {
    struct SmartRouteDecision {
        let instruction: String
        let acknowledgement: String
        let reason: String
        let confidence: Double
    }

    private weak var providerDependencies: (any VoiceProviderDispatching)?
    private weak var routingDelegate: (any VoiceTranscriptRoutingDelegate)?

    private var deferredLiveAgentRoutePartial: String?
    private var deferredLiveAgentRoutePartialAt: Date?
    private static let deferredLiveAgentRoutePartialTTL: TimeInterval = 20

    init(
        providerDependencies: any VoiceProviderDispatching,
        routingDelegate: any VoiceTranscriptRoutingDelegate
    ) {
        self.providerDependencies = providerDependencies
        self.routingDelegate = routingDelegate
    }

    // MARK: - Deferred live agent route state

    func recordDeferredLiveAgentRoutePartial(_ partialTranscript: String) {
        deferredLiveAgentRoutePartial = partialTranscript
        deferredLiveAgentRoutePartialAt = Date()
    }

    func clearDeferredLiveAgentRoutePartial() {
        deferredLiveAgentRoutePartial = nil
        deferredLiveAgentRoutePartialAt = nil
    }

    // MARK: - Voice-routing cascade

    func routeFinalVoiceTranscriptActionIfNeeded(
        _ transcript: String,
        source: String,
        selectionSource: String,
        directComputerUseSource: String,
        includeQuickLocalResponses: Bool,
        hybridAgentStartCountsAsHandled: Bool = false
    ) -> Bool {
        guard let delegate = routingDelegate else { return false }
        // Plain questions stay in Klick; each action path restores focus itself.
        if delegate.routeHandlePendingAPIAgentConfirmationIfNeeded(from: transcript) {
            return true
        }
        if delegate.routeHandleAgentCancellationRequestIfNeeded(from: transcript) {
            return true
        }
        if delegate.routeHandleAgentStatusQuestionIfNeeded(from: transcript) {
            return true
        }
        if delegate.routeHandleClearOverlayAnnotationsRequestIfNeeded(from: transcript) {
            return true
        }
        if delegate.routeHandleVisualGuidanceCalibrationCursorSampleIfNeeded(from: transcript) {
            return true
        }
        // Screen calibration is a voice visual-guidance flow, not Agent Mode.
        // Keep it in the screenshot-aware voice lane even when the user
        // phrases a retry as "get an agent to do a screen calibration."
        if delegate.routeIsScreenCalibrationRequest(transcript) {
            return false
        }
        if delegate.routeHandleAgentSelectionRequestIfNeeded(from: transcript, source: selectionSource) {
            return true
        }
        if delegate.routeAcceptPendingAgentOfferIfConfirmed(from: transcript) {
            return true
        }
        if delegate.routeSubmitPendingAgentVoiceFollowUp(transcript) {
            return true
        }
        if startHybridAgentTaskIfNeeded(from: transcript) {
            return hybridAgentStartCountsAsHandled
        }
        if delegate.routeStartExplicitAgentTaskIfRequested(from: transcript) {
            return true
        }
        if startAgentTaskFromDeferredLiveAgentRouteIfNeeded(transcript) {
            return true
        }
        if delegate.routeStartAPIAgentLoopIfNeeded(instruction: transcript, transcript: transcript, source: source) {
            return true
        }
        if delegate.routeHandleDirectComputerUseRequest(from: transcript, source: directComputerUseSource) {
            delegate.routeMarkDirectComputerUseHandledForActiveRequest()
            return true
        }
        if includeQuickLocalResponses, delegate.routeHandleQuickLocalVoiceResponseIfNeeded(from: transcript) {
            return true
        }
        if delegate.routeSubmitContextualAgentFollowUp(transcript, source: source) {
            return true
        }
        if startSmartAgentTaskIfNeeded(from: transcript) {
            return true
        }
        if startImplicitAgentTaskIfNeeded(from: transcript) {
            return true
        }
        return false
    }

    func startAgentTaskFromDeferredLiveAgentRouteIfNeeded(_ finalTranscript: String) -> Bool {
        guard let delegate = routingDelegate else { return false }
        let trimmedTranscript = finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty,
              let partialTranscript = deferredLiveAgentRoutePartial,
              let partialAt = deferredLiveAgentRoutePartialAt else {
            return false
        }

        let partialAge = Date().timeIntervalSince(partialAt)
        guard partialAge <= Self.deferredLiveAgentRoutePartialTTL,
              let instruction = delegate.routeDeferredLiveAgentRouteInstruction(
                partialTranscript: partialTranscript,
                finalTranscript: trimmedTranscript
              ) else {
            return false
        }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.startAgentTaskFromDeferredLiveAgentRouteIfNeeded"]
            )
            return false
        }

        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "incoming",
            event: "native_cua.final_transcript.deferred_agent_route_recovered",
            fields: [
                "partialTranscript": partialTranscript,
                "finalTranscript": trimmedTranscript,
                "partialAgeMs": Int(partialAge * 1000),
                "executor": "agent_mode",
                "route": "agent.start",
                "requestID": delegate.voiceRoutingActiveRequestID ?? "none"
            ]
        )
        delegate.routeStartVoiceAgentTaskPlan(
            instruction: instruction,
            acknowledgement: nil,
            route: "agent.start",
            speakAcknowledgement: true,
            interruptVoiceResponse: false,
            voiceContextUserTranscript: nil
        )
        return true
    }

    func startImplicitAgentTaskIfNeeded(from finalTranscript: String) -> Bool {
        guard let delegate = routingDelegate else { return false }
        guard let instruction = delegate.routeImplicitAgentTaskInstruction(from: finalTranscript) else {
            return false
        }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.startImplicitAgentTaskIfNeeded"]
            )
            return false
        }

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_task.implicit_route",
            fields: [
                "transcript": finalTranscript,
                "instruction": instruction,
                "executor": "agent_mode",
                "route": "agent.start",
                "requestID": delegate.voiceRoutingActiveRequestID ?? "none"
            ]
        )
        delegate.routeStartVoiceAgentTaskPlan(
            instruction: instruction,
            acknowledgement: "i’ll take care of that in the background.",
            route: "agent.start",
            speakAcknowledgement: true,
            interruptVoiceResponse: false,
            voiceContextUserTranscript: finalTranscript
        )
        return true
    }

    func startSmartAgentTaskIfNeeded(from finalTranscript: String) -> Bool {
        guard let delegate = routingDelegate else { return false }
        guard let decision = delegate.routeSmartAgentRouteDecision(from: finalTranscript) else {
            return false
        }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.startSmartAgentTaskIfNeeded"]
            )
            return false
        }

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_task.smart_route",
            fields: [
                "transcript": finalTranscript,
                "instruction": decision.instruction,
                "reason": decision.reason,
                "confidence": decision.confidence,
                "executor": "agent_mode",
                "route": "agent.start",
                "requestID": delegate.voiceRoutingActiveRequestID ?? "none"
            ]
        )
        delegate.routeStartVoiceAgentTaskPlan(
            instruction: decision.instruction,
            acknowledgement: decision.acknowledgement,
            route: "agent.start",
            speakAcknowledgement: true,
            interruptVoiceResponse: false,
            voiceContextUserTranscript: finalTranscript
        )
        return true
    }

    func startHybridAgentTaskIfNeeded(from transcript: String) -> Bool {
        guard let delegate = routingDelegate else { return false }
        guard let instruction = delegate.routeHybridAgentTaskInstruction(from: transcript) else {
            return false
        }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.startHybridAgentTaskIfNeeded"]
            )
            return false
        }

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_task.hybrid_route",
            fields: [
                "transcript": transcript,
                "instruction": instruction,
                "executor": "agent_mode",
                "route": "agent.hybrid_start",
                "foregroundRoute": "voice.response",
                "requestID": delegate.voiceRoutingActiveRequestID ?? "none"
            ]
        )
        delegate.routeStartVoiceAgentTaskPlan(
            instruction: instruction,
            acknowledgement: "i’ll handle the background part too.",
            route: "agent.hybrid_start",
            speakAcknowledgement: true,
            interruptVoiceResponse: false,
            voiceContextUserTranscript: transcript
        )
        return true
    }

    func autoEscalateVoiceResponseToAgentIfNeeded(
        responseText: String,
        transcript: String,
        source: String,
        route: String = "agent.auto_escalate"
    ) -> Bool {
        guard let delegate = routingDelegate else { return false }
        guard delegate.routeShouldEscalateVoiceResponseToAgent(
            responseText: responseText,
            transcript: transcript
        ) else {
            return false
        }

        let acknowledgement: String
        let instruction: String
        let reason: String
        if let decision = delegate.routeSmartAgentRouteDecision(from: transcript) {
            acknowledgement = decision.acknowledgement
            instruction = decision.instruction
            reason = "smart_\(decision.reason)"
        } else if let filesystemInstruction = delegate.routeImplicitFilesystemTaskInstruction(from: transcript) {
            acknowledgement = delegate.routeFilesystemTaskAcknowledgement(from: transcript)
            instruction = filesystemInstruction
            reason = "filesystem_refusal_recovery"
        } else if let implicitInstruction = delegate.routeImplicitAgentTaskInstruction(from: transcript) {
            acknowledgement = "i’ll take care of that in the background."
            instruction = implicitInstruction
            reason = "implicit_refusal_recovery"
        } else {
            return false
        }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.autoEscalateVoiceResponseToAgentIfNeeded"]
            )
            return false
        }

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_task.voice_auto_escalated",
            fields: [
                "source": source,
                "transcript": transcript,
                "responseText": responseText,
                "instruction": instruction,
                "reason": reason,
                "executor": "agent_mode",
                "route": route,
                "requestID": delegate.voiceRoutingActiveRequestID ?? "none"
            ]
        )

        delegate.routeClearPendingAgentOffer()
        delegate.routeStartVoiceAgentTaskPlan(
            instruction: instruction,
            acknowledgement: acknowledgement,
            route: route,
            speakAcknowledgement: false,
            interruptVoiceResponse: true,
            voiceContextUserTranscript: transcript
        )
        return true
    }

    // MARK: - Provider-dispatch cascade

    func voiceResponseExecutionFields(effectiveModelID: String? = nil) -> [String: Any] {
        guard let deps = providerDependencies else { return [:] }
        let selectedVoiceResponseModel = KlickModelCatalog.voiceResponseModel(withID: deps.selectedModel)
        let executionModel = effectiveModelID.map { KlickModelCatalog.voiceResponseModel(withID: $0) }
            ?? selectedVoiceResponseModel
        let resolvedExecutionModelID = deps.resolvedVoiceResponseModelID(for: executionModel.id)
        var fields: [String: Any] = [
            "executor": "voice_response",
            "model": resolvedExecutionModelID,
            "modelProvider": executionModel.provider.rawValue,
            "maxOutputTokens": executionModel.maxOutputTokens,
            "playbackEngine": deps.shouldUseSystemVoiceTTS ? "system_voice" : deps.effectiveTTSProvider.rawValue,
            "playbackController": deps.activeTTSControllerName,
            "speechModel": deps.selectedSpeechModel,
            "speechVoice": deps.voiceProviderRealtimeSpeechVoiceID
        ]

        if executionModel.id != selectedVoiceResponseModel.id {
            fields["selectedVoiceResponseModel"] = selectedVoiceResponseModel.id
            fields["visualAnalysisModel"] = resolvedExecutionModelID
            fields["realtimeVisualPathOverride"] = KlickModelCatalog.isSpeechModelID(selectedVoiceResponseModel.id)
        }

        switch executionModel.provider {
        case .apple:
            fields["executionMethod"] = "AppleFoundationModelsVoiceClient.analyzeVoiceResponse"
            fields["authMode"] = "apple_foundation_models"
            fields["transport"] = "on_device"
            fields["streamingMethod"] = "language_model_session_respond"
            fields["provider"] = "apple_foundation_models"
        case .anthropic:
            if AppBundleConfiguration.anthropicAPIKey() != nil {
                fields["executionMethod"] = "ClaudeAPI.analyzeImageStreaming"
                fields["authMode"] = "anthropic_api_key_primary"
                fields["transport"] = "sse"
                fields["streamingMethod"] = "URLSession.bytes"
                fields["agentSDKFallbackAvailable"] = deps.claudeAgentSDKAPI != nil
            } else if deps.claudeAgentSDKAPI != nil {
                fields["executionMethod"] = "ClaudeAgentSDKAPI.analyzeImageStreaming"
                fields["authMode"] = "local_claude_agent_sdk_primary"
                fields["transport"] = "agent_sdk_query"
                fields["streamingMethod"] = "claude_agent_sdk_query"
                fields["apiKeyFallback"] = false
            } else {
                fields["executionMethod"] = "ClaudeAgentSDKAPI.analyzeImageStreaming"
                fields["authMode"] = "local_claude_agent_sdk_missing"
                fields["transport"] = "agent_sdk_query"
                fields["streamingMethod"] = "claude_agent_sdk_query"
            }
        case .openAI:
            let openAIEndpoint = OpenAIEndpointResolver.resolve(
                modelID: KlickModelCatalog.isSpeechModelID(executionModel.id)
                    ? KlickModelCatalog.voiceAnalysisModel(withID: executionModel.id).id
                    : executionModel.id
            )
            if KlickModelCatalog.isSpeechModelID(executionModel.id) && !deps.shouldBypassOpenAIRealtimeForLocalAudio {
                fields["executionMethod"] = "OpenAIRealtimeSpeechClient.beginBidirectionalVoiceTurn"
                fields["authMode"] = "openai_api_key_primary"
                fields["transport"] = "realtime_websocket"
                fields["streamingMethod"] = "input_audio_buffer.append + response.output_audio.delta"
                fields["inputPath"] = "realtime_input_audio_buffer"
                fields["bypassesWhisper"] = true
                fields["playbackEngine"] = KlickTTSProvider.openAIRealtime.rawValue
                fields["speechModel"] = executionModel.id
            } else if AppBundleConfiguration.openAIAPIKey() != nil {
                fields["executionMethod"] = "OpenAIAPI.analyzeImageStreaming"
                fields["authMode"] = "openai_api_key_primary"
                fields["transport"] = "responses_api_sse"
                fields["streamingMethod"] = "URLSession.bytes"
                fields["url"] = openAIEndpoint.responsesURL.absoluteString
                fields["model"] = openAIEndpoint.modelID
                fields["codexFallbackAvailable"] = true
            } else {
                fields["executionMethod"] = "CodexVoiceSession.analyzeImageStreaming"
                fields["authMode"] = "local_codex_chatgpt_primary"
                fields["transport"] = "codex_app_server_stdio"
                fields["streamingMethod"] = "codex_app_server_agentMessage_delta"
                fields["url"] = openAIEndpoint.responsesURL.absoluteString
                fields["apiKeyFallback"] = false
            }
        case .deepgram:
            fields["executionMethod"] = "DeepgramVoiceAgentClient.beginBidirectionalVoiceTurn"
            fields["authMode"] = "deepgram_api_key_primary"
            fields["transport"] = "deepgram_voice_agent_websocket"
            fields["streamingMethod"] = "binary PCM in/out + ConversationText"
            fields["inputPath"] = "deepgram_voice_agent_pcm_stream"
            fields["bypassesWhisper"] = true
            fields["playbackEngine"] = "deepgram_voice_agent"
            fields["speechVoice"] = deps.voiceProviderDeepgramVoiceID
            fields["thinkModel"] = deps.voiceProviderDeepgramThinkModel
        case .codex:
            fields["executionMethod"] = "CodexVoiceSession.analyzeImageStreaming"
            fields["authMode"] = "local_codex_chatgpt_primary"
            fields["transport"] = "codex_app_server_stdio"
            fields["streamingMethod"] = "codex_app_server_agentMessage_delta"
            fields["apiKeyFallback"] = AppBundleConfiguration.openAIAPIKey() != nil
        }

        return fields
    }

    func analyzeVoiceResponse(
        images: [(data: Data, label: String)],
        modelID: String? = nil,
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        assistantPrefill: String? = nil,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void,
        recordContextUsage: Bool = true
    ) async throws -> String {
        guard let deps = providerDependencies else {
            throw CancellationError()
        }
        let requestedModelID = modelID ?? deps.selectedModel
        let selectedVoiceResponseModel = KlickModelCatalog.isSpeechModelID(requestedModelID)
            ? KlickModelCatalog.voiceAnalysisModel(withID: requestedModelID)
            : KlickModelCatalog.voiceResponseModel(withID: requestedModelID)
        deps.applyVoiceResponseModelSettings(selectedVoiceResponseModel)
        let contextWindow = KlickModelCatalog.resolvedContextWindowTokens(forModelID: selectedVoiceResponseModel.id)
        if recordContextUsage {
            let historyCharacters = conversationHistory.reduce(0) {
                $0 + $1.userPlaceholder.count + $1.assistantResponse.count
            }
            let imageLabelCharacters = images.reduce(0) { $0 + $1.label.count }
            KlickContextUsageStore.shared.ask = KlickContextUsage.estimated(
                textCharacters: systemPrompt.count + userPrompt.count + historyCharacters + imageLabelCharacters,
                imageCount: images.count,
                maxTokens: contextWindow
            )
        }
        // Provider-reported token counts replace the estimate once a response
        // arrives. reportedWindow is 0 when the backend did not state a
        // context window; the catalog value is used then.
        let storeReportedUsage: @Sendable (_ usedTokens: Int, _ reportedWindow: Int) -> Void = { usedTokens, reportedWindow in
            guard recordContextUsage, usedTokens > 0 else { return }
            let maxTokens = reportedWindow > 0 ? reportedWindow : contextWindow
            Task { @MainActor in
                KlickContextUsageStore.shared.ask = KlickContextUsage(
                    usedTokens: usedTokens,
                    maxTokens: maxTokens,
                    isEstimated: reportedWindow <= 0
                )
            }
        }

        switch selectedVoiceResponseModel.provider {
        case .apple:
            return try await AppleFoundationModelsVoiceClient.analyzeVoiceResponse(
                images: images,
                systemPrompt: systemPrompt,
                conversationHistory: conversationHistory,
                userPrompt: userPrompt,
                expectedLanguageHint: deps.currentUtteranceLanguageHint,
                onTextChunk: onTextChunk
            )
        case .anthropic:
            return try await analyzeClaudeResponse(
                images: images,
                model: selectedVoiceResponseModel.id,
                systemPrompt: systemPrompt,
                conversationHistory: conversationHistory,
                userPrompt: userPrompt,
                assistantPrefill: assistantPrefill,
                onTextChunk: onTextChunk,
                onUsage: storeReportedUsage
            )
        case .openAI:
            // OpenAI Responses API uses a different shape — assistant
            // prefill is not supported the same way. The system-prompt
            // directive carries the constraint here.
            return try await analyzeOpenAIOrCodexVoiceResponse(
                images: images,
                model: selectedVoiceResponseModel.id,
                systemPrompt: systemPrompt,
                conversationHistory: conversationHistory,
                userPrompt: userPrompt,
                onTextChunk: onTextChunk,
                onUsage: storeReportedUsage
            )
        case .deepgram:
            throw NSError(
                domain: "DeepgramVoiceAgentClient",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "Deepgram Voice Agent handles live microphone turns directly; text/screenshot fallback should route through a normal response model."]
            )
        case .codex:
            return try await analyzeCodexVoiceResponse(
                images: images,
                model: selectedVoiceResponseModel.id,
                systemPrompt: systemPrompt,
                conversationHistory: conversationHistory,
                userPrompt: userPrompt,
                onTextChunk: onTextChunk,
                onUsage: storeReportedUsage
            )
        }
    }

    func analyzeClaudeResponse(
        images: [(data: Data, label: String)],
        model: String,
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        assistantPrefill: String? = nil,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ usedTokens: Int, _ reportedWindow: Int) -> Void)? = nil
    ) async throws -> String {
        guard let deps = providerDependencies else {
            throw CancellationError()
        }
        // Inference routing rule: Claude Agent SDK FIRST (uses the local
        // Claude Code sign-in the user already pays for), direct ClaudeAPI
        // HTTP only as fallback when the SDK is unavailable or throws.
        // Never short-circuit to HTTP for latency or capability reasons —
        // direct REST bills per token on the user's card.
        print("🧠 analyzeClaudeResponse: model=\(model) sdkAvailable=\(deps.claudeAgentSDKAPI != nil) httpKey=\(AppBundleConfiguration.anthropicAPIKey() != nil) prefill=\(assistantPrefill?.isEmpty == false)")
        let modelOption = KlickModelCatalog.voiceResponseModel(withID: model)

        if let claudeAgentSDKAPI = deps.claudeAgentSDKAPI {
            do {
                claudeAgentSDKAPI.model = modelOption.id
                claudeAgentSDKAPI.maxOutputTokens = modelOption.maxOutputTokens
                print("🧠 analyzeClaudeResponse: using Agent SDK bridge")
                let (text, _) = try await claudeAgentSDKAPI.analyzeImageStreaming(
                    images: images,
                    systemPrompt: systemPrompt,
                    conversationHistory: conversationHistory,
                    userPrompt: userPrompt,
                    // M16: forward prefill to the SDK (primary) path so it behaves
                    // like the HTTP fallback below.
                    assistantPrefill: assistantPrefill,
                    onTextChunk: onTextChunk
                )
                return text
            } catch is CancellationError {
                // Cancellation means the user interrupted the primary SDK path;
                // it is not an availability failure and must never trigger a
                // paid direct-HTTP fallback.
                throw CancellationError()
            } catch {
                guard AppBundleConfiguration.anthropicAPIKey() != nil else { throw error }
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "voice.response_fallback",
                    fields: [
                        "from": "claude_agent_sdk",
                        "to": "anthropic_api_key",
                        "error": error.localizedDescription
                    ]
                )
                print("🔁 analyzeClaudeResponse: Agent SDK failed, falling back to direct HTTP: \(error.localizedDescription)")
            }
        }

        if AppBundleConfiguration.anthropicAPIKey() != nil {
            deps.claudeAPI.model = modelOption.id
            deps.claudeAPI.maxOutputTokens = modelOption.maxOutputTokens
            print("🧠 analyzeClaudeResponse: using direct HTTP streaming (ClaudeAPI fallback)")
            let (text, _) = try await deps.claudeAPI.analyzeImageStreaming(
                images: images,
                systemPrompt: systemPrompt,
                conversationHistory: conversationHistory,
                userPrompt: userPrompt,
                assistantPrefill: assistantPrefill,
                onTextChunk: onTextChunk,
                onUsage: onUsage
            )
            return text
        }

        print("❌ analyzeClaudeResponse: no SDK and no HTTP key — Claude not configured")
        throw NSError(
            domain: "ClaudeAgentSDKAPI",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Claude is not configured. Sign in to Claude Code locally or set an Anthropic API key."]
        )
    }

    func analyzeOpenAIOrCodexVoiceResponse(
        images: [(data: Data, label: String)],
        model: String,
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ usedTokens: Int, _ reportedWindow: Int) -> Void)? = nil
    ) async throws -> String {
        guard let deps = providerDependencies else {
            throw CancellationError()
        }
        let modelOption = KlickModelCatalog.voiceAnalysisModel(withID: model)
        let endpoint = OpenAIEndpointResolver.resolve(modelID: modelOption.id)
        let resolvedModelID = endpoint.modelID
        if !KlickModelCatalog.isSpeechModelID(modelOption.id),
           !CodexRuntimeLocator.isRuntimeAvailable() {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.analyzeOpenAIOrCodexVoiceResponse"]
            )
        } else if !KlickModelCatalog.isSpeechModelID(modelOption.id) {
            do {
                return try await analyzeCodexVoiceResponse(
                    images: images,
                    model: modelOption.id,
                    systemPrompt: systemPrompt,
                    conversationHistory: conversationHistory,
                    userPrompt: userPrompt,
                    onTextChunk: onTextChunk,
                    onUsage: onUsage
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard AppBundleConfiguration.openAIAPIKey() != nil || ClickyCodexBackend.isLoopbackBaseURL(endpoint.baseURL) else { throw error }
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "voice.response_fallback",
                    fields: [
                        "from": "codex_voice_session",
                        "to": "openai_api_key",
                        "url": endpoint.responsesURL.absoluteString,
                        "model": resolvedModelID,
                        "codexModel": ClickyCodexBackend.resolvedModelID(
                            for: KlickModelCatalog.codexVoiceSessionModel(withID: modelOption.id).id
                        ),
                        "error": error.localizedDescription
                    ]
                )
            }
        }

        guard AppBundleConfiguration.openAIAPIKey() != nil || ClickyCodexBackend.isLoopbackBaseURL(endpoint.baseURL) else {
            throw NSError(
                domain: "OpenAIAPI",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "OpenAI is not configured for this voice analysis request (url=\(endpoint.responsesURL.absoluteString), model=\(resolvedModelID))."]
            )
        }

        deps.openAIAPI.model = resolvedModelID
        deps.openAIAPI.maxOutputTokens = modelOption.maxOutputTokens
        deps.openAIAPI.reasoningEffort = deps.cachedHTTPReasoningEffort(for: endpoint)
        let (text, _) = try await deps.openAIAPI.analyzeImageStreaming(
            images: images,
            systemPrompt: systemPrompt,
            conversationHistory: conversationHistory,
            userPrompt: userPrompt,
            onTextChunk: onTextChunk,
            onUsage: onUsage
        )
        return text
    }

    func analyzeCodexVoiceResponse(
        images: [(data: Data, label: String)],
        model: String,
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ usedTokens: Int, _ reportedWindow: Int) -> Void)? = nil
    ) async throws -> String {
        guard let deps = providerDependencies else {
            throw CancellationError()
        }
        let modelOption = KlickModelCatalog.codexVoiceSessionModel(withID: model)
        deps.codexVoiceSession.model = ClickyCodexBackend.resolvedModelID(for: modelOption.id)
        let (text, _) = try await deps.codexVoiceSession.analyzeImageStreaming(
            images: images,
            systemPrompt: systemPrompt,
            conversationHistory: conversationHistory,
            userPrompt: userPrompt,
            onTextChunk: onTextChunk
        )
        if let reported = deps.codexVoiceSession.latestTokenUsage {
            onUsage?(reported.usedTokens, reported.windowTokens)
        }
        return text
    }

    func analyzeComputerUsePointingResponse(
        image: (data: Data, label: String),
        capture: CompanionScreenCapture,
        systemPrompt: String,
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void
    ) async throws -> String {
        guard let deps = providerDependencies else {
            throw CancellationError()
        }
        let selectedPointingModel = KlickModelCatalog.computerUseModel(withID: deps.selectedComputerUseModel)
        let resolver = Self.computerUsePointingResolver(
            selectedVoiceModelID: deps.selectedModel,
            selectedComputerUseModelID: deps.selectedComputerUseModel
        )

        switch resolver {
        case .openAIRealtime:
            let text = try await deps.openAIRealtimeSpeechClient.analyzeImageResponse(
                images: [image],
                modelID: selectedPointingModel.id,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                onTextChunk: onTextChunk
            )
            return text
        case .anthropicAPI:
            return try await analyzeClaudeResponse(
                images: [image],
                model: selectedPointingModel.id,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                onTextChunk: onTextChunk
            )
        case .codexCLI:
            guard CodexRuntimeLocator.isRuntimeAvailable() else {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "internal",
                    event: "codex_runtime_missing.skipped",
                    fields: ["caller": "CompanionManager.analyzeComputerUsePointingResponse"]
                )
                return ""
            }
            let fallbackToOpenAI: @MainActor (String, Error?) async throws -> String? = { reason, error in
                guard OpenAIEndpointResolver.usesCustomBaseURL() || AppBundleConfiguration.openAIAPIKey() != nil else {
                    return nil
                }
                let endpoint = OpenAIEndpointResolver.resolve(modelID: selectedPointingModel.id)
                var fields: [String: Any] = [
                    "reason": reason,
                    "model": selectedPointingModel.id,
                    "resolvedModel": endpoint.modelID
                ]
                if let error {
                    fields["error"] = error.localizedDescription
                }
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "internal",
                    event: "native_cua.pointing.codex_fallback",
                    fields: fields
                )
                deps.openAIAPI.model = endpoint.modelID
                deps.openAIAPI.reasoningEffort = deps.cachedHTTPReasoningEffort(for: endpoint)
                let (text, _) = try await deps.openAIAPI.analyzeImage(
                    images: [image],
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt
                )
                onTextChunk(text)
                return text
            }
            let detector = CodexPointDetector(model: ClickyCodexBackend.resolvedModelID(for: selectedPointingModel.id))
            let text: String
            do {
                text = try await detector.detectPointTag(
                    screenshotData: image.data,
                    screenshotLabel: image.label,
                    userQuestion: userPrompt,
                    systemPrompt: systemPrompt,
                    displayWidthInPixels: capture.screenshotWidthInPixels,
                    displayHeightInPixels: capture.screenshotHeightInPixels
                )
            } catch {
                if let fallbackText = try? await fallbackToOpenAI("error", error) {
                    return fallbackText
                }
                throw error
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let fallbackText = try? await fallbackToOpenAI("empty_response", nil) {
                    return fallbackText
                }
            } else if !text.contains("[POINT:") && !text.contains("[REF:") {
                if let fallbackText = try? await fallbackToOpenAI("no_tag", nil) {
                    return fallbackText
                }
            }
            onTextChunk(text)
            return text
        case .openAIResponses:
            let pointingEndpoint = OpenAIEndpointResolver.resolve(modelID: selectedPointingModel.id)
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "native_cua.pointing.openai_request",
                fields: [
                    "model": selectedPointingModel.id,
                    "resolvedModel": pointingEndpoint.modelID,
                    "codexRuntimeAvailable": CodexRuntimeLocator.isRuntimeAvailable()
                ]
            )
            deps.openAIAPI.model = pointingEndpoint.modelID
            deps.openAIAPI.reasoningEffort = deps.cachedHTTPReasoningEffort(for: pointingEndpoint)
            let (text, _) = try await deps.openAIAPI.analyzeImage(
                images: [image],
                systemPrompt: systemPrompt,
                userPrompt: userPrompt
            )
            onTextChunk(text)
            return text
        case .unsupported:
            throw NSError(
                domain: "OpenClickyComputerUsePointing",
                code: -21,
                userInfo: [NSLocalizedDescriptionKey: "\(selectedPointingModel.id) is not a supported pointing model."]
            )
        }
    }

    static func computerUsePointingResolver(
        selectedVoiceModelID _: String,
        selectedComputerUseModelID: String
    ) -> KlickComputerUsePointingResolver {
        let pointingModel = KlickModelCatalog.computerUseModel(withID: selectedComputerUseModelID)
        if pointingModel.provider == .openAI,
           KlickModelCatalog.isSpeechModelID(pointingModel.id) {
            return OpenAIEndpointResolver.usesCustomBaseURL() ? .openAIResponses : .openAIRealtime
        }

        switch pointingModel.provider {
        case .anthropic:
            return .anthropicAPI
        case .codex:
            if !CodexRuntimeLocator.isRuntimeAvailable(),
               OpenAIEndpointResolver.usesCustomBaseURL() || AppBundleConfiguration.openAIAPIKey() != nil {
                return .openAIResponses
            }
            return .codexCLI
        case .openAI:
            return .openAIResponses
        case .apple, .deepgram:
            return .unsupported
        }
    }

    // MARK: - Agent-work vocabulary

    nonisolated static func containsAgentWorkAction(_ normalized: String) -> Bool {
        let actionPattern = #"\b(?:check|look\s+at|take\s+a\s+look|inspect|review|audit|fix|modify|change|update|edit|build|create|make|write|draft|research|search|find|summari[sz]e|organize|clean\s+up|cleanup|test|run|install|compare|read|move|rename|delete|prune|optimi[sz]e|wire|implement|add|remove|route|delegate|ensure|verify|validate|confirm|diagnose|investigate|repair|polish|improve|finish|sort\s+out|deal\s+with|take\s+care\s+of|make\s+sure|look\s+into|figure\s+out)\b"#
        return normalized.range(of: actionPattern, options: .regularExpression) != nil
    }

    nonisolated static func containsDurableWorkTarget(_ normalized: String) -> Bool {
        let targetPattern = #"\b(?:openclicky|clicky|github|repo|repository|codebase|project|app|settings|preference|preferences|log|logs|memory|skill|skills|desktop|download|downloads|document|documents|folder|folders|file|files|code|diff|git|branch|pull\s+request|pr|issue|issues|bug|test|tests|build|swift|xcode|email|gmail|calendar|spreadsheet|sheet|doc|slides|voice|realtime|computer\s+use|tool|tools|tooling|model|models|routing|route|background|agent\s+mode)\b"#
        return normalized.range(of: targetPattern, options: .regularExpression) != nil
    }

    nonisolated static func containsFreshResearchRequest(_ normalized: String) -> Bool {
        let researchPattern = #"\b(?:latest|live|price|news|weather|schedule|standings|research|look\s+up|search\s+(?:the\s+)?web|google|browse)\b"#
        return normalized.range(of: researchPattern, options: .regularExpression) != nil
    }

    nonisolated static func isSensitiveOrDestructiveAgentTaskRequest(_ normalized: String) -> Bool {
        let destructivePattern = #"\b(?:delete|remove|erase|wipe|destroy|drop|revoke|reset|nuke|clear|purge|uninstall|terminate|kill)\b"#
        let broadScopePattern = #"\b(?:all|everything|entire|whole)\b"#
        let destructiveTargetPattern = #"\b(?:file|files|folder|folders|directory|directories|repo|repository|branch|branches|commit|commits|tag|tags|history|database|databases|keychain|account|accounts)\b"#
        let sensitiveTargetsPattern = #"\b(?:account|accounts|credential|credentials|password|passwords|token|tokens|api\s*key|secret|secrets|permission|permissions|auth|ssh|private\s+key|keychain|database|databases|prod|production|system\s+settings)\b"#

        let hasDestructiveVerb = normalized.range(of: destructivePattern, options: .regularExpression) != nil
        let hasBroadScope = normalized.range(of: broadScopePattern, options: .regularExpression) != nil
        let hasDestructiveTarget = normalized.range(of: destructiveTargetPattern, options: .regularExpression) != nil
        let hasSensitiveTarget = normalized.range(of: sensitiveTargetsPattern, options: .regularExpression) != nil

        // Safety policy:
        // - credential/permission/auth targets are always confirmation-worthy.
        // - destructive verbs are confirmation-worthy when aimed at a destructive target
        //   or broad-scope operation.
        return hasSensitiveTarget || (hasDestructiveVerb && (hasBroadScope || hasDestructiveTarget))
    }

    // MARK: Hybrid (do-now + fix-in-background) cues

    nonisolated static func containsHybridForegroundCue(_ normalized: String) -> Bool {
        let foregroundPattern = #"\b(?:what|why|how|who|when|where|explain|tell\s+me|describe|summari[sz]e|answer|quick\s+(?:answer|thought|view)|what\s+do\s+you\s+think|do\s+you\s+think)\b"#
        return normalized.range(of: foregroundPattern, options: .regularExpression) != nil
    }

    nonisolated static func containsHybridBackgroundCue(_ normalized: String) -> Bool {
        let backgroundPattern = #"\b(?:background|agent|agents|agent\s+mode|codex|do\s+the\s+work|work\s+on\s+it|take\s+care\s+of\s+it|also\s+(?:fix|implement|patch|research|find|check|review|update|change|build|create)|while\s+you(?:'re|re)?\s+(?:at\s+it|doing\s+that)|combination\s+of\s+the\s+two)\b"#
        return normalized.range(of: backgroundPattern, options: .regularExpression) != nil
    }

    // MARK: Natural / referential background-work cues

    nonisolated static func containsNaturalBackgroundWorkCue(_ normalized: String) -> Bool {
        let cuePattern = #"\b(?:make\s+sure|ensure|verify|validate|confirm|look\s+into|figure\s+out|sort\s+out|deal\s+with|take\s+care\s+of|get\s+(?:this|that|it|.+?)\s+working|wire\s+(?:up|in)|hook\s+(?:up|in)|set\s+up|finish|polish|improve|repair|diagnose|investigate)\b"#
        if normalized.range(of: cuePattern, options: .regularExpression) != nil {
            return true
        }

        let makeUsePattern = #"\b(?:make|have)\b.{1,80}\b(?:use|using|route|routing|send|sending|call|calling)\b"#
        return normalized.range(of: makeUsePattern, options: .regularExpression) != nil
    }

    nonisolated static func containsReferentialWorkTarget(_ normalized: String) -> Bool {
        let referencePattern = #"\b(?:this|that|it|here|current\s+(?:file|screen|window|page|repo|repository|project|app)|visible\s+(?:file|code|screen|window|page)|selected\s+(?:text|file|code|region)|the\s+(?:current|visible|selected)\s+(?:thing|part|file|code|screen|window|page)|what\s+we\s+(?:just\s+)?(?:talked|discussed)\s+about|the\s+thing\s+from\s+before)\b"#
        return normalized.range(of: referencePattern, options: .regularExpression) != nil
    }
}
