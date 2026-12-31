//
//  KlickAPIAgentLoop.swift
//  cursor-buddy
//
//  Native tool-calling agent loop for API mode (no Codex runtime).
//  The selected chat model gets tools, calls them one after another and
//  finishes by calling `done`.
//

import Foundation
import AppKit

nonisolated enum KlickAPIAgentLoopAPI {
    case openAICompatible(endpoint: OpenAIEndpointResolver.ResolvedEndpoint, apiKey: String?)
    case anthropic(baseURL: URL, model: String, apiKey: String?)

    var executionMethod: String {
        switch self {
        case .openAICompatible: return "chat_completions_tools"
        case .anthropic: return "anthropic_messages_tools"
        }
    }

    var modelName: String {
        switch self {
        case .openAICompatible(let endpoint, _): return endpoint.modelID
        case .anthropic(_, let model, _): return model
        }
    }
}

nonisolated struct KlickAPIAgentToolCall {
    let id: String
    let name: String
    let arguments: String
}

nonisolated struct KlickAPIAgentConfirmationRequirement: Equatable {
    let actionKey: String
    let question: String
}

nonisolated struct KlickAPIAgentToolResult {
    let text: String
    let isError: Bool

    static func ok(_ text: String) -> KlickAPIAgentToolResult {
        KlickAPIAgentToolResult(text: text, isError: false)
    }

    static func error(_ text: String) -> KlickAPIAgentToolResult {
        KlickAPIAgentToolResult(text: text, isError: true)
    }
}

@MainActor
struct KlickAPIAgentTool {
    let name: String
    let description: String
    let parameters: [String: Any]
    let confirmationRequirement: (@MainActor ([String: Any]) -> KlickAPIAgentConfirmationRequirement?)?
    let handler: @MainActor ([String: Any]) async -> KlickAPIAgentToolResult

    init(
        name: String,
        description: String,
        parameters: [String: Any],
        confirmationRequirement: (@MainActor ([String: Any]) -> KlickAPIAgentConfirmationRequirement?)? = nil,
        handler: @escaping @MainActor ([String: Any]) async -> KlickAPIAgentToolResult
    ) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.confirmationRequirement = confirmationRequirement
        self.handler = handler
    }
}

@MainActor
final class KlickAPIAgentLoop {
    static let maxSteps = 25

    enum Outcome {
        case finished(summary: String)
        case failed(String)
        case cancelled
        case stepLimit
    }

    nonisolated struct ToolResultItem {
        let callID: String
        let text: String
        let isError: Bool
    }

    enum BatchOutcome {
        case continueLoop([ToolResultItem])
        case finished(summary: String, results: [ToolResultItem])
        case cancelled
    }

    private nonisolated enum ConversationTurn {
        case user(String)
        case contextAssistant(String)
        case assistant(text: String, toolCalls: [KlickAPIAgentToolCall], reasoningContent: String?)
        case toolResults([ToolResultItem])
    }

    private(set) var isRunning = false
    private var cancelRequested = false
    private var activeTurnTask: Task<(assistantText: String, toolCalls: [KlickAPIAgentToolCall], reasoningContent: String?), Error>?

    func cancel() {
        cancelRequested = true
        activeTurnTask?.cancel()
        activeTurnTask = nil
    }

    func run(
        instruction: String,
        conversationHistory: [(user: String, assistant: String)] = [],
        systemPrompt: String,
        api: KlickAPIAgentLoopAPI,
        tools: [KlickAPIAgentTool],
        reasoningEffort: String?,
        confirmedActionKey: String? = nil,
        onConfirmationRequired: (@MainActor (KlickAPIAgentConfirmationRequirement) -> Void)? = nil
    ) async -> Outcome {
        if cancelRequested { return .cancelled }
        if isRunning { return .failed("a Klick agent run is already active") }
        isRunning = true
        defer {
            activeTurnTask?.cancel()
            activeTurnTask = nil
            isRunning = false
        }

        var turns: [ConversationTurn] = []
        for pair in conversationHistory {
            turns.append(.user(pair.user))
            turns.append(.contextAssistant(pair.assistant))
        }
        turns.append(.user(instruction))
        var handlers: [String: KlickAPIAgentTool] = [:]
        for tool in tools {
            handlers[tool.name] = tool
        }
        var remainingConfirmationKey = confirmedActionKey

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "outgoing",
            event: "api_agent_loop.started",
            fields: [
                "executor": "api_agent_loop",
                "executionMethod": api.executionMethod,
                "model": api.modelName,
                "reasoningEffort": reasoningEffort ?? "default",
                "stepLimit": Self.maxSteps,
                "toolCount": tools.count,
                "historyCount": conversationHistory.count
            ]
        )

        for step in 1...Self.maxSteps {
            if cancelRequested {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            }

            let (assistantText, toolCalls, reasoningContent): (String, [KlickAPIAgentToolCall], String?)
            do {
                let currentTurns = turns
                let turnTask = Task {
                    try await Self.requestTurn(
                        api: api,
                        systemPrompt: systemPrompt,
                        turns: currentTurns,
                        tools: tools,
                        reasoningEffort: reasoningEffort,
                        step: step
                    )
                }
                activeTurnTask = turnTask
                defer { activeTurnTask = nil }
                (assistantText, toolCalls, reasoningContent) = try await turnTask.value
            } catch is CancellationError {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            } catch let urlError as URLError where urlError.code == .cancelled {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            } catch {
                if cancelRequested {
                    KlickMessageLogStore.shared.append(
                        lane: "agent",
                        direction: "internal",
                        event: "api_agent_loop.cancelled",
                        fields: ["step": step]
                    )
                    return .cancelled
                }
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "error",
                    event: "api_agent_loop.request_failed",
                    fields: ["step": step, "error": error.localizedDescription]
                )
                return .failed(error.localizedDescription)
            }

            if cancelRequested {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            }

            if toolCalls.isEmpty {
                let summary = assistantText.isEmpty ? "done." : assistantText
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "outgoing",
                    event: "api_agent_loop.finished",
                    fields: ["step": step, "summary": summary, "toolCalls": 0]
                )
                return .finished(summary: summary)
            }

            turns.append(.assistant(text: assistantText, toolCalls: toolCalls, reasoningContent: reasoningContent))

            let batchOutcome = await executeToolBatch(
                toolCalls,
                assistantText: assistantText,
                handlers: handlers,
                remainingConfirmationKey: &remainingConfirmationKey,
                onConfirmationRequired: onConfirmationRequired,
                step: step
            )
            switch batchOutcome {
            case .cancelled:
                return .cancelled
            case .finished(let finalSummary, let stepToolResults):
                turns.append(.toolResults(stepToolResults))
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "outgoing",
                    event: "api_agent_loop.finished",
                    fields: ["step": step, "summary": finalSummary, "toolCalls": toolCalls.count, "batchSize": toolCalls.count]
                )
                return .finished(summary: finalSummary)
            case .continueLoop(let stepToolResults):
                turns.append(.toolResults(stepToolResults))
            }
        }

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "error",
            event: "api_agent_loop.step_limit",
            fields: ["stepLimit": Self.maxSteps]
        )
        return .stepLimit
    }

    func executeToolBatch(
        _ toolCalls: [KlickAPIAgentToolCall],
        assistantText: String,
        handlers: [String: KlickAPIAgentTool],
        remainingConfirmationKey: inout String?,
        onConfirmationRequired: (@MainActor (KlickAPIAgentConfirmationRequirement) -> Void)?,
        step: Int
    ) async -> BatchOutcome {
        var stepToolResults: [ToolResultItem] = []

        // If `confirm` appears anywhere in a batch, execute only `confirm` and
        // pause immediately so sibling tool calls cannot run before user approval.
        if let confirmCall = toolCalls.first(where: { $0.name == "confirm" }) {
            if cancelRequested { return .cancelled }
            let arguments = Self.parseArguments(confirmCall.arguments)
            let question = (arguments["question"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let confirmTool = handlers["confirm"] else {
                stepToolResults.append(
                    ToolResultItem(callID: confirmCall.id, text: "error: unknown tool confirm", isError: true)
                )
                return .finished(
                    summary: question.isEmpty ? "confirmation required before continuing." : "waiting for your OK: \(question)",
                    results: stepToolResults
                )
            }
            let result = await confirmTool.handler(arguments)
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: result.isError ? "error" : "outgoing",
                event: "api_agent_loop.tool",
                fields: [
                    "step": step,
                    "tool": confirmCall.name,
                    "isError": result.isError,
                    "resultPreview": String(result.text.prefix(300))
                ]
            )
            if cancelRequested { return .cancelled }
            stepToolResults.append(
                ToolResultItem(callID: confirmCall.id, text: result.text, isError: result.isError)
            )
            if !result.isError {
                let summary = question.isEmpty ? result.text : "waiting for your OK: \(question)"
                return .finished(summary: summary, results: stepToolResults)
            }
            return .continueLoop(stepToolResults)
        }

        for toolCall in toolCalls {
            if cancelRequested { return .cancelled }

            let arguments = Self.parseArguments(toolCall.arguments)

            if toolCall.name == "done" {
                let summary = (arguments["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let finalSummary = summary.isEmpty ? (assistantText.isEmpty ? "done." : assistantText) : summary
                stepToolResults.append(ToolResultItem(callID: toolCall.id, text: "Done.", isError: false))
                return .finished(summary: finalSummary, results: stepToolResults)
            }

            guard let tool = handlers[toolCall.name] else {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "error",
                    event: "api_agent_loop.tool",
                    fields: ["step": step, "tool": toolCall.name, "isError": true, "error": "unknown tool"]
                )
                stepToolResults.append(
                    ToolResultItem(callID: toolCall.id, text: "error: unknown tool \(toolCall.name)", isError: true)
                )
                continue
            }

            if let requirement = tool.confirmationRequirement?(arguments) {
                if remainingConfirmationKey == requirement.actionKey {
                    // Single-use approval bound strictly to this actionKey.
                    remainingConfirmationKey = nil
                } else {
                    onConfirmationRequired?(requirement)
                    KlickMessageLogStore.shared.append(
                        lane: "agent",
                        direction: "internal",
                        event: "api_agent_loop.confirmation_blocked",
                        fields: [
                            "step": step,
                            "tool": toolCall.name,
                            "actionKey": requirement.actionKey
                        ]
                    )
                    let message = "confirmation required: \(requirement.question)"
                    stepToolResults.append(
                        ToolResultItem(callID: toolCall.id, text: message, isError: true)
                    )
                    return .finished(
                        summary: "waiting for your OK: \(requirement.question)",
                        results: stepToolResults
                    )
                }
            }

            let result = await tool.handler(arguments)
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: result.isError ? "error" : "outgoing",
                event: "api_agent_loop.tool",
                fields: [
                    "step": step,
                    "tool": toolCall.name,
                    "isError": result.isError,
                    "resultPreview": String(result.text.prefix(300))
                ]
            )
            if cancelRequested {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            }
            stepToolResults.append(
                ToolResultItem(callID: toolCall.id, text: result.text, isError: result.isError)
            )
        }
        return .continueLoop(stepToolResults)
    }

    private static func parseArguments(_ raw: String) -> [String: Any] {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            return [:]
        }
        return dictionary
    }

    private static func serializeArguments(_ input: Any?) -> String {
        guard let dictionary = input as? [String: Any],
              JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary),
              let jsonString = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return jsonString
    }

    private static func anthropicMessagesURL(baseURL: URL) -> URL {
        var trimmed = baseURL.absoluteString
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        let suffix = trimmed.hasSuffix("/v1") ? "/messages" : "/v1/messages"
        return URL(string: trimmed + suffix) ?? baseURL.appendingPathComponent("v1/messages")
    }

    private static func requestTurn(
        api: KlickAPIAgentLoopAPI,
        systemPrompt: String,
        turns: [ConversationTurn],
        tools: [KlickAPIAgentTool],
        reasoningEffort: String?,
        step: Int
    ) async throws -> (assistantText: String, toolCalls: [KlickAPIAgentToolCall], reasoningContent: String?) {
        switch api {
        case .openAICompatible(let endpoint, let apiKey):
            return try await requestOpenAICompatible(
                systemPrompt: systemPrompt,
                turns: turns,
                tools: tools,
                endpoint: endpoint,
                apiKey: apiKey,
                reasoningEffort: reasoningEffort,
                step: step
            )
        case .anthropic(let baseURL, let model, let apiKey):
            return try await requestAnthropic(
                systemPrompt: systemPrompt,
                turns: turns,
                tools: tools,
                baseURL: baseURL,
                model: model,
                apiKey: apiKey,
                step: step
            )
        }
    }

    private static func requestOpenAICompatible(
        systemPrompt: String,
        turns: [ConversationTurn],
        tools: [KlickAPIAgentTool],
        endpoint: OpenAIEndpointResolver.ResolvedEndpoint,
        apiKey: String?,
        reasoningEffort: String?,
        step: Int
    ) async throws -> (assistantText: String, toolCalls: [KlickAPIAgentToolCall], reasoningContent: String?) {
        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        for turn in turns {
            switch turn {
            case .user(let text):
                messages.append(["role": "user", "content": text])
            case .contextAssistant(let text):
                messages.append(["role": "assistant", "content": text])
            case .assistant(let text, let toolCalls, let reasoningContent):
                let serializedToolCalls: [[String: Any]] = toolCalls.map { call in
                    [
                        "id": call.id,
                        "type": "function",
                        "function": [
                            "name": call.name,
                            "arguments": call.arguments
                        ]
                    ]
                }
                var assistantMessage: [String: Any] = [
                    "role": "assistant",
                    "content": text,
                    "tool_calls": serializedToolCalls
                ]
                if let reasoning = reasoningContent, !reasoning.isEmpty {
                    assistantMessage["reasoning_content"] = reasoning
                }
                messages.append(assistantMessage)
            case .toolResults(let results):
                for item in results {
                    messages.append([
                        "role": "tool",
                        "tool_call_id": item.callID,
                        "content": item.text
                    ])
                }
            }
        }

        let toolPayload: [[String: Any]] = tools.map { tool in
            [
                "type": "function",
                "function": [
                    "name": tool.name,
                    "description": tool.description,
                    "parameters": tool.parameters
                ]
            ]
        }

        var request = URLRequest(url: endpoint.chatCompletionsURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "model": endpoint.modelID,
            "messages": messages,
            "tools": toolPayload,
            "tool_choice": "auto"
        ]
        if let effort = reasoningEffort?.trimmingCharacters(in: .whitespacesAndNewlines), !effort.isEmpty {
            body["reasoning_effort"] = effort
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await performJSONRequest(request)

        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw NSError(
                domain: "OpenClickyAPIAgentLoop",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "The model returned an invalid response."]
            )
        }

        let text = (message["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawReasoning = (message["reasoning_content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let reasoningContent = (rawReasoning?.isEmpty == false) ? rawReasoning : nil
        let rawToolCalls = message["tool_calls"] as? [[String: Any]] ?? []
        let parsedToolCalls: [KlickAPIAgentToolCall] = rawToolCalls.enumerated().map { index, toolCall in
            let callID = toolCall["id"] as? String ?? "call_\(step)_\(index)"
            let function = toolCall["function"] as? [String: Any] ?? [:]
            let name = function["name"] as? String ?? ""
            let rawArguments = function["arguments"] as? String ?? "{}"
            return KlickAPIAgentToolCall(id: callID, name: name, arguments: rawArguments)
        }
        return (assistantText: text, toolCalls: parsedToolCalls, reasoningContent: reasoningContent)
    }

    private static func requestAnthropic(
        systemPrompt: String,
        turns: [ConversationTurn],
        tools: [KlickAPIAgentTool],
        baseURL: URL,
        model: String,
        apiKey: String?,
        step: Int
    ) async throws -> (assistantText: String, toolCalls: [KlickAPIAgentToolCall], reasoningContent: String?) {
        var messages: [[String: Any]] = []
        for turn in turns {
            switch turn {
            case .user(let text):
                messages.append([
                    "role": "user",
                    "content": [
                        ["type": "text", "text": text]
                    ]
                ])
            case .contextAssistant(let text):
                messages.append([
                    "role": "assistant",
                    "content": [
                        ["type": "text", "text": text]
                    ]
                ])
            case .assistant(let text, let toolCalls, _):
                var contentBlocks: [[String: Any]] = []
                if !text.isEmpty {
                    contentBlocks.append(["type": "text", "text": text])
                }
                for call in toolCalls {
                    contentBlocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": Self.parseArguments(call.arguments)
                    ])
                }
                messages.append([
                    "role": "assistant",
                    "content": contentBlocks
                ])
            case .toolResults(let results):
                let resultBlocks: [[String: Any]] = results.map { item in
                    var block: [String: Any] = [
                        "type": "tool_result",
                        "tool_use_id": item.callID,
                        "content": item.text
                    ]
                    if item.isError {
                        block["is_error"] = true
                    }
                    return block
                }
                messages.append([
                    "role": "user",
                    "content": resultBlocks
                ])
            }
        }

        let toolPayload: [[String: Any]] = tools.map { tool in
            [
                "name": tool.name,
                "description": tool.description,
                "input_schema": tool.parameters
            ]
        }

        var request = URLRequest(url: Self.anthropicMessagesURL(baseURL: baseURL))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        if let apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 8192,
            "system": systemPrompt,
            "messages": messages,
            "tools": toolPayload
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await performJSONRequest(request)

        guard let content = json["content"] as? [[String: Any]] else {
            throw NSError(
                domain: "OpenClickyAPIAgentLoop",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "The model returned an invalid response."]
            )
        }

        var textParts: [String] = []
        var toolCalls: [KlickAPIAgentToolCall] = []
        for (index, block) in content.enumerated() {
            let type = block["type"] as? String ?? ""
            if type == "text", let blockText = block["text"] as? String {
                textParts.append(blockText)
            } else if type == "tool_use" {
                let callID = block["id"] as? String ?? "call_\(step)_\(index)"
                let name = block["name"] as? String ?? ""
                let arguments = Self.serializeArguments(block["input"])
                toolCalls.append(KlickAPIAgentToolCall(id: callID, name: name, arguments: arguments))
            }
        }
        let assistantText = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (assistantText: assistantText, toolCalls: toolCalls, reasoningContent: nil)
    }

    private static func performJSONRequest(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NSError(
                domain: "OpenClickyAPIAgentLoop",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "invalid HTTP response"]
            )
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let errorText = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "OpenClickyAPIAgentLoop",
                code: httpResponse.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "model endpoint error \(httpResponse.statusCode): \(String(errorText.prefix(300)))"]
            )
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "OpenClickyAPIAgentLoop",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "model response was not JSON"]
            )
        }
        return json
    }
}
