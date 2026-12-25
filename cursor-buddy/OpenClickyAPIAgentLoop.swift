//
//  OpenClickyAPIAgentLoop.swift
//  cursor-buddy
//
//  Native tool-calling agent loop for API mode (no Codex runtime).
//  The selected chat model gets tools, calls them one after another and
//  finishes by calling `done`.
//

import Foundation
import AppKit

nonisolated enum OpenClickyAPIAgentLoopAPI {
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

nonisolated struct OpenClickyAPIAgentToolCall {
    let id: String
    let name: String
    let arguments: String
}

nonisolated struct OpenClickyAPIAgentToolResult {
    let text: String
    let isError: Bool

    static func ok(_ text: String) -> OpenClickyAPIAgentToolResult {
        OpenClickyAPIAgentToolResult(text: text, isError: false)
    }

    static func error(_ text: String) -> OpenClickyAPIAgentToolResult {
        OpenClickyAPIAgentToolResult(text: text, isError: true)
    }
}

@MainActor
struct OpenClickyAPIAgentTool {
    let name: String
    let description: String
    let parameters: [String: Any]
    let handler: @MainActor ([String: Any]) async -> OpenClickyAPIAgentToolResult
}

@MainActor
final class OpenClickyAPIAgentLoop {
    static let maxSteps = 25

    enum Outcome {
        case finished(summary: String)
        case failed(String)
        case cancelled
        case stepLimit
    }

    private nonisolated struct ToolResultItem {
        let callID: String
        let text: String
        let isError: Bool
    }

    private nonisolated enum ConversationTurn {
        case user(String)
        case assistant(text: String, toolCalls: [OpenClickyAPIAgentToolCall])
        case toolResults([ToolResultItem])
    }

    private(set) var isRunning = false
    private var cancelRequested = false
    private var activeTurnTask: Task<(assistantText: String, toolCalls: [OpenClickyAPIAgentToolCall]), Error>?

    func cancel() {
        cancelRequested = true
        activeTurnTask?.cancel()
        activeTurnTask = nil
    }

    func run(
        instruction: String,
        systemPrompt: String,
        api: OpenClickyAPIAgentLoopAPI,
        tools: [OpenClickyAPIAgentTool]
    ) async -> Outcome {
        if cancelRequested { return .cancelled }
        if isRunning { return .failed("a Klick agent run is already active") }
        isRunning = true
        defer {
            activeTurnTask?.cancel()
            activeTurnTask = nil
            isRunning = false
        }

        var turns: [ConversationTurn] = [.user(instruction)]
        var handlers: [String: OpenClickyAPIAgentTool] = [:]
        for tool in tools {
            handlers[tool.name] = tool
        }

        OpenClickyMessageLogStore.shared.append(
            lane: "agent",
            direction: "outgoing",
            event: "api_agent_loop.started",
            fields: [
                "executor": "api_agent_loop",
                "executionMethod": api.executionMethod,
                "model": api.modelName,
                "stepLimit": Self.maxSteps,
                "toolCount": tools.count
            ]
        )

        for step in 1...Self.maxSteps {
            if cancelRequested {
                OpenClickyMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            }

            let (assistantText, toolCalls): (String, [OpenClickyAPIAgentToolCall])
            do {
                let currentTurns = turns
                let turnTask = Task {
                    try await Self.requestTurn(
                        api: api,
                        systemPrompt: systemPrompt,
                        turns: currentTurns,
                        tools: tools,
                        step: step
                    )
                }
                activeTurnTask = turnTask
                defer { activeTurnTask = nil }
                (assistantText, toolCalls) = try await turnTask.value
            } catch is CancellationError {
                OpenClickyMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            } catch let urlError as URLError where urlError.code == .cancelled {
                OpenClickyMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            } catch {
                if cancelRequested {
                    OpenClickyMessageLogStore.shared.append(
                        lane: "agent",
                        direction: "internal",
                        event: "api_agent_loop.cancelled",
                        fields: ["step": step]
                    )
                    return .cancelled
                }
                OpenClickyMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "error",
                    event: "api_agent_loop.request_failed",
                    fields: ["step": step, "error": error.localizedDescription]
                )
                return .failed(error.localizedDescription)
            }

            if cancelRequested {
                OpenClickyMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "api_agent_loop.cancelled",
                    fields: ["step": step]
                )
                return .cancelled
            }

            if toolCalls.isEmpty {
                let summary = assistantText.isEmpty ? "done." : assistantText
                OpenClickyMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "outgoing",
                    event: "api_agent_loop.finished",
                    fields: ["step": step, "summary": summary, "toolCalls": 0]
                )
                return .finished(summary: summary)
            }

            turns.append(.assistant(text: assistantText, toolCalls: toolCalls))

            var stepToolResults: [ToolResultItem] = []
            for toolCall in toolCalls {
                if cancelRequested { return .cancelled }

                let arguments = Self.parseArguments(toolCall.arguments)

                if toolCall.name == "done" {
                    let summary = (arguments["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let finalSummary = summary.isEmpty ? (assistantText.isEmpty ? "done." : assistantText) : summary
                    stepToolResults.append(ToolResultItem(callID: toolCall.id, text: "Done.", isError: false))
                    turns.append(.toolResults(stepToolResults))
                    OpenClickyMessageLogStore.shared.append(
                        lane: "agent",
                        direction: "outgoing",
                        event: "api_agent_loop.finished",
                        fields: ["step": step, "summary": finalSummary, "toolCalls": toolCalls.count]
                    )
                    return .finished(summary: finalSummary)
                }

                guard let tool = handlers[toolCall.name] else {
                    OpenClickyMessageLogStore.shared.append(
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

                let result = await tool.handler(arguments)
                OpenClickyMessageLogStore.shared.append(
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
                    OpenClickyMessageLogStore.shared.append(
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
            turns.append(.toolResults(stepToolResults))
        }

        OpenClickyMessageLogStore.shared.append(
            lane: "agent",
            direction: "error",
            event: "api_agent_loop.step_limit",
            fields: ["stepLimit": Self.maxSteps]
        )
        return .stepLimit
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
        api: OpenClickyAPIAgentLoopAPI,
        systemPrompt: String,
        turns: [ConversationTurn],
        tools: [OpenClickyAPIAgentTool],
        step: Int
    ) async throws -> (assistantText: String, toolCalls: [OpenClickyAPIAgentToolCall]) {
        switch api {
        case .openAICompatible(let endpoint, let apiKey):
            return try await requestOpenAICompatible(
                systemPrompt: systemPrompt,
                turns: turns,
                tools: tools,
                endpoint: endpoint,
                apiKey: apiKey,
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
        tools: [OpenClickyAPIAgentTool],
        endpoint: OpenAIEndpointResolver.ResolvedEndpoint,
        apiKey: String?,
        step: Int
    ) async throws -> (assistantText: String, toolCalls: [OpenClickyAPIAgentToolCall]) {
        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        for turn in turns {
            switch turn {
            case .user(let text):
                messages.append(["role": "user", "content": text])
            case .assistant(let text, let toolCalls):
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
                messages.append([
                    "role": "assistant",
                    "content": text,
                    "tool_calls": serializedToolCalls
                ])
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
        let body: [String: Any] = [
            "model": endpoint.modelID,
            "messages": messages,
            "tools": toolPayload,
            "tool_choice": "auto"
        ]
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
        let rawToolCalls = message["tool_calls"] as? [[String: Any]] ?? []
        let parsedToolCalls: [OpenClickyAPIAgentToolCall] = rawToolCalls.enumerated().map { index, toolCall in
            let callID = toolCall["id"] as? String ?? "call_\(step)_\(index)"
            let function = toolCall["function"] as? [String: Any] ?? [:]
            let name = function["name"] as? String ?? ""
            let rawArguments = function["arguments"] as? String ?? "{}"
            return OpenClickyAPIAgentToolCall(id: callID, name: name, arguments: rawArguments)
        }
        return (assistantText: text, toolCalls: parsedToolCalls)
    }

    private static func requestAnthropic(
        systemPrompt: String,
        turns: [ConversationTurn],
        tools: [OpenClickyAPIAgentTool],
        baseURL: URL,
        model: String,
        apiKey: String?,
        step: Int
    ) async throws -> (assistantText: String, toolCalls: [OpenClickyAPIAgentToolCall]) {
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
            case .assistant(let text, let toolCalls):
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
        var toolCalls: [OpenClickyAPIAgentToolCall] = []
        for (index, block) in content.enumerated() {
            let type = block["type"] as? String ?? ""
            if type == "text", let blockText = block["text"] as? String {
                textParts.append(blockText)
            } else if type == "tool_use" {
                let callID = block["id"] as? String ?? "call_\(step)_\(index)"
                let name = block["name"] as? String ?? ""
                let arguments = Self.serializeArguments(block["input"])
                toolCalls.append(OpenClickyAPIAgentToolCall(id: callID, name: name, arguments: arguments))
            }
        }
        let assistantText = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (assistantText: assistantText, toolCalls: toolCalls)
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
