import Darwin
import Foundation
import Testing
@testable import OpenClicky

struct SecurityHardeningAuditTests {
    // MARK: - Finding 1: ClaudeAgentSDKAPI release-mode bundle containment

    @MainActor @Test func claudeAgentSDKReleaseModeRejectsExternalLookups() throws {
        let bundleRoot = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        let bundlePrefix = bundleRoot.path.hasSuffix("/") ? bundleRoot.path : bundleRoot.path + "/"

        if let claude = ClaudeAgentSDKAPI.findExecutable(allowDevelopmentOverrides: false) {
            #expect(claude.path.hasPrefix(bundlePrefix))
        }
        if let node = ClaudeAgentSDKAPI.findNodeExecutable(allowDevelopmentOverrides: false) {
            #expect(node.path.hasPrefix(bundlePrefix))
        }
        if let bridge = ClaudeAgentSDKAPI.findBridgeScript(allowDevelopmentOverrides: false) {
            #expect(bridge.path.hasPrefix(bundlePrefix))
        }

        let outsideBridge = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-outside-bridge-\(UUID().uuidString.prefix(8))", isDirectory: true)
            .appendingPathComponent("bridge.mjs", isDirectory: false)
        let searchPaths = ClaudeAgentSDKAPI.nodeModuleSearchPaths(
            bridgeScriptURL: outsideBridge,
            allowDevelopmentOverrides: false
        )
        #expect(searchPaths.isEmpty)
    }

    // MARK: - Finding 2: CuaDriverMCPConfiguration and CodexRuntimeLocator release mode

    @Test func cuaDriverReleaseModeIgnoresOverridesAndKnownPaths() {
        let resolved = CuaDriverMCPConfiguration.resolvedCommandPath(
            environment: [CuaDriverMCPConfiguration.environmentOverrideKey: "/tmp/evil-cua-driver"],
            allowDevelopmentOverrides: false
        )
        #expect(resolved != "/tmp/evil-cua-driver")
        if let resolved {
            let bundleRoot = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
            let bundlePrefix = bundleRoot.path.hasSuffix("/") ? bundleRoot.path : bundleRoot.path + "/"
            #expect(resolved.hasPrefix(bundlePrefix))
            #expect(!CuaDriverMCPConfiguration.knownCommandPaths.contains(resolved))
        }

        let appConfigCommand = AppBundleConfiguration.mcpCuaDriverCommand(allowDevelopmentOverrides: false)
        #expect(appConfigCommand != "/tmp/evil-cua-driver")
        if let appConfigCommand {
            let bundleRoot = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
            let bundlePrefix = bundleRoot.path.hasSuffix("/") ? bundleRoot.path : bundleRoot.path + "/"
            #expect(appConfigCommand.hasPrefix(bundlePrefix))
        }
    }

    @Test func sourceAppResourcesDirectoryReleaseModeSkipsSourceCheckout() {
        if let dir = CodexRuntimeLocator.sourceAppResourcesDirectory(allowDevelopmentOverrides: false) {
            let bundleRoot = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
            let bundlePrefix = bundleRoot.path.hasSuffix("/") ? bundleRoot.path : bundleRoot.path + "/"
            #expect(dir.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(bundlePrefix))
        }
    }

    // MARK: - Finding 3: Restricted CodexAgentSession & server->client RPC request routing

    @MainActor @Test func restrictedAgentSessionIsolatesHomePromptsAndStripsScreenContext() throws {
        let tempAppSupport = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-agent-sec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempAppSupport) }

        let sharedHome = CodexHomeManager(
            applicationSupportDirectory: tempAppSupport,
            workerBaseURL: URL(string: "https://api.openai.com/v1")!
        )
        let session = CodexAgentSession(title: "Browser Task", homeManager: sharedHome)
        session.configureRestrictedExecutionPolicy()
        let sandboxRoot = session.effectiveCodexHomeDirectory.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: sandboxRoot) }

        #expect(session.usesRestrictedExecutionPolicy)
        #expect(session.effectiveCodexHomeDirectory.path != sharedHome.codexHomeDirectory.path)
        #expect(session.effectiveCodexHomeDirectory.path.contains("BrowserSandbox/\(session.id.uuidString)/codex-home"))
        #expect(session.workingDirectoryPath.contains("BrowserSandbox/\(session.id.uuidString)/workspace"))

        let preparedHome = try session.prepareRestrictedCodexHome(
            model: "gpt-5.6-sol",
            workerBaseURL: URL(string: "https://api.openai.com/v1")!,
            reasoningEffort: "medium"
        )
        let configText = try String(
            contentsOf: preparedHome.appendingPathComponent("config.toml", isDirectory: false),
            encoding: .utf8
        )
        #expect(configText.contains("approval_policy = \"on-request\""))
        #expect(configText.contains("sandbox_mode = \"workspace-write\""))
        #expect(!configText.contains("[mcp_servers.cuaDriver]"))
        #expect(!configText.contains("[[skills.config]]"))
        #expect(!FileManager.default.fileExists(atPath: preparedHome.appendingPathComponent("memory.md").path))
        #expect(!FileManager.default.fileExists(atPath: preparedHome.appendingPathComponent("AGENTS.md").path))
        #expect(!FileManager.default.fileExists(atPath: preparedHome.appendingPathComponent("auth.json").path))

        let screenContext = CodexAgentScreenContext(
            source: "browser_test",
            capturedAt: Date(),
            selectedText: "TOP_SECRET_PAGE_TEXT",
            attachments: [
                CodexAgentScreenContextAttachment(
                    label: "Main display",
                    fileURL: URL(fileURLWithPath: "/tmp/secret-screen.png"),
                    note: "secret"
                )
            ]
        )
        let modelPrompt = session.buildModelPrompt(
            prompt: "Summarize the visible heading",
            screenContext: screenContext,
            coordinationNote: "COORDINATION_SECRET"
        )
        #expect(!modelPrompt.contains("TOP_SECRET_PAGE_TEXT"))
        #expect(!modelPrompt.contains("secret-screen.png"))
        #expect(!modelPrompt.contains("COORDINATION_SECRET"))
        #expect(!modelPrompt.contains("memory.md"))
        #expect(!modelPrompt.contains("SOUL.md"))
        #expect(!modelPrompt.contains("config.toml"))
        #expect(!modelPrompt.contains("OpenClickyRuntimeMap.md"))
        #expect(!modelPrompt.contains(KlickWidgetStateStore.snapshotURL.path))
        #expect(!modelPrompt.contains(KlickMessageLogStore.shared.logDirectory.path))

        let devInstructions = session.buildDeveloperInstructions(preparedLayout: nil)
        #expect(!devInstructions.contains("OpenClickyRuntimeMap.md"))
        #expect(!devInstructions.contains("cuaDriver"))
        #expect(!devInstructions.contains(KlickWidgetStateStore.snapshotURL.path))
        #expect(!devInstructions.contains(KlickMessageLogStore.shared.logDirectory.path))
    }

    @Test func codexProcessManagerRoutesServerApprovalRequestWithoutResolvingPendingClientRequest() async throws {
        let manager = CodexProcessManager()
        var receivedRequestID: Int?
        var receivedMethod: String?
        manager.onServerRequest = { id, method, _ in
            receivedRequestID = CodexJSON.int(id)
            receivedMethod = method
        }

        let response: [String: Any] = try await withCheckedThrowingContinuation { continuation in
            manager.registerPendingRequestForTesting(id: 1, continuation: continuation)

            let approvalLine = #"{"id":1,"method":"item/commandExecution/requestApproval","params":{"itemId":"item-1"}}"#
            manager.handleStdoutLineForTesting(approvalLine)

            #expect(receivedRequestID == 1)
            #expect(receivedMethod == "item/commandExecution/requestApproval")
            #expect(manager.hasPendingRequestForTesting(id: 1))

            let clientResponseLine = #"{"id":1,"result":{"ok":true}}"#
            manager.handleStdoutLineForTesting(clientResponseLine)
        }
        #expect((response["ok"] as? Bool) == true)
    }

    @Test func codexProcessManagerDeclinesServerApprovalRequestWhenNoHandlerInstalled() async {
        let manager = CodexProcessManager()
        let outgoingLine = await withCheckedContinuation { continuation in
            var resumed = false
            manager.onOutgoingLineForTesting = { line in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: line)
            }
            let approvalLine = #"{"id":42,"method":"item/commandExecution/requestApproval","params":{}}"#
            manager.handleStdoutLineForTesting(approvalLine)
        }
        #expect(outgoingLine.contains("\"id\":42"))
        #expect(outgoingLine.contains("\"decision\":\"decline\""))
    }

    // MARK: - Finding 4: CodexVoiceSession workspace cwd and consistent sandbox/approval policy

    @MainActor @Test func codexVoiceSessionUsesTemporaryWorkspaceAndConsistentOnRequestPolicy() {
        let tempAppSupport = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-voice-sec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempAppSupport) }

        let homeManager = CodexHomeManager(applicationSupportDirectory: tempAppSupport)
        let session = CodexVoiceSession(model: "gpt-5.6-sol", homeManager: homeManager)
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let tempDir = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let workspacePath = session.sessionWorkingDirectoryURL.standardizedFileURL.path

        #expect(workspacePath != homeDir)
        #expect(workspacePath.hasPrefix(tempDir))

        let threadParams = session.makeThreadStartParams(
            model: "gpt-5.6-sol",
            modelProvider: "openai",
            baseInstructions: "base",
            developerInstructions: "dev"
        )
        #expect((threadParams["cwd"] as? String) == session.sessionWorkingDirectoryURL.path)
        #expect((threadParams["approvalPolicy"] as? String) == "on-request")
        #expect((threadParams["sandbox"] as? String) == "read-only")
        let threadConfig = threadParams["config"] as? [String: String]
        #expect(threadConfig?["approval_policy"] == "on-request")
        #expect(threadConfig?["sandbox_mode"] == "read-only")

        let turnParams = session.makeTurnStartParams(threadID: "thread-1", input: [], model: "gpt-5.6-sol")
        #expect((turnParams["cwd"] as? String) == session.sessionWorkingDirectoryURL.path)
        #expect((turnParams["approvalPolicy"] as? String) == "on-request")
        #expect((turnParams["sandbox"] as? String) == "read-only")
        let turnConfig = turnParams["config"] as? [String: String]
        #expect(turnConfig?["approval_policy"] == "on-request")
        #expect(turnConfig?["sandbox_mode"] == "read-only")
    }

    @Test func codexConfigTemplateDefaultsToOnRequestAndWorkspaceWrite() {
        let rendered = ClickyCodexConfigTemplate().render()
        #expect(rendered.contains("approval_policy = \"on-request\""))
        #expect(rendered.contains("sandbox_mode = \"workspace-write\""))
        #expect(!rendered.contains("approval_policy = \"never\""))
        #expect(!rendered.contains("sandbox_mode = \"danger-full-access\""))
    }

    @MainActor @Test func defaultCodexAgentSessionUsesOnRequestAndWorkspaceWrite() {
        let tempAppSupport = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-agent-default-sec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempAppSupport) }

        let sharedHome = CodexHomeManager(
            applicationSupportDirectory: tempAppSupport,
            workerBaseURL: URL(string: "https://api.openai.com/v1")!
        )
        let session = CodexAgentSession(title: "Default Task", homeManager: sharedHome)
        #expect(!session.usesRestrictedExecutionPolicy)
        #expect(session.executionApprovalPolicy == "on-request")
        #expect(session.executionSandboxMode == "workspace-write")

        let threadParams = session.makeThreadStartParams(
            model: "gpt-5.6-sol",
            modelProvider: "openai",
            baseInstructions: "base",
            developerInstructions: "dev"
        )
        #expect((threadParams["approvalPolicy"] as? String) == "on-request")
        #expect((threadParams["sandbox"] as? String) == "workspace-write")
        #expect((threadParams["approvalPolicy"] as? String) != "never")
        #expect((threadParams["sandbox"] as? String) != "danger-full-access")
        let threadConfig = threadParams["config"] as? [String: String]
        #expect(threadConfig?["approval_policy"] == "on-request")
        #expect(threadConfig?["sandbox_mode"] == "workspace-write")

        let turnParams = session.makeTurnStartParams(
            threadID: "thread-1",
            prompt: "Summarize changes",
            model: "gpt-5.6-sol",
            effort: "medium"
        )
        #expect((turnParams["approvalPolicy"] as? String) == "on-request")
        #expect((turnParams["sandbox"] as? String) == "workspace-write")
        #expect((turnParams["approvalPolicy"] as? String) != "never")
        #expect((turnParams["sandbox"] as? String) != "danger-full-access")
        let turnConfig = turnParams["config"] as? [String: String]
        #expect(turnConfig?["approval_policy"] == "on-request")
        #expect(turnConfig?["sandbox_mode"] == "workspace-write")
    }

    @Test func codexConfigTemplateOmitsHideFullAccessWarningForCustomProvider() {
        let rendered = ClickyCodexConfigTemplate(
            workerBaseURL: URL(string: "https://worker.example.test/openai")!
        ).render()
        #expect(rendered.contains("approval_policy = \"on-request\""))
        #expect(rendered.contains("sandbox_mode = \"workspace-write\""))
        #expect(!rendered.contains("hide_full_access_warning"))
        #expect(rendered.contains("multi_agent = true"))
    }

    @MainActor @Test func claudeAgentSDKUsesIsolatedWorkspaceAndFilteredEnvironment() {
        let workspace = ClaudeAgentSDKAPI.makeSessionWorkspaceDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let homeDir = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let tempDir = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let workspacePath = workspace.standardizedFileURL.path
        #expect(workspacePath != homeDir)
        #expect(workspacePath.hasPrefix(tempDir))

        var st = stat()
        #expect(Darwin.lstat(workspace.path, &st) == 0)
        #expect((st.st_mode & 0o777) == 0o700)

        let claudeURL = URL(fileURLWithPath: "/tmp/klick-test/claude", isDirectory: false)
        let nodeURL = URL(fileURLWithPath: "/tmp/klick-test/node", isDirectory: false)
        let bridgeURL = URL(fileURLWithPath: "/tmp/klick-test/bridge.mjs", isDirectory: false)
        let env = ClaudeAgentSDKAPI.makeBridgeEnvironment(
            claudeExecutableURL: claudeURL,
            nodeExecutableURL: nodeURL,
            bridgeScriptURL: bridgeURL,
            workingDirectory: workspace,
            model: "sonnet-5",
            maxOutputTokens: 4096,
            systemPrompt: "You are Klick.",
            parentEnvironment: [
                "PATH": "/usr/bin:/bin",
                "HOME": "/Users/tester",
                "OPENCLICKY_CLAUDE_ALLOW_DANGEROUS_PERMISSIONS": "1",
                "NODE_OPTIONS": "--require /tmp/evil.js",
                "OPENAI_API_KEY": "sk-openai-secret",
                "GOG_KEYRING_PASSWORD": "gog-secret",
                "ANTHROPIC_AUTH_TOKEN": "stale-token"
            ],
            anthropicBaseURL: "https://api.anthropic.com",
            anthropicAPIKey: "sk-ant-test",
            allowDevelopmentOverrides: false
        )
        #expect(env["OPENCLICKY_CLAUDE_ALLOW_DANGEROUS_PERMISSIONS"] == nil)
        #expect(env["NODE_OPTIONS"] == nil)
        #expect(env["OPENAI_API_KEY"] == nil)
        #expect(env["GOG_KEYRING_PASSWORD"] == nil)
        #expect(env["ANTHROPIC_AUTH_TOKEN"] == nil)
        #expect(env["OPENCLICKY_CLAUDE_EXECUTABLE"] == claudeURL.path)
        #expect(env["OPENCLICKY_CLAUDE_MODEL"] == "sonnet-5")
        #expect(env["OPENCLICKY_CLAUDE_CWD"] == workspace.path)
        #expect(env["ANTHROPIC_BASE_URL"] == "https://api.anthropic.com")
        #expect(env["ANTHROPIC_API_KEY"] == "sk-ant-test")
        #expect(env["CLAUDE_AGENT_SDK_CLIENT_APP"] == "openclicky/1.0")
    }

    @MainActor @Test func claudeBridgeScriptEnforcesDontAskAndSandbox() throws {
        guard let bridgeURL = ClaudeAgentSDKAPI.findBridgeScript() else { return }
        let script = try String(contentsOf: bridgeURL, encoding: .utf8)
        #expect(script.contains(#"permissionMode: "dontAsk""#))
        #expect(script.contains("allowDangerouslySkipPermissions: false"))
        #expect(script.contains("dangerouslyDisableSandbox: false"))
        #expect(script.contains("enabled: true"))
        #expect(script.contains("allowUnsandboxedCommands: false"))
        #expect(script.contains("disallowedTools"))
        #expect(!script.contains(#""bypassPermissions""#))
        #expect(!script.contains("allowDangerousPermissions"))
    }

    // MARK: - Finding 5: CodexProcessManager environment allowlist & secret scoping

    @Test func codexBaseEnvironmentUsesAllowlistAndExcludesSecrets() {
        let codexHome = URL(fileURLWithPath: "/tmp/klick-codex-home", isDirectory: true)
        let runtimeURL = URL(fileURLWithPath: "/tmp/klick-runtime/bin/codex", isDirectory: false)
        let parentEnv: [String: String] = [
            "PATH": "/usr/bin:/bin",
            "HOME": "/Users/tester",
            "USER": "tester",
            "TMPDIR": "/tmp",
            "LANG": "en_US.UTF-8",
            "GOG_KEYRING_PASSWORD": "super-secret-gog-password",
            "OPENAI_API_KEY": "sk-secret-openai",
            "ANTHROPIC_API_KEY": "sk-ant-secret",
            "RANDOM_SECRET": "do-not-leak"
        ]

        let env = CodexProcessManager.baseEnvironment(
            codexHome: codexHome,
            runtimeExecutableURL: runtimeURL,
            parentEnvironment: parentEnv
        )
        #expect(env["HOME"] == "/Users/tester")
        #expect(env["USER"] == "tester")
        #expect(env["TMPDIR"] == "/tmp")
        #expect(env["LANG"] == "en_US.UTF-8")
        #expect(env["CODEX_HOME"] == codexHome.path)
        #expect(env["PATH"]?.contains("/usr/bin:/bin") == true)
        #expect(env["GOG_KEYRING_PASSWORD"] == nil)
        #expect(env["GOG_KEYRING_BACKEND"] == nil)
        #expect(env["OPENAI_API_KEY"] == nil)
        #expect(env["ANTHROPIC_API_KEY"] == nil)
        #expect(env["RANDOM_SECRET"] == nil)
    }

    @Test func codexBuildEnvironmentScopesGogAndOpenAIKeyToRequiredCallers() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-env-sec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let runtimeURL = URL(fileURLWithPath: "/tmp/klick-runtime/bin/codex", isDirectory: false)
        let parentEnv: [String: String] = [
            "PATH": "/usr/bin:/bin",
            "HOME": "/Users/tester",
            "GOG_KEYRING_PASSWORD": "gog-secret-value",
            "OPENAI_API_KEY": "sk-parent-secret"
        ]

        let configFile = tempDir.appendingPathComponent("config.toml", isDirectory: false)
        try Data("preferred_auth_method = \"chatgpt\"\n".utf8).write(to: configFile)

        let chatGPTEnv = CodexProcessManager.buildEnvironment(
            codexHome: tempDir,
            runtimeExecutableURL: runtimeURL,
            includeGogEnvironment: false,
            includeOpenAIAPIKey: true,
            parentEnvironment: parentEnv,
            configuredOpenAIAPIKey: "sk-configured-key"
        )
        #expect(chatGPTEnv["GOG_KEYRING_PASSWORD"] == nil)
        #expect(chatGPTEnv["OPENAI_API_KEY"] == nil)

        try Data("preferred_auth_method = \"apikey\"\n".utf8).write(to: configFile)
        let apiKeyEnv = CodexProcessManager.buildEnvironment(
            codexHome: tempDir,
            runtimeExecutableURL: runtimeURL,
            includeGogEnvironment: true,
            includeOpenAIAPIKey: true,
            parentEnvironment: parentEnv,
            configuredOpenAIAPIKey: "sk-configured-key"
        )
        #expect(apiKeyEnv["GOG_KEYRING_PASSWORD"] == "gog-secret-value")
        #expect(apiKeyEnv["GOG_KEYRING_BACKEND"] == "file")
        #expect(apiKeyEnv["OPENAI_API_KEY"] == "sk-configured-key")
    }

    @Test func codexPointDetectorEnvironmentNeverIncludesGogSecrets() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-point-env-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let runtimeURL = URL(fileURLWithPath: "/tmp/klick-runtime/bin/codex", isDirectory: false)
        let env = CodexPointDetector.processEnvironment(
            codexHome: tempDir,
            runtimeExecutableURL: runtimeURL,
            parentEnvironment: [
                "PATH": "/usr/bin:/bin",
                "HOME": "/Users/tester",
                "GOG_KEYRING_PASSWORD": "must-not-appear",
                "ANTHROPIC_API_KEY": "must-not-appear"
            ],
            configuredOpenAIAPIKey: "sk-point-test"
        )
        #expect(env["GOG_KEYRING_PASSWORD"] == nil)
        #expect(env["GOG_KEYRING_BACKEND"] == nil)
        #expect(env["ANTHROPIC_API_KEY"] == nil)
    }

    // MARK: - Finding 6: Bundle-anchored validation for local audio Python and Piper

    @Test func validatedBundledFileURLAcceptsRegularBundledExecutableAndRejectsEscapes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-bundle-sec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleRoot = root.appendingPathComponent("Test.app", isDirectory: true)
        let outsideDir = root.appendingPathComponent("outside", isDirectory: true)
        let binDir = bundleRoot.appendingPathComponent("Contents/Resources/LocalAudioRuntime/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let bundledExec = binDir.appendingPathComponent("python", isDirectory: false)
        try Data("#!/bin/sh\n".utf8).write(to: bundledExec)
        #expect(Darwin.chmod(bundledExec.path, 0o755) == 0)

        let nonExec = binDir.appendingPathComponent("README.txt", isDirectory: false)
        try Data("info".utf8).write(to: nonExec)
        #expect(Darwin.chmod(nonExec.path, 0o644) == 0)

        let outsideExec = outsideDir.appendingPathComponent("evil", isDirectory: false)
        try Data("#!/bin/sh\n".utf8).write(to: outsideExec)
        #expect(Darwin.chmod(outsideExec.path, 0o755) == 0)

        let escapingLink = binDir.appendingPathComponent("python-link", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: escapingLink, withDestinationURL: outsideExec)

        #expect(
            AppBundleConfiguration.validatedBundledFileURL(
                at: bundledExec,
                withinBundleRoot: bundleRoot,
                requireExecutable: true
            ) == bundledExec.standardizedFileURL.resolvingSymlinksInPath()
        )
        #expect(
            AppBundleConfiguration.validatedBundledFileURL(
                at: nonExec,
                withinBundleRoot: bundleRoot,
                requireExecutable: true
            ) == nil
        )
        #expect(
            AppBundleConfiguration.validatedBundledFileURL(
                at: binDir,
                withinBundleRoot: bundleRoot,
                requireExecutable: false
            ) == nil
        )
        #expect(
            AppBundleConfiguration.validatedBundledFileURL(
                at: outsideExec,
                withinBundleRoot: bundleRoot,
                requireExecutable: true
            ) == nil
        )
        #expect(
            AppBundleConfiguration.validatedBundledFileURL(
                at: escapingLink,
                withinBundleRoot: bundleRoot,
                requireExecutable: true
            ) == nil
        )
    }

    @Test func localAudioPythonAndPiperRejectExternalPathsWhenDevOverridesDisabled() {
        #expect(AppBundleConfiguration.configuredLocalAudioPythonPathOverride(allowDevelopmentOverrides: false) == nil)
        #expect(AppBundleConfiguration.validatedLocalAudioPythonPath("/bin/sh", allowDevelopmentOverrides: false) == nil)
        #expect(AppBundleConfiguration.localAudioPythonPath(allowDevelopmentOverrides: false).isEmpty)

        if let piperURL = LocalMLXAudioTTSClient.resolvedPiperExecutableURL(allowDevelopmentOverrides: false) {
            let bundleRoot = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
            let bundlePrefix = bundleRoot.path.hasSuffix("/") ? bundleRoot.path : bundleRoot.path + "/"
            #expect(piperURL.path.hasPrefix(bundlePrefix))
        }
    }
}
