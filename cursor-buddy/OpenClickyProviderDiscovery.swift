//
//  OpenClickyProviderDiscovery.swift
//  cursor-buddy
//
//  Minimal auto-discovery for the three terminal-first voice backends:
//  Apple Foundation Models (on-device), Codex app-server / CLI, and Claude Agent SDK.
//  Does not package runtimes — only probes what is already installed.
//

import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

nonisolated struct OpenClickyProviderAvailability: Equatable, Sendable {
    let family: OpenClickyVoiceBackendFamily
    let isAvailable: Bool
    /// Short status for the bubble/notch indicator.
    let statusLabel: String
    /// Longer hint when unavailable.
    let detail: String
}

nonisolated enum OpenClickyProviderDiscovery {
    /// Probe installed backends. Safe to call from any context; does not spawn
    /// long-lived processes — only checks executables / system capability.
    static func availability(
        fileManager: FileManager = .default
    ) -> [OpenClickyProviderAvailability] {
        [
            appleAvailability(),
            codexAvailability(fileManager: fileManager),
            claudeAvailability(fileManager: fileManager)
        ]
    }

    static func isAvailable(
        _ family: OpenClickyVoiceBackendFamily,
        fileManager: FileManager = .default
    ) -> Bool {
        availability(fileManager: fileManager).first { $0.family == family }?.isAvailable ?? false
    }

    static func appleAvailability() -> OpenClickyProviderAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let available = SystemLanguageModel.default.isAvailable
            return OpenClickyProviderAvailability(
                family: .apple,
                isAvailable: available,
                statusLabel: available ? "Ready" : "Unavailable",
                detail: available
                    ? "Apple Intelligence on-device model is ready."
                    : "Apple Foundation Models are not available on this Mac (requires Apple Intelligence)."
            )
        }
        #endif
        return OpenClickyProviderAvailability(
            family: .apple,
            isAvailable: false,
            statusLabel: "macOS 26+",
            detail: "On-device Apple models require macOS 26 with Apple Intelligence."
        )
    }

    static func codexAvailability(fileManager: FileManager = .default) -> OpenClickyProviderAvailability {
        let hasExecutable = !CodexRuntimeLocator.codexExecutableCandidates(
            bundle: .main,
            fileManager: fileManager
        ).isEmpty
        let available = hasExecutable
        let detail = hasExecutable
            ? "Codex runtime detected."
            : "Install the Codex runtime. An OpenAI API key alone does not make Codex available."
        return OpenClickyProviderAvailability(
            family: .codex,
            isAvailable: available,
            statusLabel: hasExecutable ? "Detected" : "Missing",
            detail: detail
        )
    }

    static func claudeAvailability(fileManager: FileManager = .default) -> OpenClickyProviderAvailability {
        // Probe PATH ourselves so this stays nonisolated (ClaudeAgentSDKAPI is @MainActor).
        let hasClaudeCLI = claudeExecutableURL(fileManager: fileManager) != nil
        let hasAnthropicKey = AppBundleConfiguration.anthropicAPIKey() != nil
        let available = hasClaudeCLI || hasAnthropicKey
        let detail: String
        if hasClaudeCLI {
            detail = "Claude Code CLI detected for Agent SDK sign-in reuse."
        } else if hasAnthropicKey {
            detail = "No Claude CLI; Anthropic API key can still serve as fallback."
        } else {
            detail = "Install Claude Code or set an Anthropic API key."
        }
        return OpenClickyProviderAvailability(
            family: .claude,
            isAvailable: available,
            statusLabel: hasClaudeCLI ? "Detected" : (hasAnthropicKey ? "Key only" : "Missing"),
            detail: detail
        )
    }

    /// True when a Claude Code CLI executable is installed (Claude Agent SDK harness).
    static func hasClaudeCodeCLI(fileManager: FileManager = .default) -> Bool {
        claudeExecutableURL(fileManager: fileManager) != nil
    }

    /// Mirrors `ClaudeAgentSDKAPI.findExecutable` without MainActor isolation.
    private static func claudeExecutableURL(fileManager: FileManager) -> URL? {
        let environment = ProcessInfo.processInfo.environment
        if let explicitPath = environment["OPENCLICKY_CLAUDE_EXECUTABLE"],
           fileManager.isExecutableFile(atPath: explicitPath) {
            return URL(fileURLWithPath: explicitPath)
        }

        let pathCandidates = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("claude", isDirectory: false) }

        let fixedCandidates = [
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude", isDirectory: false),
            URL(fileURLWithPath: "/opt/homebrew/bin/claude", isDirectory: false),
            URL(fileURLWithPath: "/usr/local/bin/claude", isDirectory: false)
        ]

        return (pathCandidates + fixedCandidates).first {
            fileManager.isExecutableFile(atPath: $0.path)
        }
    }
}

/// Detects whether Klick runs on plain API endpoints instead of a coding
/// harness. Harness-only settings are hidden entirely when no harness is
/// present; runtime features elsewhere still gate on the Codex runtime via
/// `isAPIMode`.
nonisolated enum OpenClickyHarnessAccess {
    /// True when the Codex harness runtime is missing. Agent Mode, chat,
    /// sessions, specialist agents, automations, MCP config and the chat
    /// context meter cannot run then.
    static var isAPIMode: Bool {
        !CodexRuntimeLocator.isRuntimeAvailable()
    }

    static let harnessOnlyMessage = "Works only when Claude Code or Codex is installed."

    /// True when any supported coding-agent harness is installed. The "codex"
    /// PATH probe is display detection only; nothing is executed.
    static var hasAnyHarness: Bool {
        CodexRuntimeLocator.isRuntimeAvailable()
            || OpenClickyProviderDiscovery.hasClaudeCodeCLI()
            || ["agy", "gemini", "aider", "opencode", "cursor-agent", "codex"].contains { executableExists($0) }
    }

    /// Harness-only settings (Agents, MCP servers) are shown only when a harness exists.
    static var showsHarnessSettings: Bool { hasAnyHarness }

    private static func executableExists(_ name: String, fileManager: FileManager = .default) -> Bool {
        let environment = ProcessInfo.processInfo.environment
        let pathCandidates = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent(name, isDirectory: false) }

        let fixedCandidates = [
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true).appendingPathComponent(name, isDirectory: false),
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true).appendingPathComponent(name, isDirectory: false),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true).appendingPathComponent(name, isDirectory: false)
        ]

        return (pathCandidates + fixedCandidates).contains {
            fileManager.isExecutableFile(atPath: $0.path)
        }
    }
}

/// Runtime reasoning-effort discovery and validation across all transports.
/// Never stores hardcoded model-to-levels tables: HTTP transports query
/// `GET {baseURL}/v1/models` (`reasoning_efforts`) and Codex reads
/// `models_cache.json` from `codexHomeDirectory` (falling back only to the
/// 5-value Codex config schema when the catalog file is missing/unreadable).
nonisolated enum OpenClickyReasoningEffortDiscovery {
    static let selectedReasoningEffortDefaultsKey = "selectedReasoningEffort"
    static let codexLegacyReasoningEffortDefaultsKey = "clickyCodexReasoningEffort"
    private static let discoveryTimeoutSeconds: TimeInterval = 4.0

    enum HTTPReasoningDiscoveryOutcome: Equatable, Sendable {
        case levels([String], defaultLevel: String?)
        case serverAnsweredWithoutLevels
        case serverUnreachable(String)
    }

    struct Resolution: Equatable, Sendable {
        let levels: [String]
        let source: String
        let discoveryFailed: Bool
        var defaultLevel: String? = nil
    }

    private final class CacheBox: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: HTTPReasoningDiscoveryOutcome] = [:]
        private var contextWindows: [String: Int] = [:]

        func value(forKey key: String) -> HTTPReasoningDiscoveryOutcome? {
            lock.lock()
            defer { lock.unlock() }
            return entries[key]
        }

        func setValue(_ value: HTTPReasoningDiscoveryOutcome, forKey key: String) {
            lock.lock()
            defer { lock.unlock() }
            entries[key] = value
        }

        func contextWindow(forKey key: String) -> Int? {
            lock.lock()
            defer { lock.unlock() }
            return contextWindows[key]
        }

        func setContextWindow(_ tokens: Int, forKey key: String) {
            lock.lock()
            defer { lock.unlock() }
            contextWindows[key] = tokens
        }

        func removeAll() {
            lock.lock()
            defer { lock.unlock() }
            entries.removeAll()
            contextWindows.removeAll()
        }
    }

    private static let httpCache = CacheBox()

    private static let discoverySession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = discoveryTimeoutSeconds
        configuration.timeoutIntervalForResource = discoveryTimeoutSeconds + 1.0
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    private static func cacheKey(baseURL: URL, modelID: String) -> String {
        let normalizedBase = OpenAIEndpointResolver.effectiveBaseURL(workerBaseURL: baseURL).absoluteString.lowercased()
        let normalizedModel = modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(normalizedBase)|\(normalizedModel)"
    }

    static func cachedHTTPDiscoveryOutcome(baseURL: URL, modelID: String) -> HTTPReasoningDiscoveryOutcome? {
        let trimmedModel = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { return nil }
        return httpCache.value(forKey: cacheKey(baseURL: baseURL, modelID: trimmedModel))
    }

    static func cachedContextWindowTokens(baseURL: URL, modelID: String) -> Int? {
        let trimmedModel = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { return nil }
        return httpCache.contextWindow(forKey: cacheKey(baseURL: baseURL, modelID: trimmedModel))
    }

    static func cachedContextWindowTokens(modelID: String) -> Int? {
        cachedContextWindowTokens(
            baseURL: OpenAIEndpointResolver.effectiveBaseURL(workerBaseURL: ClickyCodexBackend.configuredWorkerBaseURL()),
            modelID: modelID
        )
    }

    static func clearHTTPDiscoveryCache() {
        httpCache.removeAll()
    }

    /// Validates a saved/candidate reasoning effort against the available levels:
    /// - Keep candidate if present in `availableLevels`.
    /// - Otherwise pick `defaultLevel` if present in `availableLevels`.
    /// - Otherwise pick `"medium"` if present.
    /// - Otherwise pick the first level unequal to `"none"`.
    /// - Otherwise pick the first level, or `nil` when the list is empty.
    static func validatedReasoningEffort(
        _ candidate: String?,
        availableLevels: [String],
        defaultLevel: String? = nil
    ) -> String? {
        guard !availableLevels.isEmpty else { return nil }
        if let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            if let exact = availableLevels.first(where: { $0 == raw }) {
                return exact
            }
            if let caseInsensitive = availableLevels.first(where: { $0.caseInsensitiveCompare(raw) == .orderedSame }) {
                return caseInsensitive
            }
        }
        if let rawDefault = defaultLevel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawDefault.isEmpty,
           let matchedDefault = availableLevels.first(where: { $0.caseInsensitiveCompare(rawDefault) == .orderedSame }) {
            return matchedDefault
        }
        if let medium = availableLevels.first(where: { $0.caseInsensitiveCompare("medium") == .orderedSame }) {
            return medium
        }
        if let firstNonNone = availableLevels.first(where: { $0.caseInsensitiveCompare("none") != .orderedSame }) {
            return firstNonNone
        }
        return availableLevels.first
    }

    /// Queries `GET {baseURL}/v1/models` and extracts `reasoning_efforts` for `modelID`.
    /// Only caches valid 2xx responses in memory; transport/HTTP failures are not permanently cached.
    static func discoverHTTPReasoningEfforts(
        baseURL: URL,
        modelID: String,
        apiKey: String?,
        forceRefresh: Bool = false
    ) async -> HTTPReasoningDiscoveryOutcome {
        let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModelID.isEmpty else {
            return .serverAnsweredWithoutLevels
        }

        let effectiveBase = OpenAIEndpointResolver.effectiveBaseURL(workerBaseURL: baseURL)
        let key = cacheKey(baseURL: effectiveBase, modelID: trimmedModelID)
        if !forceRefresh, let cached = httpCache.value(forKey: key) {
            return cached
        }

        let endpoint = OpenAIEndpointResolver.ResolvedEndpoint(
            baseURL: effectiveBase,
            modelID: trimmedModelID,
            usesCustomBaseURL: !ClickyCodexBackend.isDefaultOpenAIBaseURL(effectiveBase)
        )
        var request = URLRequest(url: endpoint.modelsURL)
        request.httpMethod = "GET"
        request.timeoutInterval = discoveryTimeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await discoverySession.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return .serverUnreachable("invalid HTTP response")
            }
            guard (200...299).contains(httpResponse.statusCode) else {
                return .serverUnreachable("HTTP \(httpResponse.statusCode)")
            }

            let catalog = parseReasoningEffortCatalog(fromModelsPayload: data, modelID: trimmedModelID)
            let outcome: HTTPReasoningDiscoveryOutcome = catalog.levels.isEmpty
                ? .serverAnsweredWithoutLevels
                : .levels(catalog.levels, defaultLevel: catalog.defaultLevel)
            httpCache.setValue(outcome, forKey: key)
            if let window = parseContextWindowTokens(fromModelsPayload: data, modelID: trimmedModelID), window > 0 {
                httpCache.setContextWindow(window, forKey: key)
                await MainActor.run { OpenClickyModelWindowStore.shared.refresh() }
            }
            return outcome
        } catch {
            return .serverUnreachable(error.localizedDescription)
        }
    }

    /// Fetches the model's context window from `GET {baseURL}/models` on the
    /// shared discovery fetch and returns the cached value. Never blocks a chat
    /// request: callers are startup / settings / endpoint-change moments only.
    static func discoverHTTPContextWindow(
        baseURL: URL,
        modelID: String,
        apiKey: String?,
        forceRefresh: Bool = false
    ) async -> Int? {
        _ = await discoverHTTPReasoningEfforts(
            baseURL: baseURL,
            modelID: modelID,
            apiKey: apiKey,
            forceRefresh: forceRefresh
        )
        return cachedContextWindowTokens(baseURL: baseURL, modelID: modelID)
    }

    /// Parses the context window (tokens) of `modelID` from a `/v1/models` payload.
    static func parseContextWindowTokens(fromModelsPayload data: Data, modelID: String) -> Int? {
        let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModelID.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }

        let entries: [[String: Any]]
        if let dict = json as? [String: Any], let dataArray = dict["data"] as? [[String: Any]] {
            entries = dataArray
        } else if let dict = json as? [String: Any], let modelsArray = dict["models"] as? [[String: Any]] {
            entries = modelsArray
        } else if let array = json as? [[String: Any]] {
            entries = array
        } else {
            return nil
        }

        func entryID(_ entry: [String: Any]) -> String? {
            guard let raw = entry["id"] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let matched = entries.first(where: { entryID($0) == trimmedModelID })
            ?? entries.first(where: { entryID($0)?.caseInsensitiveCompare(trimmedModelID) == .orderedSame })
        guard let matched else { return nil }

        func positiveInt(_ value: Any?) -> Int? {
            if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
                let doubleValue = number.doubleValue
                guard doubleValue.isFinite, doubleValue >= 1, doubleValue < Double(Int.max) else { return nil }
                return Int(doubleValue)
            }
            if let string = value as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if let intValue = Int(trimmed), intValue > 0 { return intValue }
                if let doubleValue = Double(trimmed), doubleValue.isFinite, doubleValue >= 1, doubleValue < Double(Int.max) {
                    return Int(doubleValue)
                }
            }
            return nil
        }

        let topLevelKeys = [
            "context_length", "context_window", "contextWindow", "max_context_length",
            "max_model_len", "max_input_tokens", "input_token_limit"
        ]
        for key in topLevelKeys {
            if let tokens = positiveInt(matched[key]) { return tokens }
        }
        if let provider = matched["top_provider"] as? [String: Any],
           let tokens = positiveInt(provider["context_length"]) {
            return tokens
        }
        if let meta = matched["meta"] as? [String: Any],
           let tokens = positiveInt(meta["n_ctx_train"]) {
            return tokens
        }
        return nil
    }

    /// Parses reasoning-effort levels and optional default level for `modelID` from a `/v1/models` payload.
    /// Supports both the `reasoning_efforts` array shape and the `effort.supported_levels` object shape;
    /// for `effort.supported_levels`, prepends `"none"` (when absent) to expose the Responses API thinking-off mode.
    static func parseReasoningEffortCatalog(fromModelsPayload data: Data, modelID: String) -> (levels: [String], defaultLevel: String?) {
        let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModelID.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return ([], nil)
        }

        let entries: [[String: Any]]
        if let dict = json as? [String: Any], let dataArray = dict["data"] as? [[String: Any]] {
            entries = dataArray
        } else if let dict = json as? [String: Any], let modelsArray = dict["models"] as? [[String: Any]] {
            entries = modelsArray
        } else if let array = json as? [[String: Any]] {
            entries = array
        } else {
            return ([], nil)
        }

        func entryID(_ entry: [String: Any]) -> String? {
            guard let raw = entry["id"] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let matched = entries.first(where: { entryID($0) == trimmedModelID })
            ?? entries.first(where: { entryID($0)?.caseInsensitiveCompare(trimmedModelID) == .orderedSame })

        guard let matched else {
            return ([], nil)
        }

        let rawEfforts: [Any]
        let rawDefaultLevel: String?
        let prependThinkingOffLevel: Bool
        if let efforts = matched["reasoning_efforts"] as? [Any] {
            rawEfforts = efforts
            rawDefaultLevel = nil
            prependThinkingOffLevel = false
        } else if let effortDict = matched["effort"] as? [String: Any],
                  let supportedLevels = effortDict["supported_levels"] as? [Any] {
            rawEfforts = supportedLevels
            rawDefaultLevel = (effortDict["default_level"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            prependThinkingOffLevel = true
        } else if let reasoningDict = matched["reasoning"] as? [String: Any],
                  let supportedEfforts = reasoningDict["supported_efforts"] as? [Any] {
            rawEfforts = supportedEfforts
            rawDefaultLevel = (reasoningDict["default_effort"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            prependThinkingOffLevel = false
        } else {
            return ([], nil)
        }

        var levels: [String] = []
        var seen = Set<String>()
        for element in rawEfforts {
            guard let value = element as? String else { continue }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                levels.append(trimmed)
            }
        }

        if prependThinkingOffLevel,
           !levels.isEmpty,
           !levels.contains(where: { $0.caseInsensitiveCompare("none") == .orderedSame }) {
            levels.insert("none", at: 0)
        }

        let defaultLevel: String?
        if let rawDefaultLevel, !rawDefaultLevel.isEmpty {
            defaultLevel = levels.first(where: { $0.caseInsensitiveCompare(rawDefaultLevel) == .orderedSame })
        } else {
            defaultLevel = nil
        }

        return (levels, defaultLevel)
    }

    static func parseReasoningEfforts(fromModelsPayload data: Data, modelID: String) -> [String] {
        parseReasoningEffortCatalog(fromModelsPayload: data, modelID: modelID).levels
    }

    static func resolve(
        modelOption: OpenClickyModelOption,
        codexHomeDirectory: URL,
        workerBaseURL: URL,
        customModelID: String?,
        apiKey: String?,
        isCodexRuntimeAvailable: Bool,
        forceRefresh: Bool = false,
        fileManager: FileManager = .default
    ) async -> Resolution {
        let isCustomOrLocalHTTP = !ClickyCodexBackend.isDefaultOpenAIBaseURL(workerBaseURL)

        switch modelOption.provider {
        case .apple:
            // Apple On-Device has no reasoning-effort query source.
            return Resolution(levels: [], source: "none", discoveryFailed: false)

        case .deepgram:
            // Deepgram Voice Agent has no reasoning-effort query source.
            return Resolution(levels: [], source: "none", discoveryFailed: false)

        case .anthropic:
            // Neither ClaudeAgentSDKBridge/bridge.mjs nor ClaudeAPI exposes a runtime
            // model catalog with reasoning efforts or an effort query option.
            return Resolution(levels: [], source: "none", discoveryFailed: false)

        case .codex:
            if isCustomOrLocalHTTP {
                let fallbackModelID = OpenClickyModelCatalog.voiceAnalysisModel(withID: modelOption.id).id
                let effectiveModelID = resolvedHTTPModelID(
                    fallbackModelID: fallbackModelID,
                    customModelID: customModelID
                )
                return await resolveHTTP(
                    baseURL: workerBaseURL,
                    modelID: effectiveModelID,
                    apiKey: apiKey,
                    forceRefresh: forceRefresh
                )
            }
            return resolveCodex(
                modelSlug: modelOption.id,
                codexHomeDirectory: codexHomeDirectory,
                fileManager: fileManager
            )

        case .openAI:
            if OpenClickyModelCatalog.isSpeechModelID(modelOption.id), !isCustomOrLocalHTTP {
                // Realtime speech uses a fixed low effort for gpt-realtime-2* in
                // OpenAIRealtimeSpeechClient and exposes no configurable effort parameter.
                return Resolution(levels: [], source: "none", discoveryFailed: false)
            }

            if isCustomOrLocalHTTP {
                let fallbackModelID = OpenClickyModelCatalog.voiceAnalysisModel(withID: modelOption.id).id
                let effectiveModelID = resolvedHTTPModelID(
                    fallbackModelID: fallbackModelID,
                    customModelID: customModelID
                )
                return await resolveHTTP(
                    baseURL: workerBaseURL,
                    modelID: effectiveModelID,
                    apiKey: apiKey,
                    forceRefresh: forceRefresh
                )
            }

            if isCodexRuntimeAvailable {
                return resolveCodex(
                    modelSlug: modelOption.id,
                    codexHomeDirectory: codexHomeDirectory,
                    fileManager: fileManager
                )
            }

            let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmedKey.isEmpty else {
                return Resolution(
                    levels: [],
                    source: "none (not queried: missing OpenAI API key)",
                    discoveryFailed: false
                )
            }
            return await resolveHTTP(
                baseURL: workerBaseURL,
                modelID: modelOption.id,
                apiKey: trimmedKey,
                forceRefresh: forceRefresh
            )
        }
    }

    private static func resolvedHTTPModelID(fallbackModelID: String, customModelID: String?) -> String {
        let trimmedCustom = customModelID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmedCustom.isEmpty ? fallbackModelID : trimmedCustom
    }

    private static func resolveCodex(
        modelSlug: String,
        codexHomeDirectory: URL,
        fileManager: FileManager
    ) -> Resolution {
        let lookup = CodexHomeManager.readCodexCatalogReasoningEfforts(
            forModelSlug: modelSlug,
            in: codexHomeDirectory,
            fileManager: fileManager
        )
        if lookup.foundInCatalog {
            return Resolution(
                levels: lookup.levels,
                source: "codex-catalog",
                discoveryFailed: false
            )
        }
        // Fallback ONLY when models_cache.json is missing, unreadable, or lacks this slug:
        // uses the 5-value Codex config.toml schema (`model_reasoning_effort`).
        return Resolution(
            levels: ClickyCodexConfigTemplate.codexConfigSchemaReasoningEfforts,
            source: "codex-config-fallback",
            discoveryFailed: false
        )
    }

    private static func resolveHTTP(
        baseURL: URL,
        modelID: String,
        apiKey: String?,
        forceRefresh: Bool
    ) async -> Resolution {
        let outcome = await discoverHTTPReasoningEfforts(
            baseURL: baseURL,
            modelID: modelID,
            apiKey: apiKey,
            forceRefresh: forceRefresh
        )
        switch outcome {
        case let .levels(levels, defaultLevel):
            return Resolution(
                levels: levels,
                source: "server: GET /v1/models",
                discoveryFailed: false,
                defaultLevel: defaultLevel
            )
        case .serverAnsweredWithoutLevels:
            return Resolution(
                levels: [],
                source: "server: GET /v1/models (no reasoning_efforts)",
                discoveryFailed: false
            )
        case let .serverUnreachable(detail):
            return Resolution(
                levels: [],
                source: "server: GET /v1/models (unreachable: \(detail))",
                discoveryFailed: true
            )
        }
    }
}
