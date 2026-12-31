//
//  CompanionChatLog.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 4 structural refactoring).
//  Hosts home-chat session/entry management, voice exchange logging, silent
//  agent handoff context logging, and main-conversation user prompt tracking.
//

import Foundation
import OC3DCore

@MainActor
protocol CompanionChatLogDependencies: AnyObject {
    var chatLogCodexAgentSession: CodexAgentSession { get }
    var chatLogHomeChatEntries: [CodexTranscriptEntry] { get set }
    var chatLogIsHomeChatModeActive: Bool { get set }
    var chatLogConversationHistory: [VoiceConversationExchange] { get set }
    var chatLogCompactedVoiceConversationArchive: String? { get }
    var chatLogCurrentRequestInputModality: KlickInputModality { get }
    var chatLogHasCurrentResponseTask: Bool { get }
    func chatLogInterruptCurrentVoiceResponse()
    func chatLogSubmitTextPrompt(_ prompt: String)
    func chatLogCreateAndSelectNewCodexAgentSession()
    func chatLogStageDashboardAgentSubmission(prompt: String, session: CodexAgentSession)
    func chatLogSubmitAgentPrompt(_ prompt: String, to session: CodexAgentSession)
    func chatLogScheduleRelaunchableAgentSessionsPersist()
    func chatLogCompactVoiceConversationHistoryIfNeeded(reason: String)
    func chatLogIsReferentialAgentInstruction(_ instruction: String) -> Bool
}

/// Hosts home-chat entry management, voice exchange persistence/logging,
/// silent agent handoff context recording, and recent unpaired user prompt
/// tracking extracted from `CompanionManager`.
@MainActor
final class CompanionChatLog {
    private weak var dependencies: (any CompanionChatLogDependencies)?

    init(dependencies: any CompanionChatLogDependencies) {
        self.dependencies = dependencies
    }

    /// This lets a later referential agent request ("on it", "do that")
    /// resolve to what the user was just talking about, regardless of
    /// whether the prior turn came from push-to-talk, Realtime voice, or
    /// the panel's instant text entry.
    var lastVoiceUserTranscript: String?
    var lastVoiceUserTranscriptAt: Date?
    var previousVoiceUserTranscript: String?
    var previousVoiceUserTranscriptAt: Date?

    func setHomeChatModeActive(_ isActive: Bool, source: String) {
        guard let dependencies else { return }
        guard dependencies.chatLogIsHomeChatModeActive != isActive else { return }
        dependencies.chatLogIsHomeChatModeActive = isActive
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "openclicky.home_chat.mode_changed",
            fields: [
                "source": source,
                "isActive": isActive
            ]
        )
    }

    func submitHomeChatPromptFromUI(_ prompt: String, source: String = "open_clicky_panel_chat") {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return }
        setHomeChatModeActive(true, source: source)
        submitHomeChatPromptToAskAgent(trimmedPrompt, source: source)
    }

    func editHomeChatPrompt(entryID: String, newText: String) {
        guard let dependencies else { return }
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let session = dependencies.chatLogCodexAgentSession
        if session.entries.contains(where: { $0.id == entryID && $0.role == .user }) {
            KlickConversationArchive.shared.rewriteConversationTail(
                conversationID: session.id.uuidString,
                replacingRecordID: entryID,
                with: trimmed
            )
            session.resubmitEditedPrompt(entryID: entryID, newText: trimmed)
            return
        }

        if dependencies.chatLogHasCurrentResponseTask {
            dependencies.chatLogInterruptCurrentVoiceResponse()
        }
        let conversationID = session.id.uuidString
        let removed = KlickConversationArchive.shared.removeConversationTail(
            conversationID: conversationID,
            fromRecordID: entryID
        )
        if let index = dependencies.chatLogHomeChatEntries.firstIndex(where: { $0.id == entryID }) {
            dependencies.chatLogHomeChatEntries.removeSubrange(index...)
        } else if !removed.isEmpty {
            let removedIDs = Set(removed.map(\.id))
            dependencies.chatLogHomeChatEntries.removeAll { removedIDs.contains($0.id) }
        }
        let removedUserTexts = Set(removed.filter { $0.role == .user }.map { SpokenText.normalizedSpokenCommandText($0.text) })
        if let previous = previousVoiceUserTranscript,
           removedUserTexts.contains(SpokenText.normalizedSpokenCommandText(previous)) {
            previousVoiceUserTranscript = nil
            previousVoiceUserTranscriptAt = nil
        }
        if let last = lastVoiceUserTranscript,
           removedUserTexts.contains(SpokenText.normalizedSpokenCommandText(last)) {
            lastVoiceUserTranscript = nil
            lastVoiceUserTranscriptAt = nil
        }
        let removedAssistantCount = removed.filter { $0.role == .assistant }.count
        if removedAssistantCount > 0 {
            dependencies.chatLogConversationHistory.removeLast(min(removedAssistantCount, dependencies.chatLogConversationHistory.count))
        }
        dependencies.chatLogSubmitTextPrompt(trimmed)
    }

    @discardableResult
    func submitHomeChatVoiceTranscriptIfNeeded(_ transcript: String, source: String) -> Bool {
        guard let dependencies else { return false }
        guard dependencies.chatLogIsHomeChatModeActive else { return false }
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return false }
        submitHomeChatPromptToAskAgent(trimmedTranscript, source: source)
        return true
    }

    /// Home chat stays in one conversation; a new conversation starts only when
    /// the Ask context window is at least 80 % full.
    private func startNewHomeChatIfContextNearlyFull() {
        guard let dependencies else { return }
        guard !dependencies.chatLogCodexAgentSession.isTurnActiveForChatQueue else { return }
        guard let usage = KlickContextUsageStore.shared.ask,
              usage.maxTokens > 0,
              Double(usage.usedTokens) / Double(usage.maxTokens) >= 0.8 else { return }
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "internal",
            event: "openclicky.home_chat.new_session_context_full",
            fields: [
                "usedTokens": usage.usedTokens,
                "maxTokens": usage.maxTokens,
                "percent": usage.percent
            ]
        )
        dependencies.chatLogCreateAndSelectNewCodexAgentSession()
        // The new conversation starts with an empty context window.
        KlickContextUsageStore.shared.ask = nil
    }

    private func submitHomeChatPromptToAskAgent(_ prompt: String, source: String) {
        guard let dependencies else { return }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.submitHomeChatPromptToAskAgent"]
            )
            return
        }
        startNewHomeChatIfContextNearlyFull()
        let session = dependencies.chatLogCodexAgentSession
        session.conversationSource = .panelChat
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.home_chat.ask_agent_prompt",
            fields: [
                "source": source,
                "sessionID": session.id.uuidString,
                "title": session.title,
                "instructionLength": trimmedPrompt.count
            ]
        )
        if session.isTurnActiveForChatQueue {
            session.submitPromptFromUI(trimmedPrompt, screenContext: nil)
        } else {
            dependencies.chatLogStageDashboardAgentSubmission(prompt: trimmedPrompt, session: session)
            dependencies.chatLogSubmitAgentPrompt(trimmedPrompt, to: session)
        }
    }

    func appendHomeChatEntry(
        role: CodexTranscriptEntry.Role,
        text: String,
        source: KlickConversationSource = .voice
    ) {
        guard let dependencies else { return }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }
        if let last = dependencies.chatLogHomeChatEntries.last,
           last.role == role,
           SpokenText.normalizedSpokenCommandText(last.text) == SpokenText.normalizedSpokenCommandText(trimmedText),
           Date().timeIntervalSince(last.createdAt) < 4 {
            return
        }
        let session = dependencies.chatLogCodexAgentSession
        if role == .user {
            session.applyAutoTitleIfUntitled(trimmedText)
        }
        let entry = CodexTranscriptEntry(role: role, text: trimmedText)
        dependencies.chatLogHomeChatEntries.append(entry)
        session.appendTranscriptEntry(entry)
        KlickConversationArchive.shared.append(
            id: entry.id,
            role: role,
            text: trimmedText,
            source: source,
            conversationID: session.id.uuidString,
            createdAt: entry.createdAt
        )
        if dependencies.chatLogHomeChatEntries.count > 24 {
            dependencies.chatLogHomeChatEntries.removeFirst(dependencies.chatLogHomeChatEntries.count - 24)
        }
        dependencies.chatLogScheduleRelaunchableAgentSessionsPersist()
    }

    static func looksLikeServerErrorPayload(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") && trimmed.contains("\"error\"")
    }

    func rememberVoiceExchange(userTranscript: String, assistantResponse: String, reason: String) {
        guard let dependencies else { return }
        let trimmedUserTranscript = userTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAssistantResponse = assistantResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUserTranscript.isEmpty, !trimmedAssistantResponse.isEmpty else { return }
        if Self.looksLikeServerErrorPayload(trimmedUserTranscript) {
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "voice.exchange.rejected_error_payload",
                fields: [
                    "reason": reason,
                    "transcriptPreview": String(trimmedUserTranscript.prefix(120))
                ]
            )
            return
        }

        // 3D generation: scan only explicit user input for `/3d <prompt>` or
        // `[OPENCLICKY_3D] prompt: "…"` markers. Assistant replies are never
        // dispatched so model output cannot start unintended paid jobs.
        let scanned = ThreeDGenerationDispatcher.scanAndDispatchUserExchange(
            userTranscript: trimmedUserTranscript,
            assistantResponse: trimmedAssistantResponse
        )
        if !scanned.isEmpty {
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "three_d.dispatcher.matched",
                fields: [
                    "reason": reason,
                    "matchCount": scanned.count,
                    "firstPrompt": scanned.first?.prompt ?? "",
                    "firstStyle": scanned.first?.style.rawValue ?? ""
                ]
            )
        }

        let exchangeSource: KlickConversationSource =
            dependencies.chatLogCurrentRequestInputModality == .text ? .quickAsk : .voice
        appendHomeChatEntry(role: .user, text: trimmedUserTranscript, source: exchangeSource)
        appendHomeChatEntry(role: .assistant, text: trimmedAssistantResponse, source: exchangeSource)

        dependencies.chatLogConversationHistory.append(VoiceConversationExchange(
            userTranscript: trimmedUserTranscript,
            assistantResponse: trimmedAssistantResponse,
            conversationID: dependencies.chatLogCodexAgentSession.id.uuidString
        ))
        dependencies.chatLogCompactVoiceConversationHistoryIfNeeded(reason: reason)
        KlickMessageLogStore.shared.appendConversationTurn(
            lane: "voice",
            direction: "incoming",
            role: "user",
            text: trimmedUserTranscript,
            source: reason,
            title: "Voice conversation",
            extraFields: [
                "historyCount": dependencies.chatLogConversationHistory.count,
                "archiveSummaryLength": dependencies.chatLogCompactedVoiceConversationArchive?.count ?? 0
            ]
        )
        KlickMessageLogStore.shared.appendConversationTurn(
            lane: "voice",
            direction: "outgoing",
            role: "assistant",
            text: trimmedAssistantResponse,
            source: reason,
            title: "Voice conversation",
            extraFields: [
                "historyCount": dependencies.chatLogConversationHistory.count,
                "archiveSummaryLength": dependencies.chatLogCompactedVoiceConversationArchive?.count ?? 0
            ]
        )
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.conversation_history.updated",
            fields: [
                "reason": reason,
                "historyCount": dependencies.chatLogConversationHistory.count,
                "archiveSummaryLength": dependencies.chatLogCompactedVoiceConversationArchive?.count ?? 0,
                "userTranscriptLength": trimmedUserTranscript.count,
                "assistantResponseLength": trimmedAssistantResponse.count
            ]
        )
    }

    func rememberSilentAgentHandoff(userTranscript: String, instruction: String, reason: String) {
        guard let dependencies else { return }
        let trimmedUserTranscript = userTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUserTranscript.isEmpty, !trimmedInstruction.isEmpty else { return }

        let contextResponse = Self.agentHandoffVoiceContextResponse(instruction: trimmedInstruction)
        dependencies.chatLogConversationHistory.append(VoiceConversationExchange(
            userTranscript: trimmedUserTranscript,
            assistantResponse: contextResponse,
            conversationID: dependencies.chatLogCodexAgentSession.id.uuidString
        ))
        dependencies.chatLogCompactVoiceConversationHistoryIfNeeded(reason: reason)
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.agent_handoff_context_preserved",
            fields: [
                "reason": reason,
                "historyCount": dependencies.chatLogConversationHistory.count,
                "archiveSummaryLength": dependencies.chatLogCompactedVoiceConversationArchive?.count ?? 0,
                "instructionPreview": CompanionPersistence.voiceArchiveSnippet(trimmedInstruction, limit: 180)
            ]
        )
    }

    func rememberMainConversationUserPrompt(_ transcript: String, source: String) {
        guard let dependencies else { return }
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty,
              trimmedTranscript != "Realtime voice input",
              !dependencies.chatLogIsReferentialAgentInstruction(trimmedTranscript) else {
            return
        }
        if let lastVoiceUserTranscript,
           let lastVoiceUserTranscriptAt,
           Date().timeIntervalSince(lastVoiceUserTranscriptAt) < 2,
           SpokenText.normalizedSpokenCommandText(lastVoiceUserTranscript) == SpokenText.normalizedSpokenCommandText(trimmedTranscript) {
            return
        }

        startNewHomeChatIfContextNearlyFull()
        if let lastVoiceUserTranscript {
            previousVoiceUserTranscript = lastVoiceUserTranscript
            previousVoiceUserTranscriptAt = lastVoiceUserTranscriptAt
        }
        lastVoiceUserTranscript = trimmedTranscript
        lastVoiceUserTranscriptAt = Date()
        appendHomeChatEntry(role: .user, text: trimmedTranscript, source: source == "text_mode" ? .quickAsk : .voice)

        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.main_conversation_context.updated",
            fields: [
                "source": source,
                "promptLength": trimmedTranscript.count,
                "promptPreview": String(trimmedTranscript.prefix(160))
            ]
        )
    }

    /// Record silent/hybrid agent launches as real voice context so the
    /// primary voice conversation can answer follow-ups like “what were we
    /// talking about?” and “get an agent on it” without losing the topic.
    static func agentHandoffVoiceContextResponse(instruction: String) -> String {
        let snippet = CompanionPersistence.voiceArchiveSnippet(instruction, limit: 180)
        return "Klick started a background agent for: \(snippet). Keep this as part of the current voice conversation context."
    }
}
