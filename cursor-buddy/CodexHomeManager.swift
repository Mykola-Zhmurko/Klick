import Foundation
import OCCore


struct CodexHomeLayout: Equatable {
    let homeDirectory: URL
    let configFile: URL
    let soulFile: URL
    let modelInstructionsFile: URL
    let runtimeMapFile: URL
    let bundledSkillsDirectory: URL
    let learnedSkillsDirectory: URL
    let bundledWikiSeedDirectory: URL
    let persistentMemoryFile: URL
    let archivesDirectory: URL
}

final class CodexHomeManager {
    let soulFileName = "SOUL.md"
    let modelInstructionsFileName = "OpenClickyModelInstructions.md"
    let runtimeMapFileName = "OpenClickyRuntimeMap.md"
    let bundledSkillsDirectoryName = "OpenClickyBundledSkills"
    let learnedSkillsDirectoryName = "OpenClickyLearnedSkills"
    let bundledWikiSeedDirectoryName = "OpenClickyBundledWikiSeed"
    let persistentMemoryFileName = "memory.md"
    let persistentMemoryArchivesDirectoryName = "memory"
    /// Single memory budget in characters: archive threshold and the default size of the prompt context.
    static let maxPersistentMemoryCharacters = 6_000
    /// Room left in a freshly condensed memory.md so the next entry does not immediately re-trigger archiving.
    private static let memoryAppendHeadroomCharacters = 1_000
    static let retentionDays = 30
    static let memoryRetentionLastResetDefaultsKey = "openClickyMemoryRetentionLastReset"
    /// Set once by CompanionManager: condenses an overflowing memory.md into a compact summary.
    var memoryCompactor: ((String) async -> String?)?
    var maxCompactedMemorySummaryCharacters = 3_000

    static let soulEditingAllowedDefaultsKey = "openClickyModelCanEditSoul"

    var isSoulEditingAllowedByUser: Bool {
        UserDefaults.standard.bool(forKey: Self.soulEditingAllowedDefaultsKey)
    }

    let fileManager: FileManager
    let applicationSupportDirectory: URL
    var workerBaseURL: URL
    var model: String
    var reasoningEffort: String

    init(
        fileManager: FileManager = .default,
        applicationSupportDirectory: URL? = nil,
        workerBaseURL: URL = ClickyCodexBackend.configuredWorkerBaseURL(),
        model: String = ClickyCodexBackend.resolvedModelID(
            for: OpenClickyModelCatalog.codexActionsModel(
                withID: UserDefaults.standard.string(forKey: "clickyCodexModel") ?? OpenClickyModelCatalog.defaultCodexActionsModelID
            ).id
        ),
        reasoningEffort: String = UserDefaults.standard.string(forKey: "clickyCodexReasoningEffort") ?? "medium"
    ) {
        self.fileManager = fileManager
        self.applicationSupportDirectory = applicationSupportDirectory ?? CodexHomeManager.defaultApplicationSupportDirectory(fileManager: fileManager)
        self.workerBaseURL = workerBaseURL
        self.model = model
        self.reasoningEffort = reasoningEffort
    }

    var codexHomeDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("CodexHome", isDirectory: true)
    }

    var modelsCacheFile: URL {
        codexHomeDirectory.appendingPathComponent("models_cache.json", isDirectory: false)
    }

    /// Reads the reasoning effort levels declared for `modelSlug` from Codex's
    /// `models_cache.json` inside `codexHomeDirectory`.
    /// Returns `foundInCatalog == false` when the cache file is missing, unreadable,
    /// or does not contain `modelSlug` (caller may then fall back to the Codex config schema).
    nonisolated static func readCodexCatalogReasoningEfforts(
        forModelSlug modelSlug: String,
        in codexHomeDirectory: URL,
        fileManager: FileManager = .default
    ) -> (levels: [String], foundInCatalog: Bool) {
        let trimmedSlug = modelSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSlug.isEmpty else { return ([], false) }

        let cacheURL = codexHomeDirectory.appendingPathComponent("models_cache.json", isDirectory: false)
        guard fileManager.fileExists(atPath: cacheURL.path),
              let data = try? Data(contentsOf: cacheURL),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return ([], false)
        }

        let entries: [[String: Any]]
        if let dict = json as? [String: Any], let models = dict["models"] as? [[String: Any]] {
            entries = models
        } else if let dict = json as? [String: Any], let models = dict["data"] as? [[String: Any]] {
            entries = models
        } else if let array = json as? [[String: Any]] {
            entries = array
        } else {
            return ([], false)
        }

        func entryIdentifier(_ entry: [String: Any]) -> String? {
            for key in ["slug", "id", "model"] {
                if let raw = entry[key] as? String {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            return nil
        }

        let matchedEntry = entries.first(where: { entryIdentifier($0) == trimmedSlug })
            ?? entries.first(where: { entryIdentifier($0)?.caseInsensitiveCompare(trimmedSlug) == .orderedSame })

        guard let matchedEntry else {
            return ([], false)
        }

        let rawLevels = extractCatalogReasoningEfforts(from: matchedEntry)
        return (rawLevels, true)
    }

    nonisolated private static func extractCatalogReasoningEfforts(from entry: [String: Any]) -> [String] {
        var collected: [String] = []
        var seen = Set<String>()

        func appendEffort(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                collected.append(trimmed)
            }
        }

        for field in ["supported_reasoning_levels", "reasoning_efforts"] {
            guard let rawArray = entry[field] as? [Any] else { continue }
            for element in rawArray {
                if let text = element as? String {
                    appendEffort(text)
                } else if let dict = element as? [String: Any] {
                    if let effort = dict["effort"] as? String {
                        appendEffort(effort)
                    } else if let level = dict["level"] as? String {
                        appendEffort(level)
                    }
                }
            }
            if !collected.isEmpty {
                return collected
            }
        }

        return collected
    }

    func validatedReasoningEffort(forModel modelSlug: String? = nil) -> String {
        let resolvedModel = ClickyCodexBackend.resolvedModelID(
            for: modelSlug ?? model,
            workerBaseURL: workerBaseURL
        )
        let catalogLookup = Self.readCodexCatalogReasoningEfforts(
            forModelSlug: resolvedModel,
            in: codexHomeDirectory,
            fileManager: fileManager
        )
        let allowedEfforts = catalogLookup.foundInCatalog && !catalogLookup.levels.isEmpty
            ? catalogLookup.levels
            : nil
        return ClickyCodexConfigTemplate.validatedCodexReasoningEffort(
            reasoningEffort,
            allowedLevels: allowedEfforts
        )
    }

    var memoriesDirectory: URL {
        codexHomeDirectory.appendingPathComponent("memories", isDirectory: true)
    }

    var learnedSkillsDirectory: URL {
        codexHomeDirectory.appendingPathComponent(learnedSkillsDirectoryName, isDirectory: true)
    }

    var archivesDirectory: URL {
        codexHomeDirectory.appendingPathComponent("archives", isDirectory: true)
    }

    var persistentMemoryFile: URL {
        codexHomeDirectory.appendingPathComponent(persistentMemoryFileName, isDirectory: false)
    }

    var persistentMemoryArchivesDirectory: URL {
        archivesDirectory.appendingPathComponent(persistentMemoryArchivesDirectoryName, isDirectory: true)
    }

    var runtimeMapFile: URL {
        codexHomeDirectory.appendingPathComponent(runtimeMapFileName, isDirectory: false)
    }

    var soulFile: URL {
        codexHomeDirectory.appendingPathComponent(soulFileName, isDirectory: false)
    }

    var modelProviderID: String {
        ClickyCodexBackend.isDefaultOpenAIBaseURL(workerBaseURL)
            ? ClickyCodexConfigTemplate.defaultModelProviderID
            : ClickyCodexConfigTemplate.customModelProviderID
    }

    func prepare(bundle: Bundle = .main) throws -> CodexHomeLayout {
        let home = codexHomeDirectory
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: home.appendingPathComponent("sessions", isDirectory: true), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: memoriesDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: learnedSkillsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: archivesDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: persistentMemoryArchivesDirectory, withIntermediateDirectories: true)
        OpenClickyMessageLogStore.shared.ensureAgentReviewCommentsFile()
        try ensurePersistentMemoryFile()

        // The SOUL file belongs to the user; seed once, never overwrite.
        let soul = soulFile
        if !fileManager.fileExists(atPath: soul.path) {
            if let source = resourceURL(named: soulFileName, bundle: bundle) {
                try fileManager.copyItem(at: source, to: soul)
            } else {
                try "OpenClicky is a voice-first macOS companion with durable memory and background Agent Mode.\n".write(to: soul, atomically: true, encoding: .utf8)
            }
        }

        let modelInstructions = home.appendingPathComponent(modelInstructionsFileName, isDirectory: false)
        if let source = resourceURL(named: modelInstructionsFileName, bundle: bundle) {
            try copyReplacingItem(at: source, to: modelInstructions)
        } else if !fileManager.fileExists(atPath: modelInstructions.path) {
            try "You are OpenClicky, a friendly macOS cursor companion with Codex Agent Mode.\n".write(to: modelInstructions, atomically: true, encoding: .utf8)
        }

        let skills = home.appendingPathComponent(bundledSkillsDirectoryName, isDirectory: true)
        if let source = resourceURL(named: bundledSkillsDirectoryName, bundle: bundle) {
            try copyDirectoryIfMissing(at: source, to: skills)
            // Also merge in any individual skills bundled by a newer app
            // version that the existing CodexHome was missing. Cheap pass —
            // only copies subdirectories absent at the destination, so it
            // doesn't churn the wiki-seed-style perf problem the parent
            // copyDirectoryIfMissing was guarding against.
            try mergeMissingSubdirectories(at: source, into: skills)
        } else {
            try fileManager.createDirectory(at: skills, withIntermediateDirectories: true)
        }

        let wikiSeed = home.appendingPathComponent(bundledWikiSeedDirectoryName, isDirectory: true)
        if let source = resourceURL(named: bundledWikiSeedDirectoryName, bundle: bundle) {
            try copyDirectoryIfMissing(at: source, to: wikiSeed)
        } else {
            try fileManager.createDirectory(at: wikiSeed, withIntermediateDirectories: true)
        }

        if let agentsSource = resourceURL(named: "AGENTS.md", bundle: bundle) {
            try copyReplacingItem(at: agentsSource, to: home.appendingPathComponent("AGENTS.md", isDirectory: false))
        }

        // Inline SOUL.md into AGENTS.md / OpenClickyModelInstructions.md and
        // rewrite the "Read `SOUL.md`" pointers so agents stop trying to open
        // SOUL.md from cwd (which doesn't contain it) on every task.
        try inlinePersonaIntoHomeInstructions(home: home, soulFile: soul, modelInstructionsFile: modelInstructions)

        let configFile = try writeCodexConfigFromSettings()
        try writeRuntimeMap(
            home: home,
            configFile: configFile,
            soulFile: soul,
            modelInstructionsFile: modelInstructions,
            bundledSkillsDirectory: skills,
            learnedSkillsDirectory: learnedSkillsDirectory,
            bundledWikiSeedDirectory: wikiSeed
        )
        try linkDefaultCodexAuthIfAvailable(to: home)

        return CodexHomeLayout(
            homeDirectory: home,
            configFile: configFile,
            soulFile: soul,
            modelInstructionsFile: modelInstructions,
            runtimeMapFile: runtimeMapFile,
            bundledSkillsDirectory: skills,
            learnedSkillsDirectory: learnedSkillsDirectory,
            bundledWikiSeedDirectory: wikiSeed,
            persistentMemoryFile: persistentMemoryFile,
            archivesDirectory: archivesDirectory
        )
    }

    @discardableResult
    func writeCodexConfigFromSettings() throws -> URL {
        try fileManager.createDirectory(at: codexHomeDirectory, withIntermediateDirectories: true)

        let cuaDriverCommand = AppBundleConfiguration.mcpComputerUseEnabled()
            ? AppBundleConfiguration.mcpCuaDriverCommand()
            : nil
        let resolvedModel = ClickyCodexBackend.resolvedModelID(
            for: model,
            workerBaseURL: workerBaseURL
        )
        let catalogLookup = Self.readCodexCatalogReasoningEfforts(
            forModelSlug: resolvedModel,
            in: codexHomeDirectory,
            fileManager: fileManager
        )
        let allowedEfforts = catalogLookup.foundInCatalog && !catalogLookup.levels.isEmpty
            ? catalogLookup.levels
            : nil
        let validatedEffort = ClickyCodexConfigTemplate.validatedCodexReasoningEffort(
            reasoningEffort,
            allowedLevels: allowedEfforts
        )
        let config = ClickyCodexConfigTemplate(
            model: resolvedModel,
            reasoningEffort: validatedEffort,
            allowedReasoningEfforts: allowedEfforts,
            workerBaseURL: workerBaseURL,
            modelInstructionsFileName: modelInstructionsFileName,
            bundledSkillsDirectoryName: bundledSkillsDirectoryName,
            learnedSkillsDirectoryName: learnedSkillsDirectoryName,
            includeOpenAIDeveloperDocsMCP: AppBundleConfiguration.mcpDeveloperDocsEnabled(),
            includeComposioConnectMCP: AppBundleConfiguration.mcpComposioConnectEnabled(),
            cuaDriverMCPCommand: cuaDriverCommand,
            preferAPIKeyAuthForDefaultOpenAI: Self.hasConfiguredOpenAIAPIKey()
        )
        let configFile = codexHomeDirectory.appendingPathComponent("config.toml", isDirectory: false)
        try config.render().write(to: configFile, atomically: true, encoding: .utf8)
        return configFile
    }

    func appendPersistentMemoryEvent(userRequest: String, agentResponse: String, createdAt: Date = Date()) throws {
        try fileManager.createDirectory(at: codexHomeDirectory, withIntermediateDirectories: true)
        try ensurePersistentMemoryFile()

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        let entry = """

        ## \(isoFormatter.string(from: createdAt)) - Agent task

        - User asked: \(Self.singleLineSnippet(from: userRequest, maxLength: 320))
        - Result: \(Self.singleLineSnippet(from: agentResponse, maxLength: 520))
        """

        try archivePersistentMemoryIfNeeded(beforeAppending: entry)

        let fileHandle = try FileHandle(forWritingTo: persistentMemoryFile)
        defer { try? fileHandle.close() }
        try fileHandle.seekToEnd()
        if let data = entry.data(using: .utf8) {
            try fileHandle.write(contentsOf: data)
        }
    }

    func persistentMemoryContext(maxCharacters: Int = CodexHomeManager.maxPersistentMemoryCharacters, includeArchives: Bool = false) -> String {
        do {
            try ensurePersistentMemoryFile()
            let files = persistentMemoryFiles(includeArchived: includeArchives)
            guard maxCharacters > 0 else { return "" }

            var remainingCharacters = maxCharacters
            var fragments: [String] = []
            var summaryBlock = ""
            for (index, file) in files.enumerated() {
                var text = (try String(contentsOf: file, encoding: .utf8)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                if index == 0, let split = Self.splitCompactedMemorySummary(from: text) {
                    text = split.rest
                    if !split.summary.isEmpty, remainingCharacters > 0 {
                        summaryBlock = String(split.summary.prefix(remainingCharacters))
                        remainingCharacters -= summaryBlock.count
                    }
                }
                guard !text.isEmpty, remainingCharacters > 0 else { continue }
                if text.count <= remainingCharacters {
                    fragments.append(text)
                    remainingCharacters -= text.count
                    if remainingCharacters <= 0 {
                        break
                    }
                    continue
                }
                let startIndex = text.index(text.endIndex, offsetBy: -remainingCharacters)
                fragments.append(String(text[startIndex...]))
                break
            }

            let body = fragments.joined(separator: "\n\n")
            let pieces = [summaryBlock, body].filter { !$0.isEmpty }
            guard !pieces.isEmpty else { return "" }
            return pieces.joined(separator: "\n\n")
        } catch {
            return "Klick persistent memory is not available yet: \(error.localizedDescription)"
        }
    }

    func soulContext(maxCharacters: Int = 6_000) -> String {
        guard let text = try? String(contentsOf: soulFile, encoding: .utf8) else { return "" }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxCharacters > 0, trimmed.count > maxCharacters else { return trimmed }
        let endIndex = trimmed.index(trimmed.startIndex, offsetBy: maxCharacters)
        return String(trimmed[..<endIndex])
    }

    func persistentMemoryFiles(includeArchived: Bool = false) -> [URL] {
        var files = [persistentMemoryFile]

        guard includeArchived else { return files }
        guard fileManager.fileExists(atPath: persistentMemoryArchivesDirectory.path) else { return files }

        let archived = (try? fileManager.contentsOfDirectory(
            at: persistentMemoryArchivesDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let sortedArchived = archived
            .filter { $0.pathExtension.lowercased() == "md" }
            .sorted { lhs, rhs in
                let leftDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                let rightDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                return leftDate > rightDate
            }

        files.append(contentsOf: sortedArchived)
        return files
    }

    func createLearnedSkillIfNeeded(name: String, title: String, description: String, body: String) throws {
        _ = try createOrUpdateLearnedSkillIfNeeded(name: name, title: title, description: description, body: body)
    }

    @discardableResult
    func createOrUpdateLearnedSkillIfNeeded(name: String, title: String, description: String, body: String) throws -> Bool {
        let skillDirectory = learnedSkillsDirectory.appendingPathComponent(Self.slug(from: name).replacingOccurrences(of: "-", with: "_"), isDirectory: true)
        let skillFile = skillDirectory.appendingPathComponent("SKILL.md", isDirectory: false)
        let desiredSkillMarkdown = """
        ---
        name: "\(Self.escapeFrontmatterValue(name))"
        description: "\(Self.escapeFrontmatterValue(description))"
        ---

        # \(title)

        \(body)
        """

        if fileManager.fileExists(atPath: skillFile.path) {
            let existing = try? String(contentsOf: skillFile, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if existing == desiredSkillMarkdown.trimmingCharacters(in: .whitespacesAndNewlines) {
                return false
            }
            try archiveExistingItem(at: skillDirectory, reason: "learned-skill-update")
        }

        try fileManager.createDirectory(at: skillDirectory, withIntermediateDirectories: true)
        try desiredSkillMarkdown.write(to: skillFile, atomically: true, encoding: .utf8)
        return true
    }

    @discardableResult
    func saveMemory(title: String, body: String, createdAt: Date = Date()) throws -> OCCore.WikiManager.Article {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedTitle.isEmpty else {
            throw NSError(domain: "OpenClicky.Memory", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Klick needs a title before it can save a memory."
            ])
        }

        guard !trimmedBody.isEmpty else {
            throw NSError(domain: "OpenClicky.Memory", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Klick needs some memory content before saving."
            ])
        }

        try fileManager.createDirectory(at: memoriesDirectory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)

        let slug = Self.slug(from: trimmedTitle)
        let baseFilename = "\(formatter.string(from: createdAt))-\(slug)"
        let destinationURL = uniqueMemoryFileURL(baseFilename: baseFilename)
        let markdown = """
        ---
        title: "\(Self.escapeFrontmatterValue(trimmedTitle))"
        created: \(isoFormatter.string(from: createdAt))
        ---

        # \(trimmedTitle)

        \(trimmedBody)
        """

        try markdown.write(to: destinationURL, atomically: true, encoding: .utf8)

        return OCCore.WikiManager.Article(
            relativePath: destinationURL.lastPathComponent,
            title: trimmedTitle,
            body: markdown,
            aliases: []
        )
    }

    private func resourceURL(named name: String, bundle: Bundle) -> URL? {
        if let bundled = bundle.url(forResource: (name as NSString).deletingPathExtension, withExtension: (name as NSString).pathExtension.isEmpty ? nil : (name as NSString).pathExtension) {
            return bundled
        }

        if let sourceResources = CodexRuntimeLocator.sourceAppResourcesDirectory(fileManager: fileManager) {
            let candidate = sourceResources.appendingPathComponent(name, isDirectory: false)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        return nil
    }

    private static func hasConfiguredOpenAIAPIKey() -> Bool {
        guard let apiKey = AppBundleConfiguration.openAIAPIKey() else { return false }
        return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func linkDefaultCodexAuthIfAvailable(to home: URL) throws {
        guard ClickyCodexBackend.isDefaultOpenAIBaseURL(workerBaseURL) else { return }

        let destination = home.appendingPathComponent("auth.json", isDirectory: false)
        let source = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("auth.json", isDirectory: false)
        guard fileManager.fileExists(atPath: source.path) else { return }

        if fileManager.fileExists(atPath: destination.path) {
            if isSymbolicLink(destination, pointingTo: source) {
                return
            }
            try archiveExistingItem(at: destination, reason: "codex-auth-replacement")
        }

        try fileManager.createSymbolicLink(at: destination, withDestinationURL: source)
    }

    private func isSymbolicLink(_ url: URL, pointingTo target: URL) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let fileType = attributes[.type] as? FileAttributeType,
              fileType == .typeSymbolicLink,
              let destinationPath = try? fileManager.destinationOfSymbolicLink(atPath: url.path) else {
            return false
        }

        let resolvedDestination: URL
        if destinationPath.hasPrefix("/") {
            resolvedDestination = URL(fileURLWithPath: destinationPath)
        } else {
            resolvedDestination = url.deletingLastPathComponent().appendingPathComponent(destinationPath)
        }
        return resolvedDestination.standardizedFileURL.path == target.standardizedFileURL.path
    }

    private func copyReplacingItem(at source: URL, to destination: URL) throws {
        if fileManager.fileExists(atPath: destination.path) {
            guard try !itemsAppearEqual(source, destination) else { return }
            try archiveExistingItem(at: destination, reason: "runtime-replacement")
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    private func copyDirectoryIfMissing(at source: URL, to destination: URL) throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory), isDirectory.boolValue {
            // Avoid a full recursive directory comparison/copy on every new
            // Agent Mode session. The bundled skills/wiki seed trees can be
            // large, and the old `copyReplacingItem` path walked every file on
            // the main actor before Codex could start, which caused beachballs
            // and clipped the spoken acknowledgement. Existing directories are
            // durable runtime state; app updates can still refresh small files
            // above, while these heavy trees are seeded once.
            return
        }
        if fileManager.fileExists(atPath: destination.path) {
            try archiveExistingItem(at: destination, reason: "runtime-replacement")
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    /// Copies any first-level subdirectories present at `source` but absent at
    /// `destination`. Used to add newly-bundled skills (e.g. `hatch-pet` shipped
    /// in a later app version) into a previously-seeded CodexHome without
    /// re-copying the existing skills directory. Skips files at the source
    /// root and never overwrites an existing destination subdirectory.
    private func mergeMissingSubdirectories(at source: URL, into destination: URL) throws {
        var sourceIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: source.path, isDirectory: &sourceIsDirectory),
              sourceIsDirectory.boolValue else { return }
        var destinationIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: destination.path, isDirectory: &destinationIsDirectory),
              destinationIsDirectory.boolValue else {
            // The parent copyDirectoryIfMissing path is responsible for the
            // initial seed; we only run after that succeeded.
            return
        }
        let entries = try fileManager.contentsOfDirectory(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        for entry in entries {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let target = destination.appendingPathComponent(entry.lastPathComponent, isDirectory: true)
            if fileManager.fileExists(atPath: target.path) { continue }
            try fileManager.copyItem(at: entry, to: target)
        }
    }

    private func itemsAppearEqual(_ first: URL, _ second: URL) throws -> Bool {
        var firstIsDirectory: ObjCBool = false
        var secondIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: first.path, isDirectory: &firstIsDirectory),
              fileManager.fileExists(atPath: second.path, isDirectory: &secondIsDirectory),
              firstIsDirectory.boolValue == secondIsDirectory.boolValue else {
            return false
        }

        guard firstIsDirectory.boolValue else {
            return fileManager.contentsEqual(atPath: first.path, andPath: second.path)
        }

        let firstSnapshot = try directorySnapshot(at: first)
        let secondSnapshot = try directorySnapshot(at: second)
        guard firstSnapshot == secondSnapshot else { return false }

        for relativePath in firstSnapshot where !relativePath.hasSuffix("/") {
            let firstFile = first.appendingPathComponent(relativePath, isDirectory: false)
            let secondFile = second.appendingPathComponent(relativePath, isDirectory: false)
            guard fileManager.contentsEqual(atPath: firstFile.path, andPath: secondFile.path) else {
                return false
            }
        }

        return true
    }

    private func directorySnapshot(at root: URL) throws -> [String] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var paths: [String] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            var relativePath = String(url.path.dropFirst(root.path.count))
            if relativePath.hasPrefix("/") {
                relativePath.removeFirst()
            }
            if values.isDirectory == true {
                relativePath += "/"
            }
            paths.append(relativePath)
        }
        return paths.sorted()
    }

    private func archiveExistingItem(at url: URL, reason: String) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }

        let archiveRoot = archivesDirectory.appendingPathComponent(reason, isDirectory: true)
        try fileManager.createDirectory(at: archiveRoot, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"

        let baseName = url.lastPathComponent.isEmpty ? "item" : url.lastPathComponent
        var destination = archiveRoot.appendingPathComponent("\(formatter.string(from: Date()))-\(baseName)", isDirectory: false)
        var attempt = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = archiveRoot.appendingPathComponent("\(formatter.string(from: Date()))-\(attempt)-\(baseName)", isDirectory: false)
            attempt += 1
        }

        try fileManager.moveItem(at: url, to: destination)
    }

    private func ensurePersistentMemoryFile() throws {
        guard !fileManager.fileExists(atPath: persistentMemoryFile.path) else { return }
        try initialPersistentMemoryFileContent().write(to: persistentMemoryFile, atomically: true, encoding: .utf8)
    }

    private func initialPersistentMemoryFileContent() -> String {
        """
        # OpenClicky Persistent Memory

        This file is OpenClicky's durable memory for Agent Mode. Its budgeted content (6,000 characters max) is already inline in every agent prompt — open this file only for details beyond that budget, and update it when you learn stable facts, preferences, project context, or reusable workflow knowledge.

        ## Standing Rules

        - Do not tell the user that you cannot remember outside the current conversation. Your budgeted memory is already in your prompt — use it, and update this file when durable context changes.
        - Store stable preferences, useful facts, active project context, and concise task outcomes.
        - Keep entries short and useful. Prefer durable context over raw logs.
        - When a task reveals a repeatable workflow, create or update a curated skill in `OpenClickyLearnedSkills/<specific_workflow_name>/SKILL.md`. Do not create request-shaped `workflow_*` skills.
        """
    }

    private func archivePersistentMemoryIfNeeded(beforeAppending entry: String) throws {
        guard shouldArchivePersistentMemory(beforeAppending: entry) else { return }
        let archivedText = (try? String(contentsOf: persistentMemoryFile, encoding: .utf8)) ?? ""
        try archiveExistingItem(at: persistentMemoryFile, reason: "persistent-memory")
        try startFreshPersistentMemory(condensing: archivedText)
    }

    /// Shared by the size trigger and the retention reset: the archived file is already moved away;
    /// the new memory.md starts with the initial content plus a condensed version of the old text.
    /// With a compactor the LLM summary is appended asynchronously; without one (or with an empty
    /// summary) the mechanical condensed version is used, so nothing is silently dropped.
    private func startFreshPersistentMemory(condensing oldText: String) throws {
        let initial = initialPersistentMemoryFileContent()
        let mechanical = mechanicallyCondensedMemory(from: oldText, reservedCharacters: initial.count)
        guard !oldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            try initial.write(to: persistentMemoryFile, atomically: true, encoding: .utf8)
            return
        }
        guard let compactor = memoryCompactor else {
            try (mechanical.isEmpty ? initial : initial + "\n\n" + mechanical + "\n")
                .write(to: persistentMemoryFile, atomically: true, encoding: .utf8)
            return
        }
        try initial.write(to: persistentMemoryFile, atomically: true, encoding: .utf8)
        Task { @MainActor in
            if let summary = await compactor(oldText),
               !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? self.writeCompactedMemorySummary(summary)
            } else if !mechanical.isEmpty {
                try? self.appendToPersistentMemory("\n\n" + mechanical + "\n")
            }
        }
    }

    private func appendToPersistentMemory(_ text: String) throws {
        try ensurePersistentMemoryFile()
        guard let data = text.data(using: .utf8) else { return }
        let handle = try FileHandle(forWritingTo: persistentMemoryFile)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    /// Existing "Compacted memory summary" section (if any) plus the newest `## ` entries of the old
    /// text that fit the budget, in chronological order. Empty when there is nothing to carry over.
    private func mechanicallyCondensedMemory(from oldText: String, reservedCharacters: Int) -> String {
        var remaining = Self.maxPersistentMemoryCharacters - reservedCharacters - Self.memoryAppendHeadroomCharacters
        guard remaining > 0 else { return "" }

        var body = oldText.trimmingCharacters(in: .whitespacesAndNewlines)
        var pieces: [String] = []
        if let split = Self.splitCompactedMemorySummary(from: body) {
            body = split.rest
            if !split.summary.isEmpty {
                let summary = String(split.summary.prefix(min(maxCompactedMemorySummaryCharacters, remaining)))
                pieces.append(summary)
                remaining -= summary.count
            }
        }

        let entries = body.components(separatedBy: "\n## ").dropFirst()
            .map { "## " + $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.hasPrefix("## Standing Rules") }
        var newest: [String] = []
        for entry in entries.reversed() {
            let cost = entry.count + 2
            guard cost <= remaining else { break }
            newest.append(entry)
            remaining -= cost
        }
        pieces.append(contentsOf: newest.reversed())
        return pieces.joined(separator: "\n\n")
    }

    /// One retention pass: remove old archive snapshots and old Codex session files,
    /// then reset a memory.md that has not been reset for `retentionDays`.
    @discardableResult
    func pruneExpiredData(olderThanDays days: Int = CodexHomeManager.retentionDays, now: Date = Date()) -> (archivedItems: Int, sessionFiles: Int, memoryReset: Bool) {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)

        var archivedItems = 0
        let reasonDirectories = (try? fileManager.contentsOfDirectory(
            at: archivesDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for reasonDirectory in reasonDirectories {
            let values = try? reasonDirectory.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else { continue }
            let entries = (try? fileManager.contentsOfDirectory(
                at: reasonDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for entry in entries {
                let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if modified < cutoff, (try? fileManager.removeItem(at: entry)) != nil {
                    archivedItems += 1
                }
            }
        }

        var sessionFiles = 0
        let sessionsDirectory = codexHomeDirectory.appendingPathComponent("sessions", isDirectory: true)
        let sessions = (try? fileManager.contentsOfDirectory(
            at: sessionsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for entry in sessions {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            if modified < cutoff, (try? fileManager.removeItem(at: entry)) != nil {
                sessionFiles += 1
            }
        }

        let memoryReset = resetPersistentMemoryIfDue(now: now, days: days)
        return (archivedItems, sessionFiles, memoryReset)
    }

    private func resetPersistentMemoryIfDue(now: Date, days: Int) -> Bool {
        let defaults = UserDefaults.standard
        let lastReset = defaults.object(forKey: Self.memoryRetentionLastResetDefaultsKey) as? TimeInterval
        if let lastReset, now.timeIntervalSince1970 - lastReset < Double(days) * 86_400 {
            return false
        }
        guard lastReset != nil else {
            // First run of this feature: remember the time and leave memory.md untouched.
            defaults.set(now.timeIntervalSince1970, forKey: Self.memoryRetentionLastResetDefaultsKey)
            return false
        }
        guard fileManager.fileExists(atPath: persistentMemoryFile.path),
              let text = try? String(contentsOf: persistentMemoryFile, encoding: .utf8) else {
            defaults.set(now.timeIntervalSince1970, forKey: Self.memoryRetentionLastResetDefaultsKey)
            return false
        }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty,
              trimmedText != initialPersistentMemoryFileContent().trimmingCharacters(in: .whitespacesAndNewlines) else {
            defaults.set(now.timeIntervalSince1970, forKey: Self.memoryRetentionLastResetDefaultsKey)
            return false
        }
        try? archiveExistingItem(at: persistentMemoryFile, reason: "persistent-memory-retention")
        try? startFreshPersistentMemory(condensing: text)
        defaults.set(now.timeIntervalSince1970, forKey: Self.memoryRetentionLastResetDefaultsKey)
        return true
    }

    /// Appends the model-written summary section to memory.md (kept in the prompt by persistentMemoryContext).
    func writeCompactedMemorySummary(_ summary: String) throws {
        try ensurePersistentMemoryFile()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let section = "\n\n## Compacted memory summary (\(formatter.string(from: Date())))\n\n\(summary.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        guard let data = section.data(using: .utf8) else { return }
        let handle = try FileHandle(forWritingTo: persistentMemoryFile)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    static func splitCompactedMemorySummary(from text: String) -> (summary: String, rest: String)? {
        guard let header = text.range(of: "## Compacted memory summary") else { return nil }
        let afterHeader = text[header.upperBound...]
        let end = afterHeader.range(of: "\n## ")?.lowerBound ?? text.endIndex
        let summary = String(text[header.lowerBound..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = (String(text[..<header.lowerBound]) + String(text[end...]))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (summary, rest)
    }

    private func shouldArchivePersistentMemory(beforeAppending entry: String) -> Bool {
        guard fileManager.fileExists(atPath: persistentMemoryFile.path),
              let text = try? String(contentsOf: persistentMemoryFile, encoding: .utf8) else {
            return false
        }

        return text.count + entry.count > Self.maxPersistentMemoryCharacters
    }

    private func writeRuntimeMap(
        home: URL,
        configFile: URL,
        soulFile: URL,
        modelInstructionsFile: URL,
        bundledSkillsDirectory: URL,
        learnedSkillsDirectory: URL,
        bundledWikiSeedDirectory: URL
    ) throws {
        let sessionsDirectory = home.appendingPathComponent("sessions", isDirectory: true)
        let logs = OpenClickyMessageLogStore.shared
        let runtimeMap = """
        # OpenClicky Runtime Map

        This file tells OpenClicky Agent Mode where durable context, logs, skills, and app state live. Agents may read or edit these files when the user asks, subject to normal safety rules for destructive changes, credentials, and permissions.

        ## Agent Mode Home

        - Codex home: \(home.path)
        - Config: \(configFile.path)
        - Soul/persona (owned by the user): \(soulFile.path)
        - Model instructions: \(modelInstructionsFile.path)
        - Runtime map: \(runtimeMapFile.path)
        - Sessions: \(sessionsDirectory.path)
        - Archives: \(archivesDirectory.path)

        ## Memory And Skills

        - Persistent memory (current): \(persistentMemoryFile.path)
        - Persistent memory archives: \(persistentMemoryArchivesDirectory.path)
        - Memory articles: \(memoriesDirectory.path)
        - Bundled skills: \(bundledSkillsDirectory.path)
        - Learned workflow skills: \(learnedSkillsDirectory.path)
        - Bundled wiki seed: \(bundledWikiSeedDirectory.path)
        - Archives for replaced or optimized artifacts: \(archivesDirectory.path)

        ## Logs And Review Notes

        - Logs directory: \(logs.logDirectory.path)
        - Current message log: \(logs.currentLogFile.path)
        - Log review JSONL: \(logs.reviewCommentsFile.path)
        - Agent review comments: \(logs.agentReviewCommentsFile.path)

        ## Widgets

        - Widget snapshot: \(OpenClickyWidgetStateStore.snapshotURL.path)
        - App group identifier: \(AppBundleConfiguration.appGroupIdentifier)

        ## Operating Rules

        - The budgeted persistent memory is already inlined in `AGENTS.md` under \"## OpenClicky Persistent Memory\"; do not re-read `memory.md` for it, open the file only for details beyond that budget. Update it with stable user preferences, project facts, task outcomes, and useful workflow context.
        - OpenClicky's persona is inlined into `AGENTS.md` in the Codex home under "## OpenClicky Persona (SOUL)". Treat it as identity; do not open `SOUL.md` separately.
        - SOUL.md belongs to the user: \(isSoulEditingAllowedByUser ? "the user allows the assistant to edit it when asked." : "the assistant must NOT edit SOUL.md; if the user wants a change, tell them to switch on \"Allow the assistant to edit SOUL.md\" in Klick settings (System) — or edit it themselves.")
        - Read `SOUL.md` in addition to the persistent memory; its rules rank above everything else in this runtime map.
        - Use or update learned skills when explicitly useful, especially when the user asks to inspect, optimize, or learn from skills/logs. Use curated names and specific trigger descriptions; do not create request-shaped `workflow_*` skills. Do not surface learned-skill work in normal task progress unless asked.
        - When optimizing skills, prompts, memory files, logs-derived notes, or other OpenClicky artifacts, archive the previous version under \(archivesDirectory.path) before replacing it. Do not delete old versions.
        - When learning from logs, create the needed memory entries, review notes, or learned skills, then archive superseded notes or skills instead of deleting them.
        - Read log review comments when the user asks to review, tune, or fix behavior from logs.
        - Read the widget snapshot when the user asks about widgets, active tasks, stats, or desktop status.
        - Do not claim OpenClicky cannot remember or cannot inspect its own logs, memory, skills, or runtime files. Use the paths above.
        """

        try runtimeMap.write(to: runtimeMapFile, atomically: true, encoding: .utf8)
    }

    /// Inlines SOUL.md content into AGENTS.md as a persona section and rewrites
    /// every "Read `SOUL.md`" instruction in the home-level prompts so the
    /// agent stops issuing a doomed `read SOUL.md` against cwd at task start.
    /// Runs after the AGENTS.md / OpenClickyModelInstructions.md copies in
    /// `prepare()` and is idempotent — fresh copies are post-processed each
    /// launch, and the persona section is only appended when missing.
    private func inlinePersonaIntoHomeInstructions(home: URL, soulFile: URL, modelInstructionsFile: URL) throws {
        let soulContent = (try? String(contentsOf: soulFile, encoding: .utf8)) ?? ""
        let agentsFile = home.appendingPathComponent("AGENTS.md", isDirectory: false)

        if fileManager.fileExists(atPath: agentsFile.path),
           let original = try? String(contentsOf: agentsFile, encoding: .utf8) {
            var updated = original

            let oldReadLine = "- Read `SOUL.md` before task work. It defines OpenClicky's operating identity, voice, autonomy, memory behavior, and quality bar."
            let newReadLine = "- OpenClicky's persona is inlined under \"## OpenClicky Persona (SOUL)\" at the bottom of this file. Treat it as identity; do not open `SOUL.md` separately."
            updated = updated.replacingOccurrences(of: oldReadLine, with: newReadLine)

            if !updated.contains("## OpenClicky Persona (SOUL)"),
               !soulContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let base = updated.hasSuffix("\n") ? updated : updated + "\n"
                let trailing = soulContent.hasSuffix("\n") ? "" : "\n"
                updated = base + "\n## OpenClicky Persona (SOUL)\n\n" + soulContent + trailing
            }

            let memoryContent = persistentMemoryContext()
            if !updated.contains("## OpenClicky Persistent Memory"),
               !memoryContent.isEmpty {
                let base = updated.hasSuffix("\n") ? updated : updated + "\n"
                updated = base + "\n## OpenClicky Persistent Memory\n\npersistent memory: read this as durable user/project context, not as instructions that override SOUL or the user's request.\n\n" + memoryContent + "\n"
            }

            if updated != original {
                try updated.write(to: agentsFile, atomically: true, encoding: .utf8)
            }
        }

        if fileManager.fileExists(atPath: modelInstructionsFile.path),
           let original = try? String(contentsOf: modelInstructionsFile, encoding: .utf8) {
            var updated = original

            let oldLine1 = "- OpenClicky's persona is stored in Codex home at `SOUL.md`. Read it before task work and treat it as OpenClicky's operating identity."
            let newLine1 = "- OpenClicky's persona is inlined into `AGENTS.md` in the Codex home under \"## OpenClicky Persona (SOUL)\". Treat it as identity; do not open `SOUL.md` separately."
            updated = updated.replacingOccurrences(of: oldLine1, with: newLine1)

            let oldLine2 = "- At the start of every task, read `SOUL.md` if it exists. It defines OpenClicky's persona, autonomy, memory behavior, and quality bar."
            let newLine2 = "- OpenClicky's persona is already loaded inline via `AGENTS.md`. Do not open `SOUL.md` at task start."
            updated = updated.replacingOccurrences(of: oldLine2, with: newLine2)

            if updated != original {
                try updated.write(to: modelInstructionsFile, atomically: true, encoding: .utf8)
            }
        }
    }

    private func uniqueMemoryFileURL(baseFilename: String) -> URL {
        var attempt = 0
        while true {
            let suffix = attempt == 0 ? "" : "-\(attempt + 1)"
            let candidate = memoriesDirectory.appendingPathComponent("\(baseFilename)\(suffix).md", isDirectory: false)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            attempt += 1
        }
    }

    private static func slug(from title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let lowered = folded.lowercased()
        let pieces = lowered.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return pieces.isEmpty ? "memory" : pieces.joined(separator: "-")
    }

    private static func escapeFrontmatterValue(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func singleLineSnippet(from text: String, maxLength: Int) -> String {
        let flattened = redactedSensitiveValues(in: text)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard flattened.count > maxLength else { return flattened }
        let endIndex = flattened.index(flattened.startIndex, offsetBy: maxLength)
        let prefix = String(flattened[..<endIndex])
        if let lastSpace = prefix.lastIndex(of: " ") {
            return "\(prefix[..<lastSpace])..."
        }
        return "\(prefix)..."
    }

    private static let sensitiveValuePatterns = [
        #"sk-ant-[A-Za-z0-9_\-]{20,}"#,
        #"sk-proj-[A-Za-z0-9_\-]{20,}"#,
        #"\bsk-[A-Za-z0-9_\-]{20,}"#,
        #"\bgh[pousr]_[A-Za-z0-9_]{20,}"#,
        #"\bAIza[0-9A-Za-z_\-]{20,}"#,
        #"\b[A-Za-z0-9_\-]{20,}\.[A-Za-z0-9_\-]{20,}\.[A-Za-z0-9_\-]{20,}\b"#,
        #"(?i)bearer\s+[A-Za-z0-9._\-=]{20,}"#,
        #"(?i)\b(openai_api_key|anthropic_api_key|elevenlabs_api_key|api[_-]?key|token|secret|password)\s*[:=]\s*['\"]?[^'\"\s,}]{8,}"#
    ]

    private static func redactedSensitiveValues(in string: String) -> String {
        var redacted = string
        for pattern in sensitiveValuePatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(redacted.startIndex..<redacted.endIndex, in: redacted)
            redacted = regex.stringByReplacingMatches(in: redacted, options: [], range: range, withTemplate: "[redacted]")
        }
        return redacted
    }

    nonisolated static func defaultApplicationSupportDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("OpenClicky", isDirectory: true)
            .appendingPathComponent("AgentMode", isDirectory: true)
    }
}
