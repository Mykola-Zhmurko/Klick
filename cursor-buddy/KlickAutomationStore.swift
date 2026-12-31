//
//  KlickAutomationStore.swift
//  OpenClicky
//
//  JSON-backed automation registry + a single 30-second tick scheduler.
//  Persists to ~/Library/Application Support/Klick/automations.json.
//  Uses CompanionManager.submitAgentPromptFromUI(_:) to fire prompts;
//  routes through createAndSelectNewCodexAgentSession(asAgent:) when an
//  automation is bound to a specialist agent slug.
//

import AppKit
import OCAutomation
import Combine
import Foundation

@MainActor
final class KlickAutomationStore: ObservableObject {
  static let shared = KlickAutomationStore()
  static let skillDiscoveryAutomationName = "App skill discovery"
  private static let skillDiscoveryDefaultDisabledMigrationKey = "OpenClickySkillDiscoveryAutomationDefaultDisabledMigration.v1"

  static var skillDiscoverySuggestionsURL: URL {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    return appSupport
      .appendingPathComponent("Klick", isDirectory: true)
      .appendingPathComponent("skill-discovery-suggestions.json", isDirectory: false)
  }

  static var skillSuggestionRulesURL: URL {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    return appSupport
      .appendingPathComponent("Klick", isDirectory: true)
      .appendingPathComponent("skill-suggestion-rules.json", isDirectory: false)
  }

  static var skillDiscoveryAutomationPrompt: String {
    """
    Klick scheduled skill discovery pass.

    Goal: find useful Agent Mode skills for the apps and workflows the user is actively using, then surface install/connect options in the Klick Connect tab.

    Be efficient:
    1. Identify likely active apps/workflows from the current screen/window context, the last few foreground apps recorded by Klick, recent Klick logs, and obvious local project folders. Keep Klick's default suggestions available, but when recent apps are visible, include suggestions tailored to those apps using known skills, MCP/connectors, gog routes, browser automation, or screen-context workflows. Do not overfit to only the immediately previous app, and do not scan huge folders blindly.
    2. Search local skills first under ~/Library/Application Support/Klick/AgentMode/AgentHome/OpenClickyBundledSkills, ~/Library/Application Support/Klick/AgentMode/AgentHome/Skills, ~/.codex/skills, ~/.agents/skills, ~/Documents/GitHub/*/skills, and any directly relevant repo skill folders. Prefer `find`/metadata over reading every large file.
    3. Only then do targeted web research for public skills or official app integrations that match those apps. Use current sources and avoid broad marketplace scraping.
    4. Recommend only practical, low-risk options that Klick can install locally or connect through existing app/tool routes.

    Write a compact JSON array to:
    \(Self.skillDiscoverySuggestionsURL.path)

    Schema:
    [
      {
        "id": "stable-slug",
        "title": "Skill or integration name",
        "detail": "Why it matches the current apps/workflow",
        "source": "local|online|installed",
        "installPrompt": "Exact Klick Agent Mode prompt to install or connect it"
      }
    ]

    Keep at most 8 suggestions, deduplicate installed skills, and prefer local matches over online ones.
    """
  }

  @Published private(set) var automations: [KlickAutomation] = []

  private let storeURL: URL
  private var timer: Timer?
  private weak var companion: CompanionManager?
  private var runningAutomationSessionIDs: [UUID: UUID] = [:]

  private init() {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    let dir = appSupport.appendingPathComponent("Klick", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    self.storeURL = dir.appendingPathComponent("automations.json")
    load()
    ensureSkillDiscoveryAutomationInstalled()
  }

  // MARK: lifecycle

  func bind(companion: CompanionManager) {
    self.companion = companion
    startTimer()
  }

  func startTimer() {
    timer?.invalidate()
    let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
      guard let self else { return }
      Task { @MainActor [self] in
        self.tick()
      }
    }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  // MARK: CRUD

  func add(_ automation: KlickAutomation) {
    var a = automation
    a.nextRun = a.enabled ? a.computingNextRun(after: Date()) : nil
    automations.append(a)
    save()
  }

  func update(_ automation: KlickAutomation) {
    guard let idx = automations.firstIndex(where: { $0.id == automation.id }) else { return }
    guard !isProtectedSystemAutomation(automations[idx]) else { return }
    var a = automation
    a.nextRun = a.enabled ? a.computingNextRun(after: Date()) : nil
    automations[idx] = a
    save()
  }

  func remove(id: UUID) {
    automations.removeAll { $0.id == id && !isProtectedSystemAutomation($0) }
    save()
  }

  func setEnabled(id: UUID, enabled: Bool) {
    guard let idx = automations.firstIndex(where: { $0.id == id }) else { return }
    automations[idx].enabled = enabled
    automations[idx].nextRun = enabled ? automations[idx].computingNextRun(after: Date()) : nil
    save()
  }

  @discardableResult
  func ensureSkillDiscoveryAutomationInstalled() -> KlickAutomation {
    _ = KlickAgentStore.shared.ensureSkillDiscoveryAgentInstalled()

    if let idx = automations.firstIndex(where: { isProtectedSystemAutomation($0) || $0.name == Self.skillDiscoveryAutomationName }) {
      let existing = automations[idx]
      var repaired = existing
      var shouldSave = false

      if existing.name != Self.skillDiscoveryAutomationName ||
          existing.prompt != Self.skillDiscoveryAutomationPrompt ||
          existing.agentSlug != KlickAgentStore.skillDiscoveryAgentSlug {
        repaired.name = Self.skillDiscoveryAutomationName
        repaired.prompt = Self.skillDiscoveryAutomationPrompt
        repaired.agentSlug = KlickAgentStore.skillDiscoveryAgentSlug
        repaired.nextRun = repaired.enabled ? repaired.computingNextRun(after: Date()) : nil
        shouldSave = true
      }

      if !UserDefaults.standard.bool(forKey: Self.skillDiscoveryDefaultDisabledMigrationKey) {
        repaired.enabled = false
        repaired.nextRun = nil
        UserDefaults.standard.set(true, forKey: Self.skillDiscoveryDefaultDisabledMigrationKey)
        shouldSave = true
      }

      if shouldSave {
        automations[idx] = repaired
        save()
        return repaired
      }
      return existing
    }

    let automation = KlickAutomation(
      name: Self.skillDiscoveryAutomationName,
      schedule: .interval(seconds: 6 * 60 * 60),
      prompt: Self.skillDiscoveryAutomationPrompt,
      agentSlug: KlickAgentStore.skillDiscoveryAgentSlug,
      enabled: false
    )
    UserDefaults.standard.set(true, forKey: Self.skillDiscoveryDefaultDisabledMigrationKey)
    add(automation)
    return automation
  }

  var skillDiscoveryAutomation: KlickAutomation? {
    automations.first(where: { isProtectedSystemAutomation($0) })
  }

  func isProtectedSystemAutomation(_ automation: KlickAutomation) -> Bool {
    automation.name == Self.skillDiscoveryAutomationName || automation.agentSlug == KlickAgentStore.skillDiscoveryAgentSlug
  }

  // MARK: tick

  private func tick() {
    pruneRunningAutomationSessions()

    let now = Date()
    var didMutate = false
    for i in automations.indices {
      guard automations[i].enabled else { continue }
      if let next = automations[i].nextRun, next <= now {
        if isAutomationRunning(automations[i]) {
          automations[i].nextRun = now.addingTimeInterval(60)
          didMutate = true
          continue
        }

        let firedSessionID = fire(automation: automations[i])
        if let firedSessionID {
          runningAutomationSessionIDs[automations[i].id] = firedSessionID
        }
        automations[i].lastRun = now
        automations[i].nextRun = automations[i].computingNextRun(after: now)
        didMutate = true
      } else if automations[i].nextRun == nil {
        automations[i].nextRun = automations[i].computingNextRun(after: now)
        didMutate = true
      }
    }
    if didMutate { save() }
  }

  private func pruneRunningAutomationSessions() {
    guard let companion else {
      runningAutomationSessionIDs.removeAll()
      return
    }

    runningAutomationSessionIDs = runningAutomationSessionIDs.filter { _, sessionID in
      guard let session = companion.codexAgentSessions.first(where: { $0.id == sessionID }) else {
        return false
      }
      if session.isTurnActiveForChatQueue {
        return true
      }
      switch session.status {
      case .starting, .running:
        return true
      case .stopped, .ready, .failed:
        return false
      }
    }
  }

  private func isAutomationRunning(_ automation: KlickAutomation) -> Bool {
    runningAutomationSessionIDs[automation.id] != nil
  }

  @discardableResult
  private func fire(automation: KlickAutomation) -> UUID? {
    guard let companion else { return nil }
    let prompt = automation.prompt
    if let slug = automation.agentSlug, let agent = KlickAgentStore.shared.agent(slug: slug) {
      let session = companion.createAndSelectNewCodexAgentSession(asAgent: agent)
      session.submitPromptFromUI(prompt, screenContext: nil)
      return session.id
    } else {
      companion.submitAgentPromptFromUI(prompt)
      return nil
    }
  }

  // MARK: persistence

  private func load() {
    guard let data = try? Data(contentsOf: storeURL) else { return }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    // M13: previously a decode failure silently returned [] and the next save()
    // would overwrite the file with only the re-seeded automation, destroying
    // all user data. Now: on failure, quarantine the bad file (timestamped
    // backup) and surface the error in-process so the user can recover.
    do {
      let envelope = try decoder.decode(AutomationStoreEnvelope.self, from: data)
      self.automations = envelope.automations
    } catch {
      // Back-compat: pre-versioned files were a bare [KlickAutomation].
      if let legacy = try? decoder.decode([KlickAutomation].self, from: data) {
        self.automations = legacy
      } else {
        let quarantined = storeURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: storeURL, to: quarantined)
        print("automation load failed — file quarantined at \(quarantined.path). Underlying error: \(error)")
      }
      // Seed in-memory only; the bad file is preserved on disk for recovery.
    }
  }

  private func save() {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    // M13: version the on-disk envelope so future schema changes can migrate
    // explicitly instead of relying on Codable optional-field tolerance.
    do {
      let envelope = AutomationStoreEnvelope(schemaVersion: AutomationStoreEnvelope.currentVersion, automations: automations)
      let data = try encoder.encode(envelope)
      try data.write(to: storeURL, options: [.atomic])
    } catch {
      print("automation save failed: \(error)")
    }
  }
}

/// M13: versioned on-disk envelope for the automation store. The
/// `automations` array is wrapped so future schema changes can migrate
/// explicitly. Decode accepts both the new envelope and the legacy bare-array
/// format (handled in `load()`).
struct AutomationStoreEnvelope: Codable {
  static let currentVersion = 1
  var schemaVersion: Int
  var automations: [KlickAutomation]
}

struct KlickSkillDiscoverySuggestion: Codable, Identifiable, Equatable {
  var id: String
  var title: String
  var detail: String
  var source: String
  var installPrompt: String
  var chipTitle: String? = nil
  var systemImage: String? = nil

  var sourceLabel: String {
    switch source.lowercased() {
    case "app": return "App"
    case "local": return "Local"
    case "mcp": return "MCP"
    case "installed": return "Installed"
    case "online": return "Online"
    default: return source.isEmpty ? "Suggested" : source.capitalized
    }
  }

  var actionLabel: String {
    switch source.lowercased() {
    case "online", "local": return "Install"
    default: return "Connect"
    }
  }
}

private struct KlickSkillSuggestionRule: Codable, Equatable {
  var id: String
  var appMatches: [String]
  var suggestions: [KlickSkillDiscoverySuggestion]
}

private struct KlickSkillSuggestionRegistry: Codable, Equatable {
  var rulesVersion: Int?
  var defaultSuggestions: [KlickSkillDiscoverySuggestion]
  var appRules: [KlickSkillSuggestionRule]

  static func load(from url: URL) -> KlickSkillSuggestionRegistry {
    ensureUserConfigExists(at: url)

    let userRegistry = decodeRegistry(at: url)
    if let bundledURL = bundledConfigURL,
       let bundledData = try? Data(contentsOf: bundledURL),
       let bundled = try? JSONDecoder().decode(KlickSkillSuggestionRegistry.self, from: bundledData) {
      if userRegistry == nil || userRegistry?.rulesVersion != bundled.rulesVersion {
        reseedUserConfig(at: url, with: bundledData)
        return bundled
      }
    }
    if let userRegistry {
      return userRegistry
    }
    return fallback
  }

  private static func decodeRegistry(at url: URL) -> KlickSkillSuggestionRegistry? {
    guard let data = KlickSkillDiscoveryStore.readBoundedRegularFileData(from: url),
          let decoded = try? JSONDecoder().decode(KlickSkillSuggestionRegistry.self, from: data) else {
      return nil
    }
    return KlickSkillSuggestionRegistry(
      rulesVersion: decoded.rulesVersion,
      defaultSuggestions: decoded.defaultSuggestions.compactMap(KlickSkillDiscoveryStore.sanitizeUntrustedSuggestion),
      appRules: decoded.appRules.map { rule in
        KlickSkillSuggestionRule(
          id: KlickSkillDiscoveryStore.sanitizeUntrustedText(
            rule.id,
            maxLength: KlickSkillDiscoveryStore.maxIdentifierCharacters,
            allowNewlines: false
          ),
          appMatches: rule.appMatches.map {
            KlickSkillDiscoveryStore.sanitizeUntrustedText($0, maxLength: KlickSkillDiscoveryStore.maxIdentifierCharacters, allowNewlines: false)
          }.filter { !$0.isEmpty },
          suggestions: rule.suggestions.compactMap(KlickSkillDiscoveryStore.sanitizeUntrustedSuggestion)
        )
      }
    )
  }

  private static func reseedUserConfig(at url: URL, with bundledData: Data) {
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try bundledData.write(to: url, options: [.atomic])
    } catch {
      print("skill suggestion registry refresh failed: \(error)")
    }
  }

  func suggestions(for context: KlickSkillDiscoveryStore.ApplicationContext?, slug: (String) -> String) -> [KlickSkillDiscoverySuggestion] {
    guard let context else { return [] }
    let haystack = "\(context.name) \(context.bundleIdentifier ?? "")".lowercased()
    for rule in appRules where rule.appMatches.contains(where: { haystack.contains($0.lowercased()) }) {
      return rule.suggestions.map { suggestion in
        var resolved = suggestion
        resolved.id = resolved.id.replacingOccurrences(of: "{appSlug}", with: slug(context.name))
        resolved.title = resolved.title.replacingOccurrences(of: "{appName}", with: context.name)
        resolved.detail = resolved.detail.replacingOccurrences(of: "{appName}", with: context.name)
        resolved.installPrompt = resolved.installPrompt.replacingOccurrences(of: "{appName}", with: context.name)
        resolved.chipTitle = resolved.chipTitle?.replacingOccurrences(of: "{appName}", with: context.name)
        return resolved
      }
    }

    return [
      KlickSkillDiscoverySuggestion(
        id: "active-\(slug(context.name))-screen-context",
        title: "\(context.name) screen context",
        detail: "Klick looks at the active \(context.name) window and suggests how to automate it.",
        source: "app",
        installPrompt: "Use Klick's screen context for the active \(context.name) window and suggest the best available skill, MCP, or agent workflow.",
        chipTitle: "\(context.name) context",
        systemImage: "app.fill"
      )
    ]
  }

  private static func ensureUserConfigExists(at url: URL) {
    guard !FileManager.default.fileExists(atPath: url.path) else { return }
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      if let bundledURL = bundledConfigURL,
         let data = try? Data(contentsOf: bundledURL) {
        try data.write(to: url, options: [.atomic])
      } else {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(fallback).write(to: url, options: [.atomic])
      }
    } catch {
      print("skill suggestion registry seed failed: \(error)")
    }
  }

  private static var bundledConfigURL: URL? {
    if let direct = Bundle.main.url(forResource: "skill-suggestion-rules", withExtension: "json") {
      return direct
    }
    if let resourceURL = Bundle.main.resourceURL {
      let nested = resourceURL
        .appendingPathComponent("OpenClicky", isDirectory: true)
        .appendingPathComponent("skill-suggestion-rules.json", isDirectory: false)
      if FileManager.default.fileExists(atPath: nested.path) {
        return nested
      }
    }
    return nil
  }

  private static let fallback = KlickSkillSuggestionRegistry(defaultSuggestions: [], appRules: [])

}

@MainActor
final class KlickSkillDiscoveryStore: ObservableObject {
  static let shared = KlickSkillDiscoveryStore()
  nonisolated static let maxSuggestionsFileBytes = 262_144
  nonisolated static let maxSavedSuggestionsCount = 32
  nonisolated static let maxInstallPromptCharacters = 2_000
  nonisolated static let maxTitleCharacters = 140
  nonisolated static let maxDetailCharacters = 400
  nonisolated static let maxIdentifierCharacters = 120

  @Published private(set) var suggestions: [KlickSkillDiscoverySuggestion] = []
  @Published private(set) var activeApplicationName: String?

  private let storeURL = KlickAutomationStore.skillDiscoverySuggestionsURL

  private init() {
    reload()
  }

  func reload() {
    let savedSuggestions = loadSavedSuggestions()
    let appContexts = currentApplicationContexts()
    let registry = KlickSkillSuggestionRegistry.load(from: KlickAutomationStore.skillSuggestionRulesURL)
    let contextNames = appContexts.map(\.name).joined(separator: ", ")
    activeApplicationName = contextNames.isEmpty ? nil : contextNames

    suggestions = mergeSuggestions(
      appContexts.flatMap { registry.suggestions(for: $0, slug: slug) },
      savedSuggestions.isEmpty ? registry.defaultSuggestions : savedSuggestions
    )
  }

  nonisolated static func readBoundedRegularFileData(from url: URL, fileManager: FileManager = .default) -> Data? {
    guard url.isFileURL else { return nil }
    guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
          (attributes[.type] as? FileAttributeType) == .typeRegular,
          let fileSize = (attributes[.size] as? NSNumber)?.intValue,
          fileSize >= 0,
          fileSize <= maxSuggestionsFileBytes else {
      return nil
    }
    guard let data = try? Data(contentsOf: url), data.count <= maxSuggestionsFileBytes else {
      return nil
    }
    return data
  }

  nonisolated static func sanitizeUntrustedText(_ text: String, maxLength: Int, allowNewlines: Bool) -> String {
    let normalized = text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    var scalars = String.UnicodeScalarView()
    scalars.reserveCapacity(min(normalized.unicodeScalars.count, maxLength))
    for scalar in normalized.unicodeScalars {
      if isBidiControlScalar(scalar) { continue }
      if scalar.value < 0x20 || scalar.value == 0x7F {
        if allowNewlines && (scalar.value == 0x0A || scalar.value == 0x09) {
          scalars.append(scalar)
        } else if !allowNewlines && scalar.value == 0x0A {
          scalars.append(" ")
        }
        continue
      }
      scalars.append(scalar)
    }
    let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count > maxLength else { return trimmed }
    return String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  nonisolated static func sanitizeUntrustedSuggestion(_ suggestion: KlickSkillDiscoverySuggestion) -> KlickSkillDiscoverySuggestion? {
    let id = sanitizeUntrustedText(suggestion.id, maxLength: maxIdentifierCharacters, allowNewlines: false)
    let title = sanitizeUntrustedText(suggestion.title, maxLength: maxTitleCharacters, allowNewlines: false)
    guard !id.isEmpty, !title.isEmpty else { return nil }
    let detail = sanitizeUntrustedText(suggestion.detail, maxLength: maxDetailCharacters, allowNewlines: false)
    let source = sanitizeUntrustedText(suggestion.source, maxLength: 40, allowNewlines: false)
    let installPrompt = sanitizeUntrustedText(
      suggestion.installPrompt,
      maxLength: maxInstallPromptCharacters,
      allowNewlines: true
    )
    let chipTitle = suggestion.chipTitle.flatMap { value -> String? in
      let cleaned = sanitizeUntrustedText(value, maxLength: 80, allowNewlines: false)
      return cleaned.isEmpty ? nil : cleaned
    }
    let systemImage = suggestion.systemImage.flatMap { value -> String? in
      let cleaned = sanitizeUntrustedText(value, maxLength: 80, allowNewlines: false)
      return cleaned.isEmpty ? nil : cleaned
    }
    return KlickSkillDiscoverySuggestion(
      id: id,
      title: title,
      detail: detail,
      source: source,
      installPrompt: installPrompt,
      chipTitle: chipTitle,
      systemImage: systemImage
    )
  }

  nonisolated static func loadUntrustedSuggestions(
    from url: URL,
    fileManager: FileManager = .default
  ) -> [KlickSkillDiscoverySuggestion] {
    guard let data = readBoundedRegularFileData(from: url, fileManager: fileManager),
          let decoded = try? JSONDecoder().decode([KlickSkillDiscoverySuggestion].self, from: data) else {
      return []
    }
    return decoded
      .prefix(maxSavedSuggestionsCount)
      .compactMap(sanitizeUntrustedSuggestion)
  }

  static func resolvedInstallPrompt(for suggestion: KlickSkillDiscoverySuggestion) -> String {
    let sanitizedPrompt = sanitizeUntrustedText(
      suggestion.installPrompt,
      maxLength: maxInstallPromptCharacters,
      allowNewlines: true
    )
    if !sanitizedPrompt.isEmpty {
      return sanitizedPrompt
    }
    let safeTitle = sanitizeUntrustedText(suggestion.title, maxLength: maxTitleCharacters, allowNewlines: false)
    return "Install or connect the \(safeTitle) skill for Klick Agent Mode, preserving local skill and memory rules."
  }

  static func confirmInstallPrompt(
    for suggestion: KlickSkillDiscoverySuggestion,
    prompt: String,
    presenter: ((_ title: String, _ fullPrompt: String) -> Bool)? = nil
  ) -> Bool {
    let safeTitle = sanitizeUntrustedText(suggestion.title, maxLength: maxTitleCharacters, allowNewlines: false)
    let displayTitle = safeTitle.isEmpty ? "Skill" : safeTitle
    if let presenter {
      return presenter(displayTitle, prompt)
    }

    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = safeTitle.isEmpty ? "Skill installieren?" : "„\(displayTitle)“ installieren?"
    alert.informativeText = "Dieser Vorschlag stammt aus einer externen Datei und startet im Agent Mode folgenden Prompt. Bitte prüfe den vollständigen Text vor dem Ausführen:"

    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 180))
    scrollView.hasVerticalScroller = true
    scrollView.borderType = .bezelBorder

    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 422, height: 180))
    textView.isEditable = false
    textView.isSelectable = true
    textView.isRichText = false
    textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    textView.textContainerInset = NSSize(width: 6, height: 6)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.string = prompt
    scrollView.documentView = textView
    alert.accessoryView = scrollView

    let installButton = alert.addButton(withTitle: "Installieren")
    installButton.keyEquivalent = ""
    let cancelButton = alert.addButton(withTitle: "Abbrechen")
    cancelButton.keyEquivalent = "\u{1b}"
    return alert.runModal() == .alertFirstButtonReturn
  }

  private nonisolated static func isBidiControlScalar(_ scalar: Unicode.Scalar) -> Bool {
    let value = scalar.value
    return (0x202A...0x202E).contains(value)
      || (0x2066...0x2069).contains(value)
      || value == 0x200E
      || value == 0x200F
      || value == 0x061C
  }

  private func loadSavedSuggestions() -> [KlickSkillDiscoverySuggestion] {
    Self.loadUntrustedSuggestions(from: storeURL)
  }

  private func mergeSuggestions(_ prioritized: [KlickSkillDiscoverySuggestion],
                                _ defaults: [KlickSkillDiscoverySuggestion]) -> [KlickSkillDiscoverySuggestion] {
    var seen: Set<String> = []
    var merged: [KlickSkillDiscoverySuggestion] = []

    for suggestion in prioritized + defaults {
      let key = suggestion.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !key.isEmpty, !seen.contains(key) else { continue }
      seen.insert(key)
      merged.append(suggestion)
      if merged.count == 8 { break }
    }

    return merged
  }

  struct ApplicationContext {
    var name: String
    var bundleIdentifier: String?
  }

  private func currentApplicationContexts(limit: Int = 4) -> [ApplicationContext] {
    let ownBundleIdentifier = Bundle.main.bundleIdentifier
    var contexts: [ApplicationContext] = []
    var seen: Set<String> = []

    func append(_ context: ApplicationContext) {
      let key = context.bundleIdentifier?.lowercased()
        ?? context.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
      guard !seen.contains(key) else { return }
      seen.insert(key)
      contexts.append(context)
    }

    if let app = NSWorkspace.shared.frontmostApplication,
       app.bundleIdentifier != ownBundleIdentifier,
       let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
       !name.isEmpty {
      append(ApplicationContext(name: name, bundleIdentifier: app.bundleIdentifier))
    }

    for app in KlickApplicationUsageLogStore.shared.recentApplications(limit: limit, excluding: ownBundleIdentifier) {
      append(ApplicationContext(name: app.name, bundleIdentifier: app.bundleIdentifier))
      if contexts.count == limit { break }
    }

    return contexts
  }

  private func slug(for value: String) -> String {
    let allowed = CharacterSet.alphanumerics
    let parts = value
      .lowercased()
      .unicodeScalars
      .map { allowed.contains($0) ? Character($0) : "-" }
    return String(parts)
      .split(separator: "-")
      .joined(separator: "-")
  }


}
