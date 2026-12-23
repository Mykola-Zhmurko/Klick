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
        let timing = activeRequestTiming
        let plannedVoiceAnalysisModelID: String? = {
            let selectedVoiceResponseModel = OpenClickyModelCatalog.voiceResponseModel(withID: selectedModel)
            guard OpenClickyModelCatalog.isSpeechModelID(selectedVoiceResponseModel.id) else {
                return nil
            }
            if shouldBypassOpenAIRealtimeForLocalAudio {
                return OpenClickyModelCatalog.voiceAnalysisModel(withID: selectedVoiceResponseModel.id).id
            }
            guard Self.shouldAttachScreenContext(to: transcript) else {
                return nil
            }
            return OpenClickyModelCatalog.voiceAnalysisModel(withID: selectedVoiceResponseModel.id).id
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
        let completionState = OpenClickyRequestCompletionState()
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
                OpenClickyApplicationUsageLogStore.shared.recordFrontmostApplication(source: "voice_question")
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
                let cameraFrame = await captureCameraFrameForVoiceResponseIfAvailable(transcript: transcript)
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
                        "imageBytes": screenCaptures.reduce(0) { $0 + $1.imageData.count }
                            + (circleHandoff?.imageData.count ?? 0)
                            + (cameraFrame?.data.count ?? 0)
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
                let selectedVoiceResponseModel = OpenClickyModelCatalog.voiceResponseModel(withID: self.selectedModel)
                let bypassOpenAIRealtime = OpenClickyModelCatalog.isSpeechModelID(selectedVoiceResponseModel.id)
                    && (self.shouldBypassOpenAIRealtimeForLocalAudio || !shouldSpeak)
                let isRealtimeResponseModel = OpenClickyModelCatalog.isSpeechModelID(self.selectedModel) && !bypassOpenAIRealtime
                let visualAnalysisModelID = ((isRealtimeResponseModel && hasVisualContext) || bypassOpenAIRealtime)
                    ? OpenClickyModelCatalog.voiceAnalysisModel(withID: self.selectedModel).id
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
                    do {
                        try codexHomeManager.appendPersistentMemoryEvent(
                            userRequest: transcript,
                            agentResponse: spokenText
                        )
                    } catch {
                        print("⚠️ OpenClicky memory update failed: \(error)")
                    }
                    ClickyAnalytics.trackAIResponseReceived(response: spokenText)
                    self.latestVoiceResponseCard = ClickyResponseCard(
                        source: .voice,
                        rawText: spokenText,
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
                    modelProvider: OpenClickyModelCatalog.voiceResponseModel(withID: visualAnalysisModelID).provider,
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

                let useSystemVoiceTTS = self.shouldUseSystemVoiceTTSForCustomEndpoint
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
                        let parsedSpoken = Self.parsePointingCoordinates(from: accumulatedText).spokenText
                        let trimmed = parsedSpoken.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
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
                                        continuation: trimmed
                                    )
                                } else {
                                    displayed = trimmed
                                }
                                self.latestVoiceResponseCard = ClickyResponseCard(
                                    source: .voice,
                                    rawText: displayed,
                                    contextTitle: transcript
                                )
                                self.updateVoiceResponseCaption(displayed)
                            }
                        }

                        // Strip a trailing partial visual-guidance tag so we
                        // never push "[POI", "[RECT", or "[SCRIBBLE" into TTS.
                        let safeSpoken = Self.stripTrailingVisualGuidanceTagFragment(parsedSpoken)

                        guard safeSpoken.hasPrefix(emittedSpokenSoFar),
                              safeSpoken.count > emittedSpokenSoFar.count else {
                            return
                        }
                        let delta = String(safeSpoken.dropFirst(emittedSpokenSoFar.count))
                        emittedSpokenSoFar = safeSpoken
                        streamingTTSSession?.appendText(delta)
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
                let spokenText = parseResult.spokenText

                if self.autoEscalateVoiceResponseToAgentIfNeeded(
                    responseText: spokenText,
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
                // stripped so it doesn't confuse future context)
                self.rememberVoiceExchange(
                    userTranscript: transcript,
                    assistantResponse: spokenText,
                    reason: "voice_response"
                )

                print("🧠 Conversation history: \(self.conversationHistory.count) active exchanges")
                do {
                    try codexHomeManager.appendPersistentMemoryEvent(
                        userRequest: transcript,
                        agentResponse: spokenText
                    )
                } catch {
                    print("⚠️ OpenClicky memory update failed: \(error)")
                }

                ClickyAnalytics.trackAIResponseReceived(response: spokenText)
                self.latestVoiceResponseCard = ClickyResponseCard(
                    source: .voice,
                    rawText: spokenText,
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
                        assistantResponse: spokenText,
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
                if Self.responseOffersAgentSpawn(spokenText) {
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
                    if continuationSpoken.hasPrefix(emittedSpokenSoFar),
                       continuationSpoken.count > emittedSpokenSoFar.count {
                        let tailDelta = String(continuationSpoken.dropFirst(emittedSpokenSoFar.count))
                        emittedSpokenSoFar = continuationSpoken
                        streamingTTSSession?.appendText(tailDelta)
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
                    OpenClickyMessageLogStore.shared.append(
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
                        rawText: spokenText,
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
                OpenClickyMessageLogStore.shared.append(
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
                self.updateVoiceResponseCaption(visibleFailure, force: true)
                OpenClickyMessageLogStore.shared.append(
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
                OpenClickyMessageLogStore.shared.append(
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
                OpenClickyMessageLogStore.shared.append(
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
            OpenClickyMessageLogStore.shared.append(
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
        rememberPointedElement(
            at: globalLocation,
            displayFrame: capture.displayFrame,
            label: parseResult.elementLabel
        )
        ClickyAnalytics.trackElementPointed(elementLabel: parseResult.elementLabel)
        showCursorOverlayIfAvailable()
        OpenClickyMessageLogStore.shared.append(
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
        timing: OpenClickyRequestTiming?
    ) async -> VoiceResponsePointClickOutcome {
        if let requestID = timing?.requestID,
           requestID == lastDirectComputerUseHandledRequestID {
            OpenClickyMessageLogStore.shared.append(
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
        OpenClickyInputFocusReturn.restorePreviousAppIfNeeded()
        let targetWindow = OpenClickyComputerUseWindowEnumerator.frontmostTargetWindow()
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

        let targetAppName = targetWindow?.owner ?? OpenClickyInputFocusReturn.contextApp.name
        let targetWindowTitle = targetWindow?.name
        let executionMethod = "OpenClickyNativeComputerUseController.click"

        do {
            try nativeComputerUseController.click(at: pointedPoint)
            OpenClickyMessageLogStore.shared.append(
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
            OpenClickyMessageLogStore.shared.append(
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
        let screenshotWidth = CGFloat(capture.screenshotWidthInPixels)
        let screenshotHeight = CGFloat(capture.screenshotHeightInPixels)
        let displayWidth = CGFloat(capture.displayWidthInPoints)
        let displayHeight = CGFloat(capture.displayHeightInPoints)
        let clampedX = max(0, min(point.x, screenshotWidth))
        let clampedY = max(0, min(point.y, screenshotHeight))
        let displayLocalX = clampedX * (displayWidth / screenshotWidth)
        let displayLocalY = clampedY * (displayHeight / screenshotHeight)
        let calibrationOffset = applyingCalibration
            ? Self.visualGuidanceCalibrationOffset(for: capture.displayFrame)
            : .zero
        return CGPoint(
            x: displayLocalX + capture.displayFrame.origin.x,
            y: (displayHeight - displayLocalY) + capture.displayFrame.origin.y
        ).applying(
            CGAffineTransform(
                translationX: calibrationOffset.width,
                y: calibrationOffset.height
            )
        )
    }

    private func globalRect(
        fromScreenshotRect rect: CGRect,
        in capture: CompanionScreenCapture,
        applyingCalibration: Bool = true
    ) -> CGRect {
        let origin = globalPoint(fromScreenshotPoint: rect.origin, in: capture, applyingCalibration: applyingCalibration)
        let opposite = globalPoint(fromScreenshotPoint: CGPoint(x: rect.maxX, y: rect.maxY), in: capture, applyingCalibration: applyingCalibration)
        return CGRect(
            x: min(origin.x, opposite.x),
            y: min(origin.y, opposite.y),
            width: abs(opposite.x - origin.x),
            height: abs(opposite.y - origin.y)
        )
    }

    func analyzeVisualWorkspace(
        images: [(data: Data, label: String)],
        userPrompt: String,
        source: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void
    ) async throws -> String {
        let modelID = OpenClickyModelCatalog.voiceAnalysisModel(withID: selectedModel).id
        let resolvedModelID = resolvedVoiceResponseModelID(for: modelID)

        OpenClickyMessageLogStore.shared.append(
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
        You are OpenClicky's Visual Intelligence workspace. Analyze attached camera and screen images carefully and answer the user's prompt.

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
        let requestedModelID = modelID ?? selectedModel
        let selectedVoiceResponseModel = OpenClickyModelCatalog.isSpeechModelID(requestedModelID)
            ? OpenClickyModelCatalog.voiceAnalysisModel(withID: requestedModelID)
            : OpenClickyModelCatalog.voiceResponseModel(withID: requestedModelID)
        applyVoiceResponseModelSettings(selectedVoiceResponseModel)
        let contextWindow = OpenClickyModelCatalog.contextWindowTokens(forModelID: selectedVoiceResponseModel.id)
        if recordContextUsage {
            let historyCharacters = conversationHistory.reduce(0) {
                $0 + $1.userPlaceholder.count + $1.assistantResponse.count
            }
            let imageLabelCharacters = images.reduce(0) { $0 + $1.label.count }
            OpenClickyContextUsageStore.shared.ask = OpenClickyContextUsage.estimated(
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
                OpenClickyContextUsageStore.shared.ask = OpenClickyContextUsage(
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
                expectedLanguageHint: currentUtteranceLanguageHint,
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

    private func analyzeClaudeResponse(
        images: [(data: Data, label: String)],
        model: String,
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        assistantPrefill: String? = nil,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ usedTokens: Int, _ reportedWindow: Int) -> Void)? = nil
    ) async throws -> String {
        // Inference routing rule: Claude Agent SDK FIRST (uses the local
        // Claude Code sign-in the user already pays for), direct ClaudeAPI
        // HTTP only as fallback when the SDK is unavailable or throws.
        // Never short-circuit to HTTP for latency or capability reasons —
        // direct REST bills per token on the user's card.
        print("🧠 analyzeClaudeResponse: model=\(model) sdkAvailable=\(claudeAgentSDKAPI != nil) httpKey=\(AppBundleConfiguration.anthropicAPIKey() != nil) prefill=\(assistantPrefill?.isEmpty == false)")
        let modelOption = OpenClickyModelCatalog.voiceResponseModel(withID: model)

        if let claudeAgentSDKAPI {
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
                OpenClickyMessageLogStore.shared.append(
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
            claudeAPI.model = modelOption.id
            claudeAPI.maxOutputTokens = modelOption.maxOutputTokens
            print("🧠 analyzeClaudeResponse: using direct HTTP streaming (ClaudeAPI fallback)")
            let (text, _) = try await claudeAPI.analyzeImageStreaming(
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

    private func analyzeOpenAIOrCodexVoiceResponse(
        images: [(data: Data, label: String)],
        model: String,
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ usedTokens: Int, _ reportedWindow: Int) -> Void)? = nil
    ) async throws -> String {
        let modelOption = OpenClickyModelCatalog.voiceAnalysisModel(withID: model)
        let endpoint = OpenAIEndpointResolver.resolve(modelID: modelOption.id)
        let resolvedModelID = endpoint.modelID
        if !OpenClickyModelCatalog.isSpeechModelID(modelOption.id),
           !CodexRuntimeLocator.isRuntimeAvailable() {
            OpenClickyMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.analyzeOpenAIOrCodexVoiceResponse"]
            )
        } else if !OpenClickyModelCatalog.isSpeechModelID(modelOption.id) {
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
                OpenClickyMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "voice.response_fallback",
                    fields: [
                        "from": "codex_voice_session",
                        "to": "openai_api_key",
                        "url": endpoint.responsesURL.absoluteString,
                        "model": resolvedModelID,
                        "codexModel": ClickyCodexBackend.resolvedModelID(
                            for: OpenClickyModelCatalog.codexVoiceSessionModel(withID: modelOption.id).id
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

        openAIAPI.model = resolvedModelID
        openAIAPI.maxOutputTokens = modelOption.maxOutputTokens
        openAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: endpoint)
        let (text, _) = try await openAIAPI.analyzeImageStreaming(
            images: images,
            systemPrompt: systemPrompt,
            conversationHistory: conversationHistory,
            userPrompt: userPrompt,
            onTextChunk: onTextChunk,
            onUsage: onUsage
        )
        return text
    }

    private func analyzeCodexVoiceResponse(
        images: [(data: Data, label: String)],
        model: String,
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ usedTokens: Int, _ reportedWindow: Int) -> Void)? = nil
    ) async throws -> String {
        let modelOption = OpenClickyModelCatalog.codexVoiceSessionModel(withID: model)
        codexVoiceSession.model = ClickyCodexBackend.resolvedModelID(for: modelOption.id)
        let (text, _) = try await codexVoiceSession.analyzeImageStreaming(
            images: images,
            systemPrompt: systemPrompt,
            conversationHistory: conversationHistory,
            userPrompt: userPrompt,
            onTextChunk: onTextChunk
        )
        if let reported = codexVoiceSession.latestTokenUsage {
            onUsage?(reported.usedTokens, reported.windowTokens)
        }
        return text
    }

    private static func shouldUsePreResponseFiller(
        transcript: String,
        screenContextNeeded: Bool,
        modelProvider: OpenClickyModelProvider,
        ttsProvider: OpenClickyTTSProvider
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
        case .openAIRealtime, .localMLXAudio, .localEndpoint, .mainModel, .cloud:
            return false
        }
    }

    private static let visualFollowUpHistoryDepth = 3

    static func shouldAttachScreenContext(
        to transcript: String,
        recentConversationHistory: [(userPlaceholder: String, assistantResponse: String)] = []
    ) -> Bool {
        let normalized = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let commandText = SpokenText.normalizedSpokenCommandText(transcript)

        if shouldForceAgentClipboardSelection(for: transcript) {
            return true
        }

        if isVisualGuidanceDrawingRequest(normalized: normalized, commandText: commandText) {
            return true
        }

        let explicitVisualPhrases = [
            "my screen", "the screen", "on screen", "on the screen", "this screen",
            "start screen calibration", "begin screen calibration", "run screen calibration",
            "enter calibration mode", "calibration mode",
            "calibrate the screen", "calibrate screen", "calibrate this display",
            "calibrate our screens", "calibrate screens", "calibrate display",
            "screen calibration", "calibration anchor",
            "what am i looking", "what's on", "what is on", "what do you see",
            "look at", "take a look", "can you see", "do you see",
            "this window", "that window", "current window", "active window",
            "this app", "that app", "this page", "that page", "this button", "that button",
            "this field", "that field", "this menu", "that menu",
            "where is", "where's", "point to", "show me where", "highlight",
            "draw around", "draw round", "circle around", "circle round", "rectangle around",
            "rectangle round", "box around", "box round", "outline", "scribble", "trace",
            "selection around", "shape around", "shapes around", "logo",
            "layout", "spacing", "padding", "margin", "margins", "green symbol",
            "green mark",
            "click", "press", "select", "open this", "open that",
            "meinen bildschirm", "den bildschirm", "auf dem bildschirm", "dieser bildschirm",
            "diese seite", "dieses fenster", "diesem fenster", "dieses feld",
            "dieses menü", "diesen knopf", "was siehst du", "siehst du",
            "schau dir", "schau mal", "zeig mir wo", "wo finde ich",
            "wo ist der", "wo ist die", "wo ist das", "markiere",
            "umkreise", "rahmen um", "rechteck um", "pfeil auf",
            "на экране", "мой экран", "этот экран", "это окно",
            "это поле", "это меню", "эта кнопка", "где находится",
            "где найти", "покажи где", "что ты видишь", "ты видишь",
            "обведи", "выдели", "стрелку на",
            "на екрані", "мій екран", "це вікно", "це поле",
            "це меню", "ця кнопка", "де знаходиться", "де знайти",
            "покажи де", "що ти бачиш", "ти бачиш", "обведи", "виділи"
        ]
        if explicitVisualPhrases.contains(where: { normalized.contains($0) || commandText.contains($0) }) {
            return true
        }

        let visualTokens: Set<String> = [
            "screen", "window", "button", "field", "menu", "dialog", "popup",
            "page", "tab", "cursor", "visible", "shown", "displayed", "image",
            "screenshot", "icon", "link", "sidebar", "toolbar", "dock", "logo",
            "layout", "spacing", "padding", "margin", "margins", "size", "sized",
            "highlight", "rectangle", "rectangles", "circle", "circles",
            "shape", "shapes", "box", "outline", "scribble", "scribbles", "trace",
            "left", "right", "top", "bottom", "symbol", "green", "calibrate", "calibration",
            "bildschirm", "fenster", "menü", "schaltfläche", "seite",
            "экран", "окно", "меню", "кнопка", "страница",
            "екран", "вікно", "сторінка"
        ]
        let tokens = commandText.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if tokens.contains(where: { visualTokens.contains($0) }) { return true }

        let visualFollowUps: Set<String> = [
            "how about now",
            "what about now",
            "try again",
            "check again",
            "look again",
            "can you try again",
            "can you check again",
            "can you look again"
        ]
        if visualFollowUps.contains(commandText),
           recentConversationHistory
           .suffix(visualFollowUpHistoryDepth)
           .contains(where: { turn in
               let recentText = "\(turn.userPlaceholder) \(turn.assistantResponse)"
                   .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                   .lowercased()
               return explicitVisualPhrases.contains(where: recentText.contains)
                   || recentText
                   .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                   .contains(where: { visualTokens.contains(String($0)) })
           }) {
            return true
        }

        return false
    }

    static func isScreenCalibrationRequest(_ transcript: String) -> Bool {
        let normalized = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let commandText = SpokenText.normalizedSpokenCommandText(transcript)
        let calibrationPhrases = [
            "start screen calibration", "begin screen calibration", "run screen calibration",
            "enter calibration mode", "calibration mode",
            "calibrate the screen", "calibrate screen", "calibrate this display",
            "calibrate our screens", "calibrate screens", "calibrate display",
            "screen calibration", "calibration anchor"
        ]
        return calibrationPhrases.contains { normalized.contains($0) || commandText.contains($0) }
    }

    private static func isVisualGuidanceDrawingRequest(normalized: String, commandText: String) -> Bool {
        let visualDrawPatterns = [
            #"\b(?:draw|put|place|add|show|make)\s+(?:a\s+|an\s+|the\s+)?(?:rectangle|rect|box|circle|oval|ring|outline|shape)\s+(?:around|round|over|on|onto)\b"#,
            #"\b(?:circle|box|outline|mark|highlight)\s+(?:the\s+|this\s+|that\s+|a\s+|an\s+)?[a-z0-9][a-z0-9\s-]{0,80}\b"#,
            #"\b(?:draw|trace|scribble)\s+(?:around|round|over|on|onto)\b"#
        ]

        for text in [normalized, commandText] {
            for pattern in visualDrawPatterns {
                if text.range(of: pattern, options: .regularExpression) != nil {
                    return true
                }
            }
        }

        return false
    }

    private static func shouldAttachCameraContext(to transcript: String) -> Bool {
        let normalized = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let commandText = SpokenText.normalizedSpokenCommandText(transcript)
        let cameraTokens: Set<String> = ["camera", "webcam", "cam"]
        let normalizedTokens = normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let commandTokens = commandText.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if normalizedTokens.contains(where: { cameraTokens.contains($0) })
            || commandTokens.contains(where: { cameraTokens.contains($0) }) {
            return true
        }
        let cameraPhrases = [
            "through the camera", "from the camera",
            "what am i holding", "what is this object", "what's this object",
            "what is in my hand", "what's in my hand", "on my desk", "behind me",
            "in the room", "in front of me", "scan this", "read this label",
            "look at this item", "identify this", "identify that", "what product is this"
        ]
        return cameraPhrases.contains { normalized.contains($0) || commandText.contains($0) }
    }

    private func captureCameraFrameForVoiceResponseIfAvailable(transcript: String) async -> OpenClickyCameraFrame? {
        let userEnabledCameraContext = UserDefaults.standard.bool(forKey: AppBundleConfiguration.userCameraVoiceContextEnabledDefaultsKey)
        let explicitCameraRequest = Self.shouldAttachCameraContext(to: transcript)
        guard userEnabledCameraContext || explicitCameraRequest else { return nil }

        // Check authorization status directly without instantiating
        // OpenClickyCameraCaptureController.shared so normal voice turns never
        // trigger camera discovery or a camera permission prompt.
        let authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if !explicitCameraRequest && authorizationStatus != .authorized {
            OpenClickyMessageLogStore.shared.append(
                lane: "voice",
                direction: "error",
                event: "voice.camera_context_unavailable",
                fields: [
                    "error": "Camera permission is not authorized for passive voice camera context.",
                    "authorizationStatus": OpenClickyCameraCaptureController.authorizationStatusDescription(authorizationStatus),
                    "userEnabledCameraContext": userEnabledCameraContext,
                    "explicitCameraRequest": explicitCameraRequest
                ]
            )
            return nil
        }

        if explicitCameraRequest && (authorizationStatus == .denied || authorizationStatus == .restricted) {
            OpenClickyMessageLogStore.shared.append(
                lane: "voice",
                direction: "error",
                event: "voice.camera_context_unavailable",
                fields: [
                    "error": OpenClickyCameraCaptureController.permissionErrorMessage(for: authorizationStatus),
                    "authorizationStatus": OpenClickyCameraCaptureController.authorizationStatusDescription(authorizationStatus),
                    "userEnabledCameraContext": userEnabledCameraContext,
                    "explicitCameraRequest": explicitCameraRequest
                ]
            )
            return nil
        }

        do {
            return try await OpenClickyCameraCaptureController.shared.captureJPEGFrame(labelPrefix: "camera context")
        } catch {
            OpenClickyMessageLogStore.shared.append(
                lane: "voice",
                direction: "error",
                event: "voice.camera_context_unavailable",
                fields: [
                    "error": error.localizedDescription,
                    "authorizationStatus": OpenClickyCameraCaptureController.authorizationStatusDescription(),
                    "userEnabledCameraContext": userEnabledCameraContext,
                    "explicitCameraRequest": explicitCameraRequest
                ]
            )
            return nil
        }
    }

    func captureAllScreensForVoiceResponseIfAvailable() async throws -> [CompanionScreenCapture] {
        // Prefer the prewarmed capture started at keyDown if it's fresh.
        // Otherwise fall back to a synchronous capture so the AI still
        // gets a screenshot when the prewarm path was skipped (e.g. text
        // input, programmatic transcript).
        if let prewarmed = prewarmedScreenshotTask,
           let startedAt = prewarmedScreenshotStartedAt,
           Date().timeIntervalSince(startedAt) <= Self.prewarmedScreenshotMaxAge {
            prewarmedScreenshotTask = nil
            prewarmedScreenshotStartedAt = nil
            do {
                return try await prewarmed.value
            } catch {
                print("⚠️ Prewarmed screenshot failed, falling back to fresh capture: \(error)")
                return try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG()
            }
        }

        // Stale or missing prewarm — discard and capture fresh.
        prewarmedScreenshotTask?.cancel()
        prewarmedScreenshotTask = nil
        prewarmedScreenshotStartedAt = nil
        return try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG()
    }

    /// Starts capturing a screenshot in parallel with audio recording.
    /// Called from `.pressed` so the JPEG-encoded captures are usually
    /// ready by the time the user releases the key. No-op when screen
    /// recording permission is missing — the response path falls back
    /// to text-only in that case.
    func startPrewarmedScreenshotCaptureIfPossible() {
        guard hasScreenContentPermission else { return }

        // Cancel any stale capture from a prior press that never landed
        // (e.g. user pressed and released without speaking).
        prewarmedScreenshotTask?.cancel()

        prewarmedScreenshotStartedAt = Date()
        prewarmedScreenshotTask = Task.detached(priority: .userInitiated) {
            try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG()
        }
    }

    func analyzeComputerUsePointingResponse(
        image: (data: Data, label: String),
        capture: CompanionScreenCapture,
        systemPrompt: String,
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void
    ) async throws -> String {
        let selectedPointingModel = OpenClickyModelCatalog.computerUseModel(withID: selectedComputerUseModel)
        let resolver = Self.computerUsePointingResolver(
            selectedVoiceModelID: selectedModel,
            selectedComputerUseModelID: selectedComputerUseModel
        )

        switch resolver {
        case .openAIRealtime:
            let text = try await openAIRealtimeSpeechClient.analyzeImageResponse(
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
                OpenClickyMessageLogStore.shared.append(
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
                OpenClickyMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "internal",
                    event: "native_cua.pointing.codex_fallback",
                    fields: fields
                )
                self.openAIAPI.model = endpoint.modelID
                self.openAIAPI.reasoningEffort = self.cachedHTTPReasoningEffort(for: endpoint)
                let (text, _) = try await self.openAIAPI.analyzeImage(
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
            OpenClickyMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "native_cua.pointing.openai_request",
                fields: [
                    "model": selectedPointingModel.id,
                    "resolvedModel": pointingEndpoint.modelID,
                    "codexRuntimeAvailable": CodexRuntimeLocator.isRuntimeAvailable()
                ]
            )
            openAIAPI.model = pointingEndpoint.modelID
            openAIAPI.reasoningEffort = cachedHTTPReasoningEffort(for: pointingEndpoint)
            let (text, _) = try await openAIAPI.analyzeImage(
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
    ) -> OpenClickyComputerUsePointingResolver {
        let pointingModel = OpenClickyModelCatalog.computerUseModel(withID: selectedComputerUseModelID)
        if pointingModel.provider == .openAI,
           OpenClickyModelCatalog.isSpeechModelID(pointingModel.id) {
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

    static let nativeClickPointingSystemPrompt = """
    You are OpenClicky's visual click target resolver. The user wants OpenClicky to actually click in the visible app, not merely point or explain.

    Identify the single clickable UI element ONLY when (a) the user asks to show, find, locate, or target it, (b) the user asks about a visible element (where it is, what it does, or which one it is) and that exact element answers the question, or (c) the answer refers to a visible element the user needs to see to follow it. Do not choose unrelated, nearby, generic, decorative, or merely available controls. Return exactly one short phrase followed by one [POINT:x,y:label] tag. Use screenshot pixel coordinates with origin at the top-left. If there is no safe directly relevant matching target, return [POINT:none].

    The user prompt may list accessibility elements with refs (for example r1, r2). Prefer returning [REF:rN:short label] when one of those listed elements directly matches the request, and answer with [POINT:x,y:label] only when no listed ref matches.
    """

    static func pointingBubbleText(for elementLabel: String?) -> String {
        let trimmedLabel = elementLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedLabel.isEmpty else {
            return "right here"
        }
        return "right here: \(trimmedLabel)"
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
        OpenClickyMessageLogStore.shared.append(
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
