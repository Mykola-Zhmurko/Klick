import Darwin
import Foundation

nonisolated final class CodexProcessManager: @unchecked Sendable {
    private var process: Process?
    private var inputPipe: Pipe?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var stdoutBuffer = Data()
    private var stderrBuffer = Data()
    private var nextRequestID = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private let stateQueue = DispatchQueue(label: "com.jkneen.openclicky.codex-process")

    var onNotification: (([String: Any]) -> Void)?
    var onServerRequest: ((Any, String, [String: Any]) -> Void)?
    var onStderrLine: ((String) -> Void)?
    #if DEBUG
    var onOutgoingLineForTesting: ((String) -> Void)?
    #endif

    static let allowedInheritedEnvironmentKeys: Set<String> = [
        "PATH",
        "HOME",
        "TMPDIR",
        "LANG",
        "LC_ALL",
        "LC_CTYPE",
        "USER",
        "LOGNAME",
        "SHELL",
        "TERM",
        "COLORTERM",
        "XDG_CONFIG_HOME",
        "XDG_CACHE_HOME",
        "XDG_DATA_HOME",
        "XDG_STATE_HOME",
        "__CF_USER_TEXT_ENCODING"
    ]

    var isRunning: Bool {
        stateQueue.sync { process?.isRunning == true }
    }

    func start(
        executableURL: URL,
        codexHome: URL,
        includeGogEnvironment: Bool = false,
        includeOpenAIAPIKey: Bool = true
    ) throws {
        let environment = Self.buildEnvironment(
            codexHome: codexHome,
            runtimeExecutableURL: executableURL,
            includeGogEnvironment: includeGogEnvironment,
            includeOpenAIAPIKey: includeOpenAIAPIKey
        )

        // H5: keep the running check, process launch, buffer reset, and
        // process/pipe ivar assignment atomic on stateQueue so concurrent
        // start()/stop()/writeLine calls cannot observe partial state.
        try stateQueue.sync {
            if self.process?.isRunning == true { return }

            let process = Process()
            let inputPipe = Pipe()
            let outputPipe = Pipe()
            let errorPipe = Pipe()

            process.executableURL = executableURL
            process.arguments = [
                "app-server",
                "--listen", "stdio://",
                // Confined defaults for the app-server. Agent Mode and
                // restricted browser tasks request `workspace-write` with
                // `on-request` approvals; voice sessions request `read-only`
                // with `on-request` approvals. Defaulting the seed to
                // `approval_policy="on-request"` and `sandbox_mode="workspace-write"`
                // ensures any caller that omits policy stays confined.
                "-c", "approval_policy=\"on-request\"",
                "-c", "sandbox_mode=\"workspace-write\""
            ]
            process.standardInput = inputPipe
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            process.environment = environment
            process.terminationHandler = { [weak self] terminated in
                self?.failAllPendingRequests(message: "Codex app-server exited with status \(terminated.terminationStatus).")
            }

            outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                self?.stateQueue.async { [weak self] in
                    self?.consumeStdout(data)
                }
            }

            errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                self?.stateQueue.async { [weak self] in
                    self?.consumeStderr(data)
                }
            }

            do {
                try process.run()
            } catch {
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil
                throw error
            }

            self.stdoutBuffer.removeAll(keepingCapacity: false)
            self.stderrBuffer.removeAll(keepingCapacity: false)
            self.process = process
            self.inputPipe = inputPipe
            self.outputPipe = outputPipe
            self.errorPipe = errorPipe
        }
    }

    /// Returns only explicitly allowlisted, non-secret environment variables
    /// copied from `parentEnvironment`. Shared by Codex and local audio child
    /// processes so secrets from the app environment do not leak broadly.
    static func filteredBaseEnvironment(
        from parentEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        extraAllowedKeys: Set<String> = []
    ) -> [String: String] {
        var environment: [String: String] = [:]
        for key in allowedInheritedEnvironmentKeys.union(extraAllowedKeys) {
            if let value = parentEnvironment[key] {
                environment[key] = value
            }
        }
        return environment
    }

    /// Shared non-secret subprocess environment (allowlisted parent vars,
    /// `CODEX_HOME`, `PATH` with bundled runtime paths prepended). Secrets such
    /// as `GOG_*` and `OPENAI_API_KEY` are never added here; callers opt in via
    /// `buildEnvironment(...)`.
    static func baseEnvironment(
        codexHome: URL,
        runtimeExecutableURL: URL,
        parentEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var environment = filteredBaseEnvironment(from: parentEnvironment)
        environment["CODEX_HOME"] = codexHome.path
        environment["PATH"] = pathForAgentProcess(
            CodexRuntimeLocator.pathByPrependingBundledRuntimePaths(
                existingPath: environment["PATH"],
                runtimeExecutableURL: runtimeExecutableURL
            )
        )
        return environment
    }

    static func buildEnvironment(
        codexHome: URL,
        runtimeExecutableURL: URL,
        includeGogEnvironment: Bool = false,
        includeOpenAIAPIKey: Bool = false,
        parentEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        configuredOpenAIAPIKey: String? = AppBundleConfiguration.openAIAPIKey()
    ) -> [String: String] {
        var environment = baseEnvironment(
            codexHome: codexHome,
            runtimeExecutableURL: runtimeExecutableURL,
            parentEnvironment: parentEnvironment
        )
        if includeGogEnvironment {
            applyGogCLIEnvironment(to: &environment, parentEnvironment: parentEnvironment)
        }
        if includeOpenAIAPIKey {
            applyOpenAIAPIKeyIfRequired(
                to: &environment,
                codexHome: codexHome,
                configuredAPIKey: configuredOpenAIAPIKey
            )
        }
        return environment
    }

    static func applyOpenAIAPIKeyIfRequired(
        to environment: inout [String: String],
        codexHome: URL,
        configuredAPIKey: String? = AppBundleConfiguration.openAIAPIKey()
    ) {
        let configFile = codexHome.appendingPathComponent("config.toml", isDirectory: false)
        let configText = (try? String(contentsOf: configFile, encoding: .utf8)) ?? ""
        let requiresAPIKey = configText.contains("preferred_auth_method = \"apikey\"")
            || configText.contains("env_key = \"OPENAI_API_KEY\"")
        if requiresAPIKey,
           let trimmedKey = configuredAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedKey.isEmpty {
            environment["OPENAI_API_KEY"] = trimmedKey
        } else {
            environment.removeValue(forKey: "OPENAI_API_KEY")
        }
    }

    /// Runs a one-shot (non-app-server) Codex subprocess to completion and
    /// returns its trimmed stdout. Shared by callers such as
    /// `CodexPointDetector` that invoke `codex exec` rather than the
    /// persistent `app-server` this manager otherwise drives.
    private final class OneShotTimeoutState: @unchecked Sendable {
        private let lock = NSLock()
        private var didFinish = false
        private var didTimeOut = false

        func markTimedOutIfActive() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !didFinish else { return false }
            didTimeOut = true
            return true
        }

        func finish() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            didFinish = true
            return didTimeOut
        }
    }

    static func runOneShotProcess(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        errorDomain: String,
        timeoutSeconds: TimeInterval = 120
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let outputPipe = Pipe()
                let errorPipe = Pipe()

                process.executableURL = executableURL
                process.arguments = arguments
                process.standardOutput = outputPipe
                process.standardError = errorPipe
                process.environment = environment

                let timeoutState = OneShotTimeoutState()
                let timeoutWorkItem = DispatchWorkItem {
                    guard timeoutState.markTimedOutIfActive() else { return }
                    CodexProcessManager.terminateProcessTree(pid: process.processIdentifier, graceSeconds: 1.0)
                }

                do {
                    try process.run()
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(0.1, timeoutSeconds), execute: timeoutWorkItem)
                    process.waitUntilExit()
                    timeoutWorkItem.cancel()
                    let timedOut = timeoutState.finish()

                    if timedOut {
                        throw NSError(
                            domain: errorDomain,
                            code: -40,
                            userInfo: [NSLocalizedDescriptionKey: "Codex request timed out after \(Int(timeoutSeconds)) seconds."]
                        )
                    }

                    let stdout = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let stderr = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

                    guard process.terminationStatus == 0 else {
                        let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stdout : stderr
                        throw NSError(
                            domain: errorDomain,
                            code: Int(process.terminationStatus),
                            userInfo: [NSLocalizedDescriptionKey: message]
                        )
                    }

                    continuation.resume(returning: stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                } catch {
                    timeoutWorkItem.cancel()
                    _ = timeoutState.finish()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func pathForAgentProcess(_ path: String) -> String {
        let requiredPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        var components = path.split(separator: ":").map(String.init)
        for requiredPath in requiredPaths where !components.contains(requiredPath) {
            components.append(requiredPath)
        }
        return components.joined(separator: ":")
    }

    static func applyGogCLIEnvironment(
        to environment: inout [String: String],
        parentEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        environment["GOG_COLOR"] = "never"
        environment["GOG_GMAIL_NO_SEND"] = parentEnvironment["GOG_GMAIL_NO_SEND"] ?? "1"

        if environment["OPENCLICKY_GOG_PATH"]?.isEmpty != false {
            if let parentPath = parentEnvironment["OPENCLICKY_GOG_PATH"], !parentPath.isEmpty {
                environment["OPENCLICKY_GOG_PATH"] = parentPath
            } else if let gogExecutablePath = AppBundleConfiguration.gogExecutablePath() {
                environment["OPENCLICKY_GOG_PATH"] = gogExecutablePath
            }
        }

        let resolvedKeyringPassword: String? = {
            if let existing = environment["GOG_KEYRING_PASSWORD"], !existing.isEmpty {
                return existing
            }
            if let parentPassword = parentEnvironment["GOG_KEYRING_PASSWORD"], !parentPassword.isEmpty {
                return parentPassword
            }
            return AppBundleConfiguration.gogKeyringPassword()
        }()
        if let resolvedKeyringPassword, !resolvedKeyringPassword.isEmpty {
            environment["GOG_KEYRING_PASSWORD"] = resolvedKeyringPassword
            environment["GOG_KEYRING_BACKEND"] = environment["GOG_KEYRING_BACKEND"]
                ?? parentEnvironment["GOG_KEYRING_BACKEND"]
                ?? "file"
        }

        if environment["GOG_ACCOUNT"]?.isEmpty != false {
            if let parentAccount = parentEnvironment["GOG_ACCOUNT"], !parentAccount.isEmpty {
                environment["GOG_ACCOUNT"] = parentAccount
            } else if let gogAccount = AppBundleConfiguration.gogAccount() {
                environment["GOG_ACCOUNT"] = gogAccount
            }
        }

        if environment["GOG_CLIENT"]?.isEmpty != false {
            if let parentClient = parentEnvironment["GOG_CLIENT"], !parentClient.isEmpty {
                environment["GOG_CLIENT"] = parentClient
            } else if let gogClient = AppBundleConfiguration.gogClient() {
                environment["GOG_CLIENT"] = gogClient
            }
        }
    }

    @discardableResult
    func initialize(clientName: String = "open-clicky", title: String = "OpenClicky", version: String = "1.0.0") async throws -> [String: Any] {
        let response = try await sendRequest(request: Self.makeInitializeRequest(clientName: clientName, title: title, version: version))
        try sendNotification(method: "initialized")
        return response
    }

    static func makeInitializeRequest(clientName: String = "open-clicky", title: String = "OpenClicky", version: String = "1.0.0") -> CodexRPCRequest {
        CodexRPCRequest(id: 1, method: "initialize", params: [
            "clientInfo": [
                "name": clientName,
                "title": title,
                "version": version
            ],
            "capabilities": [
                "experimentalApi": true
            ]
        ])
    }

    func sendRequest(method: String, params: [String: Any]) async throws -> [String: Any] {
        try await sendRequest(request: CodexRPCRequest(method: method, params: params))
    }

    func sendRequest(request: CodexRPCRequest) async throws -> [String: Any] {
        guard isRunning else {
            throw CodexRPCError(message: "Codex app-server is not running.")
        }

        let requestID = stateQueue.sync { () -> Int in
            let id = nextRequestID
            nextRequestID += 1
            return id
        }
        let requestWithID = CodexRPCRequest(id: requestID, method: request.method, params: request.params)
        let line = try requestWithID.encodedLine()
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "outgoing",
            event: "codex.rpc.request",
            fields: Self.summarizedRequestFieldsForLog(
                id: requestID,
                method: request.method,
                params: request.params as? [String: Any]
            )
        )

        return try await withCheckedThrowingContinuation { continuation in
            stateQueue.async { [weak self] in
                guard let self else { return }
                self.pending[requestID] = continuation
                self.writeLine(line)
            }
        }
    }

    func sendNotification(method: String, params: [String: Any]? = nil) throws {
        guard isRunning else {
            throw CodexRPCError(message: "Codex app-server is not running.")
        }
        let request = CodexRPCRequest(id: nil, method: method, params: params)
        let line = try request.encodedLine()
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "outgoing",
            event: "codex.rpc.notification",
            fields: [
                "method": method,
                "params": params ?? [:]
            ]
        )
        stateQueue.async { [weak self] in
            self?.writeLine(line)
        }
    }

    func sendTurnInterrupt(threadID: String, turnID: String) {
        let params: [String: Any] = [
            "threadId": threadID,
            "turnId": turnID
        ]
        let sentRequestID: Int? = stateQueue.sync {
            guard process?.isRunning == true, inputPipe != nil else { return nil }
            let requestID = nextRequestID
            nextRequestID += 1
            let request = CodexRPCRequest(id: requestID, method: "turn/interrupt", params: params)
            guard let line = try? request.encodedLine() else { return nil }
            writeLine(line)
            return requestID
        }
        if let sentRequestID {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "outgoing",
                event: "codex.rpc.request",
                fields: Self.summarizedRequestFieldsForLog(
                    id: sentRequestID,
                    method: "turn/interrupt",
                    params: params
                )
            )
        }
    }

    func stop() {
        // H5: serialize teardown with start()/writeLine on stateQueue so a
        // concurrent writeLine cannot read a half-torn inputPipe.
        let pidToTerminate: pid_t? = stateQueue.sync {
            outputPipe?.fileHandleForReading.readabilityHandler = nil
            errorPipe?.fileHandleForReading.readabilityHandler = nil
            inputPipe?.fileHandleForWriting.closeFile()
            let pid: pid_t?
            if let runningProcess = process, runningProcess.isRunning {
                pid = runningProcess.processIdentifier
            } else {
                pid = nil
            }
            stdoutBuffer.removeAll(keepingCapacity: false)
            stderrBuffer.removeAll(keepingCapacity: false)
            process = nil
            inputPipe = nil
            outputPipe = nil
            errorPipe = nil
            return pid
        }
        if let pidToTerminate, pidToTerminate > 0 {
            Self.terminateProcessTree(pid: pidToTerminate, graceSeconds: 0.5)
        }
        failAllPendingRequests(message: "Codex app-server stopped.")
    }

    nonisolated static func terminateProcessTree(pid: pid_t, graceSeconds: Double) {
        let selfPID = getpid()
        guard pid > 0, pid != selfPID else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            let descendants = collectDescendantPIDs(of: pid)
            var targets: [pid_t] = []
            var seen: Set<pid_t> = []
            for candidate in [pid] + descendants {
                guard candidate > 0, candidate != selfPID, seen.insert(candidate).inserted else { continue }
                targets.append(candidate)
            }
            guard !targets.isEmpty else { return }

            let targetPIDs = targets
            for targetPID in targetPIDs {
                _ = Darwin.kill(targetPID, SIGTERM)
            }

            let delay = max(0, graceSeconds)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
                for targetPID in targetPIDs where Darwin.kill(targetPID, 0) == 0 {
                    _ = Darwin.kill(targetPID, SIGKILL)
                }
            }
        }
    }

    private nonisolated static func collectDescendantPIDs(of rootPID: pid_t) -> [pid_t] {
        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,ppid="]
        process.environment = Self.filteredBaseEnvironment()
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var childrenByParent: [pid_t: [pid_t]] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let columns = line.split(whereSeparator: \.isWhitespace)
            guard columns.count >= 2,
                  let childPID = pid_t(columns[0]),
                  let parentPID = pid_t(columns[1]) else {
                continue
            }
            childrenByParent[parentPID, default: []].append(childPID)
        }

        var descendants: [pid_t] = []
        var visited: Set<pid_t> = [rootPID]
        var queue: [pid_t] = [rootPID]
        var index = 0
        while index < queue.count {
            let current = queue[index]
            index += 1
            for child in childrenByParent[current] ?? [] where visited.insert(child).inserted {
                descendants.append(child)
                queue.append(child)
            }
        }
        return descendants
    }

    deinit {
        stop()
    }

    func sendResponse(id: Any, result: [String: Any]) {
        let payload: [String: Any] = [
            "id": id,
            "result": result
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]),
              let line = String(data: data, encoding: .utf8) else {
            return
        }
        stateQueue.async { [weak self] in
            self?.writeLine(line + "\n")
        }
    }

    func sendErrorResponse(id: Any, code: Int = -32601, message: String) {
        let payload: [String: Any] = [
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]),
              let line = String(data: data, encoding: .utf8) else {
            return
        }
        stateQueue.async { [weak self] in
            self?.writeLine(line + "\n")
        }
    }

    private func writeLine(_ line: String) {
        #if DEBUG
        onOutgoingLineForTesting?(line)
        #endif
        guard let data = line.data(using: .utf8) else { return }
        inputPipe?.fileHandleForWriting.write(data)
    }

    #if DEBUG
    func handleStdoutLineForTesting(_ line: String) {
        stateQueue.sync {
            handleStdoutLine(line)
        }
    }

    func registerPendingRequestForTesting(id: Int, continuation: CheckedContinuation<[String: Any], Error>) {
        stateQueue.sync {
            pending[id] = continuation
        }
    }

    func hasPendingRequestForTesting(id: Int) -> Bool {
        stateQueue.sync {
            pending[id] != nil
        }
    }

    func removePendingRequestForTesting(id: Int) -> CheckedContinuation<[String: Any], Error>? {
        stateQueue.sync {
            pending.removeValue(forKey: id)
        }
    }
    #endif

    private func consumeStdout(_ data: Data) {
        stdoutBuffer.append(data)
        consumeLines(from: &stdoutBuffer) { [weak self] line in
            self?.handleStdoutLine(line)
        }
    }

    private func consumeStderr(_ data: Data) {
        stderrBuffer.append(data)
        consumeLines(from: &stderrBuffer) { [weak self] line in
            let isBenign = Self.isBenignStderrLine(line)
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "incoming",
                event: isBenign ? "codex.stderr.benign" : "codex.stderr",
                fields: [
                    "line": line
                ]
            )
            DispatchQueue.main.async {
                self?.onStderrLine?(line)
            }
        }
    }

    private static func isBenignStderrLine(_ line: String) -> Bool {
        let benignMarkers = [
            "http://127.0.0.1:7778/mcp",
            "mcpServer/startupStatus/updated"
        ]
        let lower = line.lowercased()
        return benignMarkers.contains { lower.contains($0.lowercased()) }
    }

    private func consumeLines(from buffer: inout Data, handler: (String) -> Void) {
        let newline = Data([0x0A])
        while let range = buffer.firstRange(of: newline) {
            let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            guard !lineData.isEmpty, let line = String(data: lineData, encoding: .utf8) else { continue }
            handler(line)
        }
    }

    private func handleStdoutLine(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        do {
            guard let message = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if Self.shouldLogRPCMessage(message) {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "incoming",
                    event: "codex.rpc.message",
                    fields: Self.summarizedMessageFieldsForLog(message)
                )
            }
            let method = CodexJSON.string(message["method"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasMethod = method?.isEmpty == false
            let rawID = message["id"]
            let hasID = rawID != nil && !(rawID is NSNull)

            if hasID, let method, hasMethod {
                let params = CodexJSON.dictionary(message["params"]) ?? [:]
                if let onServerRequest {
                    onServerRequest(rawID!, method, params)
                } else {
                    // Fail closed when no approval/server-request handler is installed.
                    sendResponse(id: rawID!, result: ["decision": "decline"])
                }
            } else if let id = CodexJSON.int(rawID) {
                let continuation = pending.removeValue(forKey: id)
                if let error = CodexJSON.dictionary(message["error"]) {
                    var text = CodexRPCErrorMessage.readableMessage(from: error["message"])
                        ?? "Codex app-server returned an error."
                    if let dataText = Self.readableErrorData(error["data"]),
                       !dataText.isEmpty,
                       dataText != text {
                        text += "\n\(dataText)"
                    }
                    continuation?.resume(throwing: CodexRPCError(message: text))
                } else {
                    let result = CodexJSON.dictionary(message["result"]) ?? [:]
                    continuation?.resume(returning: result)
                }
            } else {
                onNotification?(message)
            }
        } catch {
            onStderrLine?("Could not parse Codex RPC line: \(line)")
        }
    }

    private static func summarizedRequestFieldsForLog(id: Int, method: String, params: [String: Any]?) -> [String: Any] {
        var fields: [String: Any] = [
            "id": id,
            "method": method
        ]

        guard let params else { return fields }

        switch method {
        case "thread/start":
            fields["model"] = params["model"] ?? ""
            fields["cwd"] = params["cwd"] ?? ""
            fields["approvalPolicy"] = params["approvalPolicy"] ?? ""
            fields["sandbox"] = params["sandbox"] ?? ""
            fields["baseInstructionsLength"] = (params["baseInstructions"] as? String)?.count ?? 0
            fields["developerInstructionsLength"] = (params["developerInstructions"] as? String)?.count ?? 0
        case "turn/start":
            fields["threadId"] = params["threadId"] ?? ""
            fields["model"] = params["model"] ?? ""
            fields["cwd"] = params["cwd"] ?? ""
            fields["effort"] = params["effort"] ?? ""
            if let input = params["input"] as? [[String: Any]],
               let first = input.first,
               let text = first["text"] as? String {
                fields["inputTextLength"] = text.count
                fields["inputTextPreview"] = Self.shortLogSnippet(text, maxLength: 240)
            }
        default:
            fields["params"] = params
        }

        return fields
    }

    private static func summarizedMessageFieldsForLog(_ message: [String: Any]) -> [String: Any] {
        var fields: [String: Any] = [:]
        if let id = CodexJSON.int(message["id"]) {
            fields["id"] = id
        }
        if let method = CodexJSON.string(message["method"]) {
            fields["method"] = method
            let params = CodexJSON.dictionary(message["params"]) ?? [:]
            fields["paramsSummary"] = summarizedNotificationParamsForLog(method: method, params: params)
            return fields
        }
        if let error = CodexJSON.dictionary(message["error"]) {
            fields["error"] = CodexRPCErrorMessage.readableMessage(from: error["message"]) ?? "Codex RPC error"
        } else if let result = CodexJSON.dictionary(message["result"]) {
            fields["resultKeys"] = Array(result.keys).sorted()
        } else {
            fields["kind"] = "unknown"
        }
        return fields
    }

    private static func shouldLogRPCMessage(_ message: [String: Any]) -> Bool {
        guard let method = CodexJSON.string(message["method"]) else { return true }

        switch method {
        case "item/agentMessage/delta",
             "command/exec/outputDelta",
             "item/commandExecution/outputDelta":
            return false
        default:
            return true
        }
    }

    private static func summarizedNotificationParamsForLog(method: String, params: [String: Any]) -> [String: Any] {
        var summary: [String: Any] = [:]
        if let itemID = CodexJSON.string(params["itemId"]) {
            summary["itemId"] = itemID
        }
        if let turnID = CodexJSON.string(params["turnId"]) {
            summary["turnId"] = turnID
        }
        if let delta = CodexJSON.string(params["delta"]) {
            summary["deltaLength"] = delta.count
        }
        if let text = CodexJSON.string(params["text"]) {
            summary["textLength"] = text.count
            summary["textPreview"] = Self.shortLogSnippet(text, maxLength: 180)
        }
        if let item = CodexJSON.dictionary(params["item"]) {
            summary["itemType"] = CodexJSON.string(item["type"]) ?? ""
            summary["itemId"] = CodexJSON.string(item["id"]) ?? summary["itemId"] ?? ""
            if let text = CodexJSON.string(item["text"]) {
                summary["itemTextLength"] = text.count
                summary["itemTextPreview"] = Self.shortLogSnippet(text, maxLength: 180)
            }
            if let command = CodexJSON.string(item["command"]) {
                summary["commandPreview"] = Self.shortLogSnippet(command, maxLength: 180)
            }
            if let output = CodexJSON.string(item["aggregatedOutput"]) {
                summary["aggregatedOutputLength"] = output.count
            }
        }
        if summary.isEmpty {
            summary["keys"] = Array(params.keys).sorted()
        }
        return summary
    }

    private static func shortLogSnippet(_ text: String, maxLength: Int) -> String {
        let flattened = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard flattened.count > maxLength else { return flattened }
        let endIndex = flattened.index(flattened.startIndex, offsetBy: maxLength)
        return "\(flattened[..<endIndex])..."
    }

    private static func readableErrorData(_ value: Any?) -> String? {
        guard let value else { return nil }

        if let message = CodexRPCErrorMessage.readableMessage(from: value) {
            return message
        }

        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        return text
    }

    private func failAllPendingRequests(message: String) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            let continuations = self.pending.values
            self.pending.removeAll()
            for continuation in continuations {
                continuation.resume(throwing: CodexRPCError(message: message))
            }
        }
    }
}
