//
//  CompanionManager+AIResponsePipeline.swift
//  cursor-buddy
//

@preconcurrency import AVFoundation
import OCComputerUseCore
import AppKit
import Combine
import CoreAudio
import Foundation
import os
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers
import OCCore
import OCUI
@preconcurrency import OCBrowser
import OCMarkdown
import OCMemory

extension CompanionManager {
    // MARK: - AI Response Pipeline

    /// Captures a screenshot, sends it along with the transcript to Claude,
    /// and plays the response aloud via ElevenLabs TTS. The cursor stays in
    /// the spinner/processing state until TTS audio begins playing.
    /// Claude's response may include a [POINT:x,y:label] tag which triggers
    /// the buddy to fly to that element on screen.
    func sendTranscriptToClaudeWithScreenshot(transcript: String) {
        rememberMainConversationUserPrompt(transcript, source: "voice_response")
        interruptCurrentVoiceResponse()
        voiceState = .processing
        let timing = activeRequestTiming
        let plannedVoiceAnalysisModelID: String? = {
            let selectedVoiceResponseModel = KlickModelCatalog.voiceResponseModel(withID: selectedModel)
            guard KlickModelCatalog.isSpeechModelID(selectedVoiceResponseModel.id) else {
                return nil
            }
            if shouldBypassOpenAIRealtimeForLocalAudio {
                return KlickModelCatalog.voiceAnalysisModel(withID: selectedVoiceResponseModel.id).id
            }
            guard Self.shouldAttachScreenContext(to: transcript) else {
                return nil
            }
            return KlickModelCatalog.voiceAnalysisModel(withID: selectedVoiceResponseModel.id).id
        }()
        var executionFields = voiceResponseExecutionFields(effectiveModelID: plannedVoiceAnalysisModelID)
        executionFields["transcriptLength"] = transcript.count
        let executionStartedAt = markRequestExecutionStarted(
            route: "voice.response",
            timing: timing,
            extra: executionFields
        )
        let requestID = timing?.requestID
        let completionToken = UUID()
        let completionState = KlickRequestCompletionState()
        currentVoiceResponseRequestID = requestID
        currentVoiceResponseCompletionToken = completionToken
        currentVoiceResponseCancellationHandler = { [weak self] reason in
            guard let self, !completionState.didComplete else { return }
            completionState.didComplete = true
            var completionFields = self.voiceResponseExecutionFields(effectiveModelID: plannedVoiceAnalysisModelID)
            completionFields["cancelledAt"] = reason
            completionFields["audioPlaybackState"] = "interrupted"
            self.markRequestCompleted(
                route: "voice.response",
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "cancelled",
                extra: completionFields
            )
            if self.currentVoiceResponseCompletionToken == completionToken {
                self.currentVoiceResponseCancellationHandler = nil
                self.currentVoiceResponseRequestID = nil
                self.currentVoiceResponseCompletionToken = nil
            }
        }

        let responseTaskToken = UUID()
        currentResponseTaskToken = responseTaskToken
        currentResponseTask = Task {
            defer { self.clearCurrentResponseTask(ifMatches: responseTaskToken) }
            // Stay in processing (spinner) state — no streaming text displayed
            self.voiceState = .processing

            func completeRequest(status: String = "success", extra: [String: Any] = [:]) async {
                await MainActor.run {
                    guard !completionState.didComplete else { return }
                    completionState.didComplete = true
                    if self.currentVoiceResponseCompletionToken == completionToken {
                        self.currentVoiceResponseCancellationHandler = nil
                        self.currentVoiceResponseRequestID = nil
                        self.currentVoiceResponseCompletionToken = nil
                    }
                    self.scheduleVoiceResponseCaptionClear()
                    var completionFields = self.voiceResponseExecutionFields(effectiveModelID: plannedVoiceAnalysisModelID)
                    extra.forEach { completionFields[$0.key] = $0.value }
                    self.markRequestCompleted(
                        route: "voice.response",
                        executionStartedAt: executionStartedAt,
                        timing: timing,
                        status: status,
                        extra: completionFields
                    )
                }
            }

            do {
                KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "voice_question")
                let historyForAPI = self.voiceConversationHistoryForAPI()

                // Circle-while-talking: if the user drew a freehand trail during
                // this PTT hold, always attach visual context (crop + full screen).
                let circleHandoff = await self.consumePendingCircleSelectHandoff(instruction: transcript)

                // The screen is sent with every question so the answer can see the
                // user's context; text-only turns simply capture again instead of
                // reusing a prewarmed image.
                let captureStartedAt = Date()
                // Always attach the screen: the answer must see what the user is
                // looking at. If macOS screen recording permission is missing the
                // capture returns nothing and the prompt falls back to text-only.
                let shouldAttachScreenContext = true
                let screenCaptures: [CompanionScreenCapture]
                if shouldAttachScreenContext {
                    screenCaptures = try await captureAllScreensForVoiceResponseIfAvailable()
                } else {
                    prewarmedScreenshotTask?.cancel()
                    prewarmedScreenshotTask = nil
                    prewarmedScreenshotStartedAt = nil
                    screenCaptures = []
                }
                let cameraFrame = await screenContextCoordinator.captureCameraFrameForVoiceResponseIfAvailable(transcript: transcript)
                let captureImageBytes = screenCaptures.reduce(0) { $0 + $1.imageData.count }
                    + (circleHandoff?.imageData.count ?? 0)
                    + (cameraFrame?.data.count ?? 0)
                self.markRequestStageCompleted(
                    route: "voice.response",
                    stage: "screen_capture",
                    stageStartedAt: captureStartedAt,
                    timing: timing,
                    extra: [
                        "executor": "screen_capture",
                        "executionMethod": shouldAttachScreenContext ? "captureAllScreensForVoiceResponseIfAvailable" : "skipped_text_only_turn",
                        "controller": "ScreenCaptureKit",
                        "screenContextNeeded": shouldAttachScreenContext,
                        "screenCount": screenCaptures.count,
                        "circleSelectAttached": circleHandoff != nil,
                        "cameraContextAttached": cameraFrame != nil,
                        "imageBytes": captureImageBytes
                    ]
                )

                guard !Task.isCancelled else {
                    await completeRequest(status: "cancelled", extra: ["cancelledAt": "after_screen_capture"])
                    return
                }

                // Build image labels with the actual screenshot pixel dimensions
                // so Claude's coordinate space matches the image it sees. We
                // scale from screenshot pixels to display points ourselves.
                var labeledImages: [(data: Data, label: String)] = []
                if let circleHandoff {
                    let rect = circleHandoff.selection.captureRect
                    labeledImages.append((
                        data: circleHandoff.imageData,
                        label: "primary focus - selected region the user outlined (\(Int(rect.width))x\(Int(rect.height)) pt). The question is about THIS area; answer about it first."
                    ))
                }
                let screenLabelPrefix = circleHandoff != nil ? "background only, not the question's target - " : ""
                labeledImages.append(contentsOf: screenCaptures.map { capture in
                    let dimensionInfo = " (image dimensions: \(capture.screenshotWidthInPixels)x\(capture.screenshotHeightInPixels) pixels)"
                    return (data: capture.imageData, label: screenLabelPrefix + capture.label + dimensionInfo)
                })
                if let cameraFrame {
                    labeledImages.append((data: cameraFrame.data, label: cameraFrame.label))
                }

                let userPromptForClaude: String
                if labeledImages.isEmpty {
                    userPromptForClaude = "\(transcript)\n\nNo screenshot is available. Answer from the transcript only and use [POINT:none]."
                } else if let circleHandoff {
                    let selection = circleHandoff.selection
                    let comment = selection.comment.trimmingCharacters(in: .whitespacesAndNewlines)
                    let ambientSummary = selection.ambientSummary.trimmingCharacters(in: .whitespacesAndNewlines)
                    var promptLines: [String] = [transcript]
                    if !comment.isEmpty, comment != transcript.trimmingCharacters(in: .whitespacesAndNewlines) {
                        promptLines.append(comment)
                    }
                    promptLines.append(
                        "Focus: the FIRST image is the screen region the user outlined, and your answer must be about that region. The following images show the rest of the screen as background only — do not answer about them and do not switch to another app or window that merely appears there. Use the background only if the content of the outlined region cannot be understood without it."
                    )
                    if !ambientSummary.isEmpty {
                        promptLines.append("Background context (not the focus): \(ambientSummary)")
                    }
                    userPromptForClaude = promptLines.joined(separator: "\n")
                } else if !screenCaptures.isEmpty {
                    userPromptForClaude = "\(transcript)\nNo region is outlined, so the question refers to the whole screen."
                } else {
                    userPromptForClaude = transcript
                }

                let shouldSpeak = self.shouldSpeakCurrentResponse
                let hasVisualContext = !labeledImages.isEmpty
                let selectedVoiceResponseModel = KlickModelCatalog.voiceResponseModel(withID: self.selectedModel)
                let bypassOpenAIRealtime = KlickModelCatalog.isSpeechModelID(selectedVoiceResponseModel.id)
                    && (self.shouldBypassOpenAIRealtimeForLocalAudio || !shouldSpeak)
                let isRealtimeResponseModel = KlickModelCatalog.isSpeechModelID(self.selectedModel) && !bypassOpenAIRealtime
                let visualAnalysisModelID = ((isRealtimeResponseModel && hasVisualContext) || bypassOpenAIRealtime)
                    ? KlickModelCatalog.voiceAnalysisModel(withID: self.selectedModel).id
                    : self.selectedModel

                // Realtime speech turns are audio-first. They do not currently
                // carry OpenClicky's screenshot payload into the response model,
                // so visual requests must continue through the screenshot-aware
                // voice path below. The playback engine can still be Realtime.
                if isRealtimeResponseModel && !hasVisualContext {
                    let realtimeStartedAt = Date()
                    var didMarkRealtimeAudioStarted = false
                    let realtimeText = try await self.openAIRealtimeSpeechClient.speakResponse(
                        systemPrompt: currentRealtimeVoiceSystemPrompt(),
                        conversationHistory: historyForAPI,
                        userPrompt: userPromptForClaude,
                        onTextChunk: { accumulatedText in
                            let trimmed = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            self.latestVoiceResponseCard = ClickyResponseCard(
                                source: .voice,
                                rawText: trimmed,
                                contextTitle: transcript
                            )
                            self.updateVoiceResponseCaption(trimmed)
                        },
                        onPlaybackStarted: {
                            guard !didMarkRealtimeAudioStarted else { return }
                            didMarkRealtimeAudioStarted = true
                            self.voiceState = .responding
                            self.markRequestStageCompleted(
                                route: "voice.response",
                                stage: "tts_audio_started",
                                stageStartedAt: realtimeStartedAt,
                                timing: timing,
                                extra: [
                                    "executor": "realtime_voice",
                                    "executionMethod": "OpenAIRealtimeSpeechClient.speakResponse",
                                    "controller": "OpenAIRealtimeSpeechClient",
                                    "speechModel": self.selectedModel,
                                    "speechVoice": self.openAIRealtimeSpeechClient.voiceID
                                ]
                            )
                        }
                    )
                    let spokenText = realtimeText.isEmpty ? "Done." : realtimeText
                    self.markRequestStageCompleted(
                        route: "voice.response",
                        stage: "model_response",
                        stageStartedAt: realtimeStartedAt,
                        timing: timing,
                        extra: {
                            var fields = self.voiceResponseExecutionFields()
                            fields["responseLength"] = spokenText.count
                            fields["imageCount"] = labeledImages.count
                            fields["realtimeResponseModelOverride"] = true
                            return fields
                        }()
                    )

                    self.rememberVoiceExchange(
                        userTranscript: transcript,
                        assistantResponse: spokenText,
                        reason: "realtime_response"
                    )
                    ClickyAnalytics.trackAIResponseReceived(response: spokenText)
                    self.latestVoiceResponseCard = ClickyResponseCard(
                        source: .voice,
                        rawText: realtimeText,
                        contextTitle: transcript
                    )
                    self.updateVoiceResponseCaption(spokenText)
                    self.scheduleWidgetSnapshotPublish()
                    self.pendingAgentOfferInstruction = nil
                    self.pendingAgentOfferAt = nil
                    await completeRequest(extra: [
                        "audioPlaybackState": "finished",
                        "realtimeResponseModelOverride": true
                    ])
                    return
                }

                // Only use a pre-response filler when it is buying real
                // latency cover. For text-only Haiku turns the logs show
                // first audio is already ~1s away, and prepended phrases
                // sound unnatural on short replies ("one moment. sounds
                // good..."). Screen/visual turns still benefit from a
                // neutral filler while capture + vision processing happens.
                let shouldUseFiller = shouldSpeak && Self.shouldUsePreResponseFiller(
                    transcript: transcript,
                    screenContextNeeded: hasVisualContext,
                    modelProvider: KlickModelCatalog.voiceResponseModel(withID: visualAnalysisModelID).provider,
                    ttsProvider: self.effectiveTTSProvider
                )
                let chosenFiller = shouldUseFiller
                    ? FillerPhraseLibrary.shared.contextualFiller(
                        for: transcript,
                        screenContextNeeded: hasVisualContext
                    )
                    : nil
                let voiceSystemPrompt: String = {
                    let base = currentVoiceResponseSystemPrompt()
                    guard let chosenFiller else { return base }
                    return base + """


                    OPENER ALREADY SPOKEN:
                    The user has already heard you say: "\(chosenFiller.phrase)" — that audio plays the instant they release the push-to-talk key, before you have produced a single token. Your reply will be appended directly after it, so write a NATURAL CONTINUATION:
                    - Do NOT repeat or paraphrase the opener (no "one moment", "give me a second", "let me check", "take a look", "that makes sense", "working on it", "checking now", "okay", "alright", "got it", "let's see").
                    - Start with the substance, not a greeting. The first words you generate should be the next words the user hears after the opener.
                    """
                }()

                let modelStartedAt = Date()
                var modelResponseFields = self.voiceResponseExecutionFields(
                    effectiveModelID: visualAnalysisModelID == self.selectedModel ? nil : visualAnalysisModelID
                )
                if visualAnalysisModelID != self.selectedModel {
                    modelResponseFields["visualAnalysisModel"] = self.resolvedVoiceResponseModelID(for: visualAnalysisModelID)
                    modelResponseFields["realtimeVisualPathOverride"] = true
                }
                let ttsStartedAt = Date()
                var didMarkAudioStarted = false

                let useSystemVoiceTTS = self.shouldUseSystemVoiceTTS
                let useLocalMLXAudioTTS = self.shouldUseLocalMLXAudioTTS
                let markAudioStarted: @MainActor () -> Void = {
                    guard !didMarkAudioStarted else { return }
                    didMarkAudioStarted = true
                    self.voiceState = .responding
                    self.markRequestStageCompleted(
                        route: "voice.response",
                        stage: "tts_audio_started",
                        stageStartedAt: ttsStartedAt,
                        timing: timing,
                        extra: [
                            "executor": "tts",
                            "executionMethod": self.activeTTSExecutionMethodBeginStreaming,
                            "controller": self.activeTTSControllerName,
                            "preResponseFillerUsed": chosenFiller != nil,
                            "preResponseFillerPhrase": chosenFiller?.phrase ?? "",
                            "preResponseFillerDelayMs": chosenFiller == nil
                                ? 0
                                : StreamingTTSSession.preResponseFillerDelayMilliseconds
                        ]
                    )
                }

                // Open a sentence-pipelined TTS session BEFORE the LLM
                // call starts (unless speech is suppressed or using local mlx-audio WAV playback or system voice).
                let streamingTTSSession: StreamingTTSSession? = (!shouldSpeak || useSystemVoiceTTS || useLocalMLXAudioTTS)
                    ? nil
                    : self.voiceTTSClient.beginStreamingResponse(onPlaybackStarted: markAudioStarted)

                // Schedule the pre-baked filler after a short natural
                // thinking beat. The first LLM sentence enqueues behind
                // it via the chain ordering, so the user hears the filler
                // at roughly 300-500ms, then the substantive continuation.
                // The system prompt was already augmented above with the
                // exact text of this filler so Haiku's reply continues
                // from it instead of restarting.
                if let chosenFiller {
                    streamingTTSSession?.enqueuePrebakedSamples(chosenFiller.samples)
                }

                // Track the cumulative spoken text we've already pushed
                // into the TTS pipeline. We only emit a delta when the
                // newly-parsed safe-spoken text strictly extends what
                // we've emitted — never re-emit, never speak retracted
                // text (e.g. when a `[POINT:...]` tag completes mid-
                // stream and the parser strips it).
                var emittedSpokenSoFar = ""
                // Throttle the response-card publish so we don't re-render
                // SwiftUI on every LLM token (which can be 10+ per second).
                // Each publish hits the main actor, contending with the
                // cursor-tracking timer and audio scheduler. 100ms cadence
                // is plenty for visible "live caption" feedback.
                var lastCardPublishedAt: Date = .distantPast
                let cardPublishInterval: TimeInterval = 0.1
                // Build the assistant prefill so Haiku's reply continues
                // from the spoken filler at the autoregressive level
                // (Anthropic-only; OpenAI/Codex paths fall back to the
                // system-prompt directive). We keep the prefill trimmed
                // for Anthropic's assistant-prefix rules, then rejoin it
                // with the continuation when building local display text.
                //
                // The streamed `accumulatedText` we get back from the
                // Claude API path is ONLY the continuation; the prefill
                // is not echoed. That matches our pipeline exactly: the
                // filler is already playing from the pre-baked PCM, so
                // we only want to push the continuation through the
                // sentence-streaming TTS. The prefill text is folded
                // back into `fullResponseText` AFTER streaming so logs
                // and conversation history record the complete utterance.
                let assistantPrefillText: String? = chosenFiller.map {
                    $0.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let continuationText = try await analyzeVoiceResponse(
                    images: labeledImages,
                    modelID: visualAnalysisModelID,
                    systemPrompt: voiceSystemPrompt,
                    conversationHistory: historyForAPI,
                    userPrompt: userPromptForClaude,
                    assistantPrefill: assistantPrefillText,
                    onTextChunk: { accumulatedText in
                        let parsed = Self.parsePointingCoordinates(from: accumulatedText)
                        let trimmedDisplay = Self.stripTrailingVisualGuidanceTagFragment(parsed.displayText)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedDisplay.isEmpty {
                            let now = Date()
                            if now.timeIntervalSince(lastCardPublishedAt) >= cardPublishInterval {
                                lastCardPublishedAt = now
                                // Prepend the filler text so the card
                                // matches what the user actually hears
                                // (cached filler PCM plays before the
                                // continuation).
                                let displayed: String
                                if let prefill = assistantPrefillText {
                                    displayed = Self.combinedVoiceResponseText(
                                        prefill: prefill,
                                        continuation: trimmedDisplay
                                    )
                                } else {
                                    displayed = trimmedDisplay
                                }
                                self.latestVoiceResponseCard = ClickyResponseCard(
                                    source: .voice,
                                    rawText: displayed,
                                    contextTitle: transcript
                                )
                                self.updateVoiceResponseCaption(displayed)
                            }
                        }

                        // Strip a trailing partial visual-guidance tag or
                        // streaming code fragment so we never push "[POI",
                        // "[RECT", "[SCRIBBLE", or partial backticks into TTS.
                        let safeSpoken = Self.stripTrailingStreamingCodeFragment(
                            Self.stripTrailingVisualGuidanceTagFragment(parsed.spokenText)
                        )

                        if let next = Self.streamingSpokenDelta(
                            safeSpoken: safeSpoken,
                            emittedSoFar: emittedSpokenSoFar
                        ) {
                            emittedSpokenSoFar = next.nextEmitted
                            streamingTTSSession?.appendText(next.delta)
                        }
                    }
                )
                // Reassemble the full utterance: filler text (already
                // spoken from cached PCM) + Claude's continuation.
                // Used for [POINT:...] parsing, conversation history,
                // and logging. Without this, the next turn's history
                // would be missing the opener and Claude would drift.
                let fullResponseText: String = {
                    if let prefill = assistantPrefillText, !prefill.isEmpty {
                        return Self.combinedVoiceResponseText(
                            prefill: prefill,
                            continuation: continuationText
                        )
                    }
                    return continuationText
                }()
                self.markRequestStageCompleted(
                    route: "voice.response",
                    stage: "model_response",
                    stageStartedAt: modelStartedAt,
                    timing: timing,
                    extra: {
                        modelResponseFields["responseLength"] = fullResponseText.count
                        modelResponseFields["imageCount"] = labeledImages.count
                        modelResponseFields["assistantPrefillUsed"] = assistantPrefillText != nil
                        modelResponseFields["preResponseFillerUsed"] = chosenFiller != nil
                        modelResponseFields["preResponseFillerPhrase"] = chosenFiller?.phrase ?? ""
                        modelResponseFields["preResponseFillerDelayMs"] = chosenFiller == nil
                            ? 0
                            : StreamingTTSSession.preResponseFillerDelayMilliseconds
                        return modelResponseFields
                    }()
                )

                guard !Task.isCancelled else {
                    await completeRequest(status: "cancelled", extra: ["cancelledAt": "after_model_response"])
                    return
                }

                // Parse the visual guidance tag from Claude's response.
                let parseResult = Self.parsePointingCoordinates(from: fullResponseText)
                let displayText = parseResult.displayText
                let spokenText = parseResult.spokenText

                if self.autoEscalateVoiceResponseToAgentIfNeeded(
                    responseText: displayText,
                    transcript: transcript,
                    source: "voice_response"
                ) {
                    streamingTTSSession?.cancel()
                    await completeRequest(
                        status: "cancelled",
                        extra: [
                            "cancelledAt": "auto_escalated_to_agent",
                            "autoEscalatedToAgent": true
                        ]
                    )
                    return
                }

                // Save this exchange to conversation history (with the point tag
                // stripped so it doesn't confuse future context, keeping code/commands)
                self.rememberVoiceExchange(
                    userTranscript: transcript,
                    assistantResponse: displayText,
                    reason: "voice_response"
                )

                print("🧠 Conversation history: \(self.conversationHistory.count) active exchanges")

                ClickyAnalytics.trackAIResponseReceived(response: displayText)
                self.latestVoiceResponseCard = ClickyResponseCard(
                    source: .voice,
                    rawText: displayText,
                    contextTitle: transcript
                )
                // Unconditional: a caption that depends on a streaming update having
                // happened can stay empty, which the user reads as "no answer".
                self.updateVoiceResponseCaption(spokenText, force: true)
                let didApplyPoint = self.applyPointingResult(parseResult, screenCaptures: screenCaptures, source: "voice_response")
                let pointClickOutcome: VoiceResponsePointClickOutcome
                if didApplyPoint,
                   !Task.isCancelled,
                   let pointedPoint = self.detectedElementScreenLocation {
                    pointClickOutcome = await self.executeVoiceResponsePointClickIfNeeded(
                        parseResult: parseResult,
                        pointedPoint: pointedPoint,
                        transcript: transcript,
                        assistantResponse: displayText,
                        source: "voice_response",
                        timing: timing
                    )
                } else {
                    pointClickOutcome = .notAttempted
                }
                self.scheduleWidgetSnapshotPublish()

                // If Haiku just offered to spin up an agent, remember
                // the user's transcript as the candidate task so a
                // confirmation on the next turn ("yes", "okay then")
                // can actually spawn an agent. Otherwise clear any
                // stale offer so a much-later "yes" doesn't suddenly
                // launch unrelated work.
                if Self.responseOffersAgentSpawn(displayText) {
                    self.pendingAgentOfferInstruction = transcript
                    self.pendingAgentOfferAt = Date()
                } else {
                    self.pendingAgentOfferInstruction = nil
                    self.pendingAgentOfferAt = nil
                }

                // The streaming TTS session has already been speaking
                // sentences as the LLM generated them. We just need to
                // flush whatever's left in the pending buffer (e.g. a
                // tail with no sentence terminator) and wait for the
                // last sentence to finish playing before marking the
                // request done.
                if !shouldSpeak {
                    streamingTTSSession?.cancel()
                    self.voiceState = .idle
                } else if !spokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // Sync the session's view of "what was spoken" to the
                    // final parsed text. If the parser stripped a POINT
                    // tag at the end, our streaming-time emit may have
                    // stopped a few characters short — push the remainder
                    // here so finish() flushes the full sentence.
                    //
                    // `emittedSpokenSoFar` only contains the LLM
                    // continuation (the filler is enqueued separately
                    // as pre-baked PCM and never goes through
                    // streamingTTSSession.appendText), so we compare
                    // against the continuation portion of spokenText —
                    // i.e. spokenText with the prefill prefix stripped.
                    let continuationSpoken: String
                    if assistantPrefillText != nil {
                        continuationSpoken = Self.parsePointingCoordinates(from: continuationText).spokenText
                    } else {
                        continuationSpoken = spokenText
                    }
                    if let next = Self.streamingSpokenDelta(
                        safeSpoken: continuationSpoken,
                        emittedSoFar: emittedSpokenSoFar
                    ) {
                        emittedSpokenSoFar = next.nextEmitted
                        streamingTTSSession?.appendText(next.delta)
                    }

                    let ttsExecutionMethod: String = {
                        if useLocalMLXAudioTTS { return "LocalMLXAudioTTSClient.speakText" }
                        if useSystemVoiceTTS { return "AVSpeechSynthesizer.speak" }
                        return "StreamingTTSSession.finish"
                    }()
                    do {
                        if useLocalMLXAudioTTS {
                            try await self.localMLXAudioTTSClient.speakText(
                                spokenText,
                                waitUntilFinished: true,
                                onPlaybackStarted: markAudioStarted
                            )
                        } else if useSystemVoiceTTS {
                            try await self.speakWithSystemVoice(spokenText, onPlaybackStarted: markAudioStarted)
                        } else if let streamingTTSSession {
                            try await streamingTTSSession.finish()
                        }
                        guard !Task.isCancelled else {
                            await completeRequest(
                                status: "cancelled",
                                extra: [
                                    "cancelledAt": "after_tts_finish",
                                    "spokenTextLength": spokenText.count,
                                    "pointed": parseResult.coordinate != nil,
                                    "audioPlaybackState": Self.voiceResponseCompletionAudioPlaybackState(
                                        spokenText: spokenText,
                                        playbackFinished: false
                                    )
                                ]
                            )
                            return
                        }
                        self.markRequestStageCompleted(
                            route: "voice.response",
                            stage: "tts_playback_finished",
                            stageStartedAt: ttsStartedAt,
                            timing: timing,
                            extra: [
                                "executor": "tts",
                                "executionMethod": ttsExecutionMethod,
                                "controller": self.activeTTSControllerName,
                                "spokenTextLength": spokenText.count
                            ]
                        )
                    } catch {
                        guard !Self.isExpectedCancellation(error) else {
                            await completeRequest(
                                status: "cancelled",
                                extra: [
                                    "cancelledAt": "tts",
                                    "spokenTextLength": spokenText.count,
                                    "pointed": parseResult.coordinate != nil,
                                    "audioPlaybackState": Self.voiceResponseCompletionAudioPlaybackState(
                                        spokenText: spokenText,
                                        playbackFinished: false
                                    )
                                ]
                            )
                            return
                        }
                        ClickyAnalytics.trackTTSError(error: error.localizedDescription)
                        print("⚠️ TTS playback error (\(self.activeTTSControllerName)): \(error)")
                        speakResponseFailureFallback(error)
                        self.markRequestStageCompleted(
                            route: "voice.response",
                            stage: didMarkAudioStarted ? "tts_playback_finished" : "tts_audio_started",
                            stageStartedAt: ttsStartedAt,
                            timing: timing,
                            status: "failed",
                            extra: [
                                "executor": "tts",
                                "executionMethod": ttsExecutionMethod,
                                "controller": self.activeTTSControllerName,
                                "error": error.localizedDescription
                            ]
                        )
                    }
                } else {
                    // No spoken text — discard the streaming session so
                    // its engine tears down cleanly.
                    streamingTTSSession?.cancel()
                }
                var completionFields = self.voiceResponseExecutionFields(
                    effectiveModelID: visualAnalysisModelID == self.selectedModel ? nil : visualAnalysisModelID
                )
                completionFields["spokenTextLength"] = spokenText.count
                completionFields["pointed"] = parseResult.coordinate != nil
                self.mergeVoiceResponsePointClickCompletionFields(
                    from: pointClickOutcome,
                    into: &completionFields
                )
                let audioPlaybackState = shouldSpeak
                    ? Self.voiceResponseCompletionAudioPlaybackState(
                        spokenText: spokenText,
                        playbackFinished: true,
                        audioStarted: didMarkAudioStarted
                    )
                    : "suppressed"
                completionFields["audioPlaybackState"] = audioPlaybackState
                if audioPlaybackState == "never_started" {
                    KlickMessageLogStore.shared.append(
                        lane: "voice",
                        direction: "internal",
                        event: "voice.response.audio_never_started",
                        fields: [
                            "transcript": transcript,
                            "spokenTextLength": spokenText.count,
                            "controller": self.activeTTSControllerName,
                            "requestID": timing?.requestID ?? "none"
                        ]
                    )
                    self.latestVoiceResponseCard = ClickyResponseCard(
                        source: .voice,
                        rawText: displayText,
                        contextTitle: transcript
                    )
                }
                // Unconditional: a caption that depends on a streaming update having
                // happened can stay empty, which the user reads as "no answer".
                // The caption is set once here and stays; no delayed re-assert.
                self.updateVoiceResponseCaption(spokenText, force: true)
                await completeRequest(extra: completionFields)
            } catch is CancellationError {
                // User spoke again — response was interrupted
                await completeRequest(status: "cancelled", extra: ["cancelledAt": "task"])
            } catch where Self.isExpectedCancellation(error) {
                // User spoke again — URLSession/AVFoundation surfaced cancellation as NSError.
                await completeRequest(status: "cancelled", extra: ["cancelledAt": "task"])
            } catch {
                ClickyAnalytics.trackResponseError(error: error.localizedDescription)
                print("⚠️ Companion response error: \(error)")
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "incoming",
                    event: "voice.response_error",
                    fields: [
                        "transcript": transcript,
                        "model": self.resolvedVoiceResponseModelID(for: self.selectedModel),
                        "url": OpenAIEndpointResolver.effectiveBaseURL().absoluteString,
                        "error": error.localizedDescription
                    ]
                )
                speakResponseFailureFallback(error)
                let visibleFailure = "Error: \(error.localizedDescription)"
                self.latestVoiceResponseCard = ClickyResponseCard(
                    source: .voice,
                    rawText: visibleFailure,
                    contextTitle: transcript
                )
                self.updateVoiceResponseCaption(visibleFailure, force: true, alwaysShow: true)
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.response.failure_shown",
                    fields: ["textLength": visibleFailure.count]
                )
                await completeRequest(
                    status: "failed",
                    extra: [
                        "error": error.localizedDescription
                    ]
                )
                let hadDetectedElement = self.detectedElementScreenLocation != nil
                self.voiceState = .idle
                if hadDetectedElement {
                    self.clearDetectedElementLocation()
                }
                if self.isClickyCursorEnabled {
                    self.showCursorOverlayIfAvailable()
                }
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.response.state_reset",
                    fields: [
                        "error": error.localizedDescription,
                        "voiceState": "idle",
                        "isOverlayVisible": self.isOverlayVisible,
                        "isClickyCursorEnabled": self.isClickyCursorEnabled,
                        "hadDetectedElement": hadDetectedElement,
                        "requestID": timing?.requestID ?? "none"
                    ]
                )
            }

            if !Task.isCancelled {
                self.lastVoiceInteractionCompletedAt = Date()
                self.voiceState = .idle
                scheduleTransientHideIfNeeded()
            }
        }
    }

    @discardableResult
    func applyPointingResult(
        _ parseResult: PointingParseResult,
        screenCaptures: [CompanionScreenCapture],
        source: String
    ) -> Bool {
        guard let coordinate = parseResult.coordinate else {
            if let elementRef = parseResult.elementRef {
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.response.point_ref_unresolved",
                    fields: [
                        "source": source,
                        "label": parseResult.elementLabel ?? "",
                        "ref": elementRef
                    ]
                )
            }
            return false
        }

        // Resolution order:
        //   1. If Claude returned a screenNumber tag, trust it — that's a
        //      deliberate signal about which screen the element lives on.
        //   2. Otherwise, fall back to the cursor's live current screen
        //      (re-read so we don't use a stale `isCursorScreen` flag from
        //      capture time).
        //   3. Last resort: the captured `isCursorScreen` flag.
        let resolvedCapture: CompanionScreenCapture?
        if let screenNumber = parseResult.screenNumber,
           screenNumber >= 1,
           screenNumber <= screenCaptures.count {
            resolvedCapture = screenCaptures[screenNumber - 1]
        } else {
            let liveMouseLocation = NSEvent.mouseLocation
            resolvedCapture = screenCaptures.first { $0.displayFrame.contains(liveMouseLocation) }
                ?? screenCaptures.first(where: { $0.isCursorScreen })
                ?? screenCaptures.first
        }

        guard let capture = resolvedCapture else {
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "voice.response.point_without_capture",
                fields: [
                    "source": source,
                    "label": parseResult.elementLabel ?? "",
                    "x": Int(coordinate.x),
                    "y": Int(coordinate.y)
                ]
            )
            return false
        }

        let globalLocation = globalPoint(fromScreenshotPoint: coordinate, in: capture)
        detectedElementDisplayFrame = capture.displayFrame
        detectedElementBubbleText = Self.pointingBubbleText(for: parseResult.elementLabel)
        detectedElementScreenLocation = globalLocation
        Self.moveSystemPointer(to: globalLocation)
        rememberPointedElement(
            at: globalLocation,
            displayFrame: capture.displayFrame,
            label: parseResult.elementLabel
        )
        ClickyAnalytics.trackElementPointed(elementLabel: parseResult.elementLabel)
        showCursorOverlayIfAvailable()
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.response.point_applied",
            fields: [
                "source": source,
                "label": parseResult.elementLabel ?? "",
                "screenNumber": parseResult.screenNumber ?? 0,
                "x": Int(globalLocation.x),
                "y": Int(globalLocation.y)
            ]
        )
        return true
    }

    struct VoiceResponsePointClickOutcome {
        let attempted: Bool
        let succeeded: Bool
        let reason: String?
        let point: CGPoint?
        let label: String?
        let targetAppName: String?
        let targetWindowTitle: String?
        let executionMethod: String?
        let error: String?

        static let notAttempted = VoiceResponsePointClickOutcome(
            attempted: false,
            succeeded: false,
            reason: nil,
            point: nil,
            label: nil,
            targetAppName: nil,
            targetWindowTitle: nil,
            executionMethod: nil,
            error: nil
        )
    }

    /// Returns a reason string when a voice turn with a resolved `[POINT:...]`
    /// represents an actionable click request (tolerant of STT errors), or `nil`
    /// for pure questions / informational answers.
    static func voiceResponseClickIntentReason(
        transcript: String,
        assistantResponse: String
    ) -> String? {
        let normalizedTranscript = transcript
            .precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?\"'„“‚‘()[]"))

        guard !normalizedTranscript.isEmpty else { return nil }

        // Pure location / explanation questions must only point, never click.
        let questionPrefixes = [
            "wo ist", "wo sind", "wo finde", "wo befindet", "wo liegt",
            "was ist", "was sind", "was macht", "was machen", "was tut", "was bedeutet", "was passiert",
            "wie heisst", "wie funktioniert", "wie kann ich", "wie mache ich",
            "warum ", "wieso ", "weshalb ",
            "welcher ", "welche ", "welches ",
            "zeig mir", "zeige mir", "kannst du mir zeigen", "konntest du mir zeigen",
            "where is", "where are", "where's", "wheres",
            "what is", "what are", "what's", "whats", "what does", "what do", "what happens",
            "how does", "how do", "how can i", "how to ",
            "why ", "which ",
            "show me", "point to", "point at", "can you show me", "could you show me",
            "где ", "что такое", "что делает", "покажи",
            "де ", "що робить", "що таке"
        ]
        if questionPrefixes.contains(where: { normalizedTranscript.hasPrefix($0) }) {
            return nil
        }

        let transcriptClickPatterns = [
            // German verb forms ("klicke", "klickt", "klickst", "klicken") — avoids matching app wake word "Klick".
            #"(?:^|\s)klick(?:e|t|st|en)\b"#,
            // Bare "klick" only when followed by an action target/preposition, never "Klick, ..." wake word.
            #"(?:^|\s)klick\s+(?:auf|an|drauf|darauf|da\s+drauf|in|im|den|die|das|dem|der|bitte|mal)\b"#,
            // German infinitive at end: "X anklicken", "Reiter/Tab X anklicken".
            #"(?:^|\s)anklicken\b"#,
            // German "drücke auf X", "drück drauf", "Reiter/Tab/Button X drücken".
            #"(?:^|\s)druck(?:e|t|st)?\s+(?:bitte\s+|mal\s+|da\s+)?(?:auf|an|drauf|darauf)\b"#,
            #"(?:^|\s)(?:reiter|tab|button|knopf|schaltflache)\s+.+\s+drucken\b"#,
            // German "tippe auf X", "X antippen".
            #"(?:^|\s)tipp(?:e|t|st)?\s+(?:bitte\s+|mal\s+|da\s+)?(?:auf|an|drauf|darauf)\b"#,
            #"(?:^|\s)antippen\b"#,
            // English "click X", "click on X", "tap X", "tap on X" (including STT past-tense slips).
            #"(?:^|\s)(?:click|clicked|tap|tapped)\s+(?:on\s+)?\S+"#
        ]
        let transcriptRange = NSRange(normalizedTranscript.startIndex..<normalizedTranscript.endIndex, in: normalizedTranscript)
        for pattern in transcriptClickPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               regex.firstMatch(in: normalizedTranscript, range: transcriptRange) != nil {
                return "transcript_click_intent"
            }
        }

        let normalizedResponse = assistantResponse
            .precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalizedResponse.isEmpty else { return nil }

        let assistantConfirmationPattern =
            #"^(?:(?:klar|alles klar|gerne|ja|jawohl|ok|okay|gut|verstanden|mach ich|mache ich|naturlich|sicher|sure|yes|yeah|alright|all right|got it|of course|certainly|no problem)[\s,!.:\-]+)*(?:ich\s+(?:klicke|drucke|tippe)\b|i['’]ll\s+(?:click|tap)\b|i\s+will\s+(?:click|tap)\b|i['’]m\s+(?:clicking|tapping)\b|i\s+am\s+(?:clicking|tapping)\b|(?:clicking|tapping)\s+)"#
        let responseRange = NSRange(normalizedResponse.startIndex..<normalizedResponse.endIndex, in: normalizedResponse)
        if let regex = try? NSRegularExpression(pattern: assistantConfirmationPattern),
           regex.firstMatch(in: normalizedResponse, range: responseRange) != nil {
            return "assistant_click_confirmation"
        }

        return nil
    }

    func executeVoiceResponsePointClickIfNeeded(
        parseResult: PointingParseResult,
        pointedPoint: CGPoint,
        transcript: String,
        assistantResponse: String,
        source: String,
        timing: KlickRequestTiming?
    ) async -> VoiceResponsePointClickOutcome {
        if let requestID = timing?.requestID,
           requestID == lastDirectComputerUseHandledRequestID {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "voice.response.point_click_skipped_duplicate",
                fields: [
                    "source": source,
                    "requestID": requestID,
                    "x": Int(pointedPoint.x),
                    "y": Int(pointedPoint.y),
                    "label": parseResult.elementLabel ?? ""
                ]
            )
            return .notAttempted
        }

        guard let intentReason = Self.voiceResponseClickIntentReason(
            transcript: transcript,
            assistantResponse: assistantResponse
        ) else {
            return .notAttempted
        }

        // Return focus to the previously active target app (or keep Klick's own
        // window when Klick is the intended target via frontmostTargetWindow).
        let previousFrontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        KlickInputFocusReturn.restorePreviousAppIfNeeded()
        let targetWindow = KlickComputerUseWindowEnumerator.frontmostTargetWindow()
        if let targetWindow,
           let targetApp = NSRunningApplication(processIdentifier: targetWindow.pid),
           targetApp.processIdentifier != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            targetApp.activate(options: [.activateIgnoringOtherApps])
        }
        let activePIDAfterRestore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let didSwitchFocus = previousFrontmostPID != activePIDAfterRestore
            || (targetWindow != nil && previousFrontmostPID != targetWindow?.pid)
        if didSwitchFocus {
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        guard !Task.isCancelled else {
            return .notAttempted
        }

        let targetAppName = targetWindow?.owner ?? KlickInputFocusReturn.contextApp.name
        let targetWindowTitle = targetWindow?.name
        let executionMethod = "OpenClickyNativeComputerUseController.click"

        do {
            try nativeComputerUseController.click(at: pointedPoint)
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "voice.response.point_click",
                fields: [
                    "source": source,
                    "executor": "native_cua",
                    "executionMethod": executionMethod,
                    "controller": "OpenClickyNativeComputerUseController",
                    "intentReason": intentReason,
                    "outcome": "clicked",
                    "label": parseResult.elementLabel ?? "",
                    "targetApp": targetAppName ?? "",
                    "targetWindow": targetWindowTitle ?? "",
                    "x": Int(pointedPoint.x),
                    "y": Int(pointedPoint.y),
                    "requestID": timing?.requestID ?? "none"
                ]
            )
            return VoiceResponsePointClickOutcome(
                attempted: true,
                succeeded: true,
                reason: intentReason,
                point: pointedPoint,
                label: parseResult.elementLabel,
                targetAppName: targetAppName,
                targetWindowTitle: targetWindowTitle,
                executionMethod: executionMethod,
                error: nil
            )
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "voice.response.point_click",
                fields: [
                    "source": source,
                    "executor": "native_cua",
                    "executionMethod": executionMethod,
                    "controller": "OpenClickyNativeComputerUseController",
                    "intentReason": intentReason,
                    "outcome": "failed",
                    "label": parseResult.elementLabel ?? "",
                    "targetApp": targetAppName ?? "",
                    "targetWindow": targetWindowTitle ?? "",
                    "x": Int(pointedPoint.x),
                    "y": Int(pointedPoint.y),
                    "error": error.localizedDescription,
                    "requestID": timing?.requestID ?? "none"
                ]
            )
            return VoiceResponsePointClickOutcome(
                attempted: true,
                succeeded: false,
                reason: intentReason,
                point: pointedPoint,
                label: parseResult.elementLabel,
                targetAppName: targetAppName,
                targetWindowTitle: targetWindowTitle,
                executionMethod: executionMethod,
                error: error.localizedDescription
            )
        }
    }

    func mergeVoiceResponsePointClickCompletionFields(
        from outcome: VoiceResponsePointClickOutcome,
        into fields: inout [String: Any]
    ) {
        guard outcome.attempted else { return }
        fields["executor"] = "voice_response+native_cua"
        fields["clickExecuted"] = outcome.succeeded
        fields["clickOutcome"] = outcome.succeeded ? "clicked" : "failed"
        fields["clickIntentReason"] = outcome.reason ?? ""
        if let executionMethod = outcome.executionMethod {
            fields["clickExecutionMethod"] = executionMethod
        }
        if let point = outcome.point {
            fields["clickX"] = Int(point.x)
            fields["clickY"] = Int(point.y)
        }
        if let targetAppName = outcome.targetAppName, !targetAppName.isEmpty {
            fields["clickTargetApp"] = targetAppName
        }
        if let error = outcome.error {
            fields["clickError"] = error
        }
    }

    func globalPoint(
        fromScreenshotPoint point: CGPoint,
        in capture: CompanionScreenCapture,
        applyingCalibration: Bool = true
    ) -> CGPoint {
        ScreenContextCoordinator.globalPoint(
            fromScreenshotPoint: point,
            in: capture,
            applyingCalibration: applyingCalibration
        )
    }

    private func globalRect(
        fromScreenshotRect rect: CGRect,
        in capture: CompanionScreenCapture,
        applyingCalibration: Bool = true
    ) -> CGRect {
        ScreenContextCoordinator.globalRect(
            fromScreenshotRect: rect,
            in: capture,
            applyingCalibration: applyingCalibration
        )
    }

    func analyzeVisualWorkspace(
        images: [(data: Data, label: String)],
        userPrompt: String,
        source: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void
    ) async throws -> String {
        let modelID = KlickModelCatalog.voiceAnalysisModel(withID: selectedModel).id
        let resolvedModelID = resolvedVoiceResponseModelID(for: modelID)

        KlickMessageLogStore.shared.append(
            lane: "visual",
            direction: "outgoing",
            event: "visual.workspace.request",
            fields: [
                "source": source,
                "model": resolvedModelID,
                "imageCount": images.count,
                "promptLength": userPrompt.count
            ]
        )

        let systemPrompt = """
        You are Klick's Visual Intelligence workspace. Analyze attached camera and screen images carefully and answer the user's prompt.

        Capabilities to apply when relevant:
        - identify objects, products, devices, people-present/not-present, scene, setting, actions, and situations.
        - scan and transcribe visible text, labels, prices, dates, codes, warnings, UI text, document snippets, and important information.
        - infer useful lookup/search terms for visible objects, logos, documents, books, products, or places. Do not claim live web browsing unless a separate Agent Mode task actually performed it.
        - call out uncertainty, ambiguous visual evidence, and what detail would verify an identification.

        Output style:
        - always answer in the language the user just used — german input gets a german answer, russian gets russian, ukrainian gets ukrainian, english gets english. never answer in english when the user wrote or spoke another language.
        - the user only reads or hears your words, never coordinates. never write pixel positions, screen points, x/y pairs or numbers like "49,84" in an answer, and never describe where something is by a coordinate. the user does not know and does not understand coordinates. name the element and say where it sits in words, for example "the small icon at the left end of the chat header" or "the sidebar toggle next to the window title".
        - concise markdown is allowed.
        - no [POINT] tags, no hidden routing syntax, no spoken-TTS constraints.
        - prioritize details that help the user act now.
        """

        return try await analyzeVoiceResponse(
            images: images,
            modelID: modelID,
            systemPrompt: systemPrompt,
            conversationHistory: [],
            userPrompt: userPrompt,
            assistantPrefill: nil,
            onTextChunk: onTextChunk
        )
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
        try await voiceRouter.analyzeVoiceResponse(
            images: images,
            modelID: modelID,
            systemPrompt: systemPrompt,
            conversationHistory: conversationHistory,
            userPrompt: userPrompt,
            assistantPrefill: assistantPrefill,
            onTextChunk: onTextChunk,
            recordContextUsage: recordContextUsage
        )
    }

    /// Fire-and-forget post-turn extraction of durable memory facts from a completed
    /// voice/realtime exchange. Calls `analyzeVoiceResponse` directly so it never
    /// triggers UI/TTS side effects or re-enters `rememberVoiceExchange`.
    func schedulePersistentMemoryExtraction(userText: String, assistantText: String) {
        let trimmedUser = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAssistant = assistantText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedUser.count >= 30, !trimmedAssistant.isEmpty else { return }

        let limits = voicePromptContextLimits()
        let existingMemory = codexHomeManager.persistentMemoryContext(maxCharacters: limits.memoryCharacters)
        let existingMemoryBlock = existingMemory.isEmpty ? "(empty)" : existingMemory

        let extractionSystemPrompt = """
        You extract durable memory facts from one user/assistant exchange.
        Reply with up to 3 lines, each formatted as:
        - <one short standalone durable fact: stable user preference, project fact, convention or decided detail>
        Reply with exactly NONE if nothing qualifies.
        Never include task progress, commands, temporary values, dates, timestamps or conversation summaries.
        If a fact is already in EXISTING MEMORY below, omit it.

        EXISTING MEMORY:
        \(existingMemoryBlock)
        """
        let exchangePrompt = """
        User: \(trimmedUser)
        Assistant: \(trimmedAssistant)
        """

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            guard let rawResult = try? await self.runPersistentMemoryExtractionCall(
                systemPrompt: extractionSystemPrompt,
                userPrompt: exchangePrompt
            ) else {
                return
            }
            let facts = Self.parseExtractedMemoryFacts(from: rawResult)
            guard !facts.isEmpty else { return }

            await MainActor.run {
                var appendedCount = 0
                for fact in facts {
                    if (try? self.codexHomeManager.appendPersistentMemoryFact(fact)) == true {
                        appendedCount += 1
                    }
                }
                if appendedCount > 0 {
                    KlickMessageLogStore.shared.append(
                        lane: "memory",
                        direction: "internal",
                        event: "persistent_memory.auto_fact",
                        fields: ["count": appendedCount]
                    )
                }
            }
        }
    }

    private func runPersistentMemoryExtractionCall(
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        var latestChunk = ""
        let returned = try await analyzeVoiceResponse(
            images: [],
            systemPrompt: systemPrompt,
            conversationHistory: [],
            userPrompt: userPrompt,
            onTextChunk: { chunk in
                latestChunk = chunk
            },
            recordContextUsage: false
        )
        let trimmedReturned = returned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedReturned.isEmpty ? latestChunk : trimmedReturned
    }

    nonisolated static func parseExtractedMemoryFacts(from response: String) -> [String] {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.caseInsensitiveCompare("NONE") != .orderedSame else {
            return []
        }

        var facts: [String] = []
        for rawLine in trimmed.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("- ") else { continue }
            let fact = String(line.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fact.isEmpty, fact.caseInsensitiveCompare("NONE") != .orderedSame else {
                continue
            }
            facts.append(fact)
            if facts.count >= 3 {
                break
            }
        }
        return facts
    }

    private static func shouldUsePreResponseFiller(
        transcript: String,
        screenContextNeeded: Bool,
        modelProvider: KlickModelProvider,
        ttsProvider: KlickTTSProvider
    ) -> Bool {
        let commandText = SpokenText.normalizedSpokenCommandText(transcript)
        let wordCount = commandText.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count

        // Never prepend filler to acknowledgements, corrections, or very
        // short replies. These are exactly the cases where the filler
        // sounds like Clicky is inventing work: "one moment. sounds good."
        if wordCount <= 4 { return false }
        let acknowledgementPhrases: Set<String> = [
            "yes", "yeah", "yep", "no", "nope", "ok", "okay",
            "alright", "all right", "sounds good", "thanks", "thank you",
            "continue", "go on", "stop", "cancel", "nevermind", "never mind"
        ]
        if acknowledgementPhrases.contains(commandText) { return false }

        // Do not put spoken filler in front of direct control commands.
        // Those turns should either execute immediately or produce a
        // concrete handoff/status, not "yeah, that makes sense."
        let directActionPrefixes = [
            "open ", "play ", "pause ", "click ", "press ", "type ",
            "select ", "scroll ", "switch ", "bring ", "move ",
            "close ", "quit ", "launch "
        ]
        if directActionPrefixes.contains(where: commandText.hasPrefix) {
            return false
        }

        // Speech-to-speech Realtime already provides its own immediate
        // audio path; adding cached TTS filler would create a double voice.
        if ttsProvider == .openAIRealtime || ttsProvider == .localEndpoint || ttsProvider == .mainModel || ttsProvider == .cloud {
            return false
        }

        // Deepgram Voice Agent owns the whole voice turn when selected as
        // the response model. If this path is reached for analysis only,
        // keep fillers off to avoid cross-provider audio seams.
        if modelProvider == .deepgram {
            return false
        }

        if screenContextNeeded {
            return true
        }

        // For Cartesia/ElevenLabs/Edge/Deepgram-TTS text turns, use a
        // cached opener only when the user has asked a real multi-word
        // question or investigation. Short acknowledgements stay crisp.
        switch ttsProvider {
        case .cartesia, .elevenLabs, .microsoftEdge, .deepgram:
            return wordCount >= 6
        case .openAIRealtime, .localMLXAudio, .localEndpoint, .mainModel, .cloud, .systemVoice:
            return false
        }
    }

    static func shouldAttachScreenContext(
        to transcript: String,
        recentConversationHistory: [(userPlaceholder: String, assistantResponse: String)] = []
    ) -> Bool {
        ScreenContextCoordinator.shouldAttachScreenContext(
            to: transcript,
            recentConversationHistory: recentConversationHistory
        )
    }

    static func isScreenCalibrationRequest(_ transcript: String) -> Bool {
        ScreenContextCoordinator.isScreenCalibrationRequest(transcript)
    }

    func captureAllScreensForVoiceResponseIfAvailable() async throws -> [CompanionScreenCapture] {
        try await screenContextCoordinator.captureAllScreensForVoiceResponseIfAvailable()
    }

    func startPrewarmedScreenshotCaptureIfPossible() {
        screenContextCoordinator.startPrewarmedScreenshotCaptureIfPossible()
    }

    func analyzeComputerUsePointingResponse(
        image: (data: Data, label: String),
        capture: CompanionScreenCapture,
        systemPrompt: String,
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void
    ) async throws -> String {
        try await voiceRouter.analyzeComputerUsePointingResponse(
            image: image,
            capture: capture,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            onTextChunk: onTextChunk
        )
    }

    static func computerUsePointingResolver(
        selectedVoiceModelID: String,
        selectedComputerUseModelID: String
    ) -> KlickComputerUsePointingResolver {
        VoiceRouter.computerUsePointingResolver(
            selectedVoiceModelID: selectedVoiceModelID,
            selectedComputerUseModelID: selectedComputerUseModelID
        )
    }

    static let nativeClickPointingSystemPrompt = """
    You are Klick's visual click target resolver. The user wants Klick to actually click in the visible app, not merely point or explain.

    Identify the single clickable UI element ONLY when (a) the user asks to show, find, locate, or target it, (b) the user asks about a visible element (where it is, what it does, or which one it is) and that exact element answers the question, or (c) the answer refers to a visible element the user needs to see to follow it. Do not choose unrelated, nearby, generic, decorative, or merely available controls. Return exactly one short phrase followed by one [POINT:x,y:label] tag. Use screenshot pixel coordinates with origin at the top-left. If there is no safe directly relevant matching target, return [POINT:none].

    The user prompt may list accessibility elements with refs (for example r1, r2). Prefer returning [REF:rN:short label] when one of those listed elements directly matches the request, and answer with [POINT:x,y:label] only when no listed ref matches.
    """

    static func pointingBubbleText(for elementLabel: String?) -> String {
        let trimmedLabel = elementLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedLabel.isEmpty else {
            return "right here"
        }
        let cleanedLabel = CompanionManager.removingCoordinateMentions(from: trimmedLabel)
        guard cleanedLabel.contains(where: { $0.isLetter }) else {
            return "right here"
        }
        return "right here: \(cleanedLabel)"
    }

    /// If the cursor is in transient mode (user toggled "Show OpenClicky" off),
    /// waits for TTS playback and any pointing animation to finish, then
    /// fades out the overlay after a 1-second pause. Cancelled automatically
    /// if the user starts another push-to-talk interaction.
    func scheduleTransientHideIfNeeded() {
        guard !isClickyCursorEnabled && isOverlayVisible else { return }

        transientHideTask?.cancel()
        transientHideTask = Task {
            // Wait for TTS audio to finish playing
            while isAnyTTSPlaying {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
            }

            // Wait for pointing animation to finish (location is cleared
            // when the buddy flies back to the cursor)
            while detectedElementScreenLocation != nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
            }

            // Pause 1s after everything finishes, then fade out
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            overlayWindowManager.fadeOutAndHideOverlay()
            isOverlayVisible = false
        }
    }

    /// Logs a response failure but stays SILENT. We never speak with
    /// the macOS system TTS — that introduces a second voice that the
    /// user doesn't recognize. Errors surface through logs and the
    /// response card; the agent simply doesn't speak this turn.
    func speakResponseFailureFallback(_ error: Error) {
        guard !Self.isExpectedCancellation(error) else { return }
        let message = userFacingResponseFailureMessage(for: error)
        print("⚠️ Voice response failure (silent — no system-voice fallback): \(message)")
        var fields: [String: Any] = [
            "error": error.localizedDescription,
            "message": message
        ]
        fields.merge(ttsFailureDiagnosticFields(for: error), uniquingKeysWith: { _, new in new })
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "incoming",
            event: "voice.response_failure_silent",
            fields: fields
        )
        latestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: message,
            contextTitle: lastTranscript ?? ""
        )
    }

    static func isExpectedCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }

        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
            return true
        }

        let description = String(describing: error).lowercased()
        return description == "cancellationerror()" || description.contains("cancelled") || description.contains("canceled")
    }

    private func userFacingResponseFailureMessage(for error: Error) -> String {
        let nsError = error as NSError

        switch nsError.domain {
        case "ClaudeAPI":
            if nsError.code == -1000 {
                return "Anthropic is not configured. Set the Anthropic API key and relaunch."
            }
            return "Claude returned an error. Check the app log for the exact response."
        case "LocalMLXAudioTTS", "LocalMLXAudioSTT":
            return nsError.localizedDescription
        case "ElevenLabsTTS":
            return "Voice playback failed, but the Claude response completed. Check the app log for the TTS error."
        case "DeepgramTTS":
            if nsError.code == Self.deepgramNotConfiguredErrorCode {
                return "Deepgram is not configured. Add a Deepgram API key in Settings."
            }
            return "Deepgram voice playback failed. Check the app log for the TTS error."
        case "CompanionScreenCapture":
            return "Screen capture failed. Grant Screen Recording to this exact app, then quit and reopen."
        default:
            return "Something went wrong. Check the app log for the exact error."
        }
    }

    private func ttsFailureDiagnosticFields(for error: Error) -> [String: Any] {
        let nsError = error as NSError
        var fields: [String: Any] = [
            "ttsProvider": selectedTTSProvider.rawValue
        ]

        if selectedTTSProvider == .deepgram || nsError.domain == "DeepgramTTS" {
            let currentSnapshot = DeepgramTTSConfigurationSnapshot.current()
            fields["deepgramKeyConfigured"] = currentSnapshot.hasAPIKey
            fields["deepgramVoiceID"] = currentSnapshot.voiceID
            fields["deepgramSnapshotMatchesClient"] = (cachedDeepgramTTSSnapshot == currentSnapshot)

            if nsError.domain == "DeepgramTTS", nsError.code == Self.deepgramNotConfiguredErrorCode {
                fields["ttsFailureKind"] = currentSnapshot.hasAPIKey ? "stale_client" : "missing_key"
            } else if nsError.domain == "DeepgramTTS" {
                fields["ttsFailureKind"] = "playback_failure"
            } else {
                fields["ttsFailureKind"] = "unknown"
            }
            return fields
        }

        if nsError.domain == "ElevenLabsTTS" || nsError.domain == "CartesiaTTS" {
            fields["ttsFailureKind"] = "playback_failure"
        }
        return fields
    }
}
