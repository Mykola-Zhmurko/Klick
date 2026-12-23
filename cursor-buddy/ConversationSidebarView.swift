//
//  ConversationSidebarView.swift
//  OpenClicky
//
//  ChatGPT-style left sidebar. Fully hides when collapsed (width 0) — the
//  only collapse toggle lives in the chat header bar so there's never two.
//  Sidebar is for history / drill-through; live agent tasks use the
//  agentTeamStrip at the top of the chat pane.
//

import SwiftUI

struct ConversationSidebarView: View {
  private enum SidebarChatTarget: Identifiable {
    case session(UUID)
    case voice(UUID)

    var id: String {
      switch self {
      case .session(let id):
        return "session-\(id.uuidString)"
      case .voice(let id):
        return "voice-\(id.uuidString)"
      }
    }
  }

  @ObservedObject var companion: CompanionManager
  var hideSidebar: () -> Void = {}
  @State private var search: String = ""
  @State private var showArchived: Bool = false
  @State private var archivedVisibleLimit: Int = 24
  @State private var renameTarget: SidebarChatTarget?
  @State private var deleteTarget: SidebarChatTarget?
  @State private var renameDraft: String = ""
  @Environment(\.colorScheme) private var colorScheme
  @AppStorage(AppBundleConfiguration.userAppFontDefaultsKey) private var appFontRawValue = OpenClickyResponseCaptionFont.fallback.rawValue
  @AppStorage(AppBundleConfiguration.userAppBoldTextDefaultsKey) private var appBoldTextEnabled = false
  @AppStorage(AppBundleConfiguration.userInterfaceTextSizeDefaultsKey) private var interfaceTextSizeRawValue = OpenClickyInterfaceTextSize.fallback.rawValue
  @AppStorage(AppBundleConfiguration.userAppBodyFontSizeDefaultsKey) private var appBodyFontSize = 13.0
  @AppStorage(AppBundleConfiguration.userAppSubtextFontSizeDefaultsKey) private var appSubtextFontSize = 11.0
  @AppStorage(AppBundleConfiguration.userThemeDefaultsKey) private var clickyTheme = ClickyTheme.system.rawValue
  @AppStorage(ClickyAccentTheme.userDefaultsKey) private var selectedAccentThemeID = ClickyAccentTheme.blue.rawValue

  // ChatGPT sidebar palette
  static let bg = Color.clear
  static var activeRow: Color { DS.Colors.accent.opacity(0.18) }
  static var textPrimary: Color { DS.Colors.textPrimary }
  static var textSecondary: Color { DS.Colors.textSecondary }
  static let expandedWidth: CGFloat = 260

  private var isDarkMode: Bool {
    switch ClickyTheme(rawValue: clickyTheme) ?? .system {
    case .dark:
      return true
    case .light:
      return false
    case .system:
      return colorScheme == .dark
    }
  }

  private var appFont: OpenClickyResponseCaptionFont {
    OpenClickyResponseCaptionFont.resolved(appFontRawValue)
  }

  private var bodyFontSize: CGFloat { CGFloat(appBodyFontSize) }
  private var subtextFontSize: CGFloat { CGFloat(appSubtextFontSize) }

  private func appUIFont(size: CGFloat, weight: Font.Weight = .medium) -> Font {
    appFont.swiftUIFont(
      size: OpenClickyInterfaceTextSize.scaled(size, rawValue: interfaceTextSizeRawValue),
      weight: appResolvedWeight(weight)
    )
  }

  private func appResolvedWeight(_ weight: Font.Weight) -> Font.Weight {
    guard appBoldTextEnabled else { return weight }
    switch weight {
    case .regular, .medium:
      return .semibold
    case .semibold:
      return .bold
    default:
      return weight
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      searchField
      list
    }
    .frame(width: Self.expandedWidth)
    .glassEffect(
      .regular.tint(DS.Colors.accent.opacity(0.06)),
      in: RoundedRectangle(cornerRadius: 20, style: .continuous)
    )
    .padding(8)
    .alert(
      "Rename chat",
      isPresented: Binding(
        get: { renameTarget != nil },
        set: { isPresented in
          if !isPresented {
            renameTarget = nil
          }
        }
      )
    ) {
      TextField("Chat name", text: $renameDraft)
      Button("Save") {
        applyRename()
      }
      Button("Cancel", role: .cancel) {
        renameTarget = nil
      }
    }
    .alert(
      "Delete chat?",
      isPresented: Binding(
        get: { deleteTarget != nil },
        set: { isPresented in
          if !isPresented {
            deleteTarget = nil
          }
        }
      )
    ) {
      Button("Delete", role: .destructive) {
        applyDelete()
      }
      Button("Cancel", role: .cancel) {
        deleteTarget = nil
      }
    } message: {
      Text("This chat will be removed permanently.")
    }
  }

  private var header: some View {
    HStack(spacing: 8) {
      // logo / app mark
      KlickSidebarToggleButton(tint: Self.textPrimary, help: "Hide sidebar") {
        print("[OpenClicky][Sidebar] hide requested (logo button)")
        hideSidebar()
      }
      .accessibilityLabel("Hide sidebar")
      Spacer()
      Button(action: newChat) {
        Image(systemName: "square.and.pencil")
          .font(appUIFont(size: max(14, subtextFontSize + 2), weight: .medium))
          .foregroundColor(Self.textSecondary)
          .frame(width: 28, height: 28)
      }
      .buttonStyle(.plain)
      .help("New chat")
    }
    .padding(.horizontal, 12)
    .padding(.top, 12)
    .padding(.bottom, 6)
  }

  private var searchField: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass")
        .font(appUIFont(size: max(11, subtextFontSize), weight: .medium))
        .foregroundColor(Self.textSecondary)
      TextField("Search", text: $search)
        .textFieldStyle(.plain)
        .font(appUIFont(size: max(12, bodyFontSize - 1), weight: .medium))
        .foregroundColor(Self.textPrimary)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color.primary.opacity(0.06))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
    )
    .padding(.horizontal, 10)
    .padding(.bottom, 8)
  }

  private var activeSessions: [CodexAgentSession] {
    sortedHistorySessions(
      companion.codexAgentSessions
        .filter { !companion.archivedSessionIDs.contains($0.id) }
        .filter { $0.hasVisibleActivity || $0.id == companion.activeCodexAgentSessionID }
        .filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
    )
  }

  private var archivedSessionCount: Int {
    companion.codexAgentSessions.lazy
      .filter { companion.archivedSessionIDs.contains($0.id) }
      .filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
      .count
  }

  private var visibleArchivedSessions: [CodexAgentSession] {
    guard showArchived || !search.isEmpty else { return [] }
    return Array(
      sortedHistorySessions(
        companion.codexAgentSessions
          .filter { companion.archivedSessionIDs.contains($0.id) }
          .filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
      )
      .prefix(archivedVisibleLimit)
    )
  }

  private func sortedHistorySessions(_ sessions: [CodexAgentSession]) -> [CodexAgentSession] {
    sessions.sorted { left, right in
      if left.latestActivityDate != right.latestActivityDate {
        return left.latestActivityDate > right.latestActivityDate
      }
      return left.createdAt > right.createdAt
    }
  }

  private var list: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 1) {
        let recentConversations = Array(companion.conversationHistory.suffix(20).reversed())
        ForEach(recentConversations, id: \.id) { exchange in
          voiceRow(exchange)
        }

        ForEach(activeSessions) { session in
          row(session: session, isArchived: false)
        }

        let archiveCount = archivedSessionCount
        let archivedRows = visibleArchivedSessions

        if archiveCount > 0 {
          Button(action: { toggleArchived() }) {
            HStack(spacing: 4) {
              Image(systemName: showArchived ? "chevron.down" : "chevron.right")
                .font(appUIFont(size: max(9, subtextFontSize - 2), weight: .semibold))
              Text("Archived")
                .font(appUIFont(size: max(11, subtextFontSize), weight: .semibold))
              Text("\(archiveCount)")
                .font(appUIFont(size: max(10, subtextFontSize - 1), weight: .medium))
                .foregroundColor(Self.textSecondary.opacity(0.7))
              Spacer()
            }
            .foregroundColor(Self.textSecondary)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 4)
          }
          .buttonStyle(.plain)

          if showArchived || !search.isEmpty {
            ForEach(archivedRows) { session in
              row(session: session, isArchived: true)
            }

            if archivedRows.count < archiveCount {
              Button(action: loadMoreArchived) {
                HStack {
                  Spacer()
                  Text("Show more archived")
                    .font(appUIFont(size: max(11, subtextFontSize), weight: .semibold))
                    .foregroundColor(Self.textSecondary)
                  Spacer()
                }
                .padding(.vertical, 8)
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Show more archived conversations")
            }
          }
        }
      }
      .padding(.vertical, 4)
    }
    .onChange(of: search) { _, _ in
      archivedVisibleLimit = 24
    }
  }

  private func voiceRow(_ exchange: VoiceConversationExchange) -> some View {
    let isActive = exchange.conversationID == companion.activeCodexAgentSessionID.uuidString
    return Button(action: { openVoiceConversation(exchange) }) {
      VStack(alignment: .leading, spacing: 2) {
        Text(exchange.displayTitle)
          .font(appUIFont(size: bodyFontSize))
          .foregroundColor(Self.textPrimary)
          .lineLimit(1)
        Text(exchange.assistantResponse)
          .font(appUIFont(size: subtextFontSize))
          .foregroundColor(Self.textSecondary)
          .lineLimit(2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
    }
    .buttonStyle(.plain)
    .help(exchange.displayTitle)
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(isActive ? Self.activeRow : Color.clear)
    )
    .padding(.horizontal, 6)
    .contextMenu {
      Button("Rename…") {
        renameDraft = exchange.displayTitle
        renameTarget = .voice(exchange.id)
      }
      Button("Delete", role: .destructive) {
        deleteTarget = .voice(exchange.id)
      }
    }
  }

  private func openVoiceConversation(_ exchange: VoiceConversationExchange) {
    guard let sessionID = UUID(uuidString: exchange.conversationID) else { return }
    companion.selectCodexAgentSession(sessionID)
  }

  private func row(session: CodexAgentSession, isArchived: Bool) -> some View {
    let isActive = session.id == companion.activeCodexAgentSessionID
    return HStack(spacing: 0) {
      Button(action: { companion.selectCodexAgentSession(session.id) }) {
        HStack(spacing: 8) {
          Text(session.title)
            .font(appUIFont(size: max(12, bodyFontSize - 1), weight: .regular))
            .foregroundColor(isActive ? Self.textPrimary : Self.textPrimary.opacity(0.85))
            .lineLimit(1)
          Spacer()
        }
        .contentShape(Rectangle())
        .padding(.leading, 10)
        .padding(.vertical, 7)
      }
      .buttonStyle(.plain)
      .help(session.title)

      if isArchived {
        Button(action: { companion.unarchiveSession(session.id) }) {
          Image(systemName: "tray.and.arrow.up")
            .font(appUIFont(size: max(10, subtextFontSize - 1), weight: .medium))
            .foregroundColor(Self.textSecondary)
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Unarchive")
        .accessibilityLabel("Unarchive \(session.title)")
      } else {
        Button(action: { companion.archiveSession(session.id) }) {
          Image(systemName: "archivebox")
            .font(appUIFont(size: max(10, subtextFontSize - 1), weight: .medium))
            .foregroundColor(Self.textSecondary)
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Archive")
        .accessibilityLabel("Archive \(session.title)")
      }
    }
    .padding(.trailing, 8)
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(isActive ? Self.activeRow : Color.clear)
    )
    .padding(.horizontal, 6)
    .contextMenu {
      Button("Rename…") {
        renameDraft = session.title
        renameTarget = .session(session.id)
      }
      Button("Delete", role: .destructive) {
        deleteTarget = .session(session.id)
      }
    }
  }

  private func applyRename() {
    defer {
      renameTarget = nil
      renameDraft = ""
    }
    guard let target = renameTarget else { return }
    let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    switch target {
    case .session(let id):
      companion.renameSession(id, to: trimmed)
    case .voice(let id):
      companion.renameVoiceExchange(id, to: trimmed)
    }
  }

  private func applyDelete() {
    defer {
      deleteTarget = nil
    }
    guard let target = deleteTarget else { return }
    switch target {
    case .session(let id):
      companion.deleteSession(id)
    case .voice(let id):
      companion.deleteVoiceExchange(id)
    }
  }

  private func toggleArchived() {
    showArchived.toggle()
    archivedVisibleLimit = 24
  }

  private func loadMoreArchived() {
    archivedVisibleLimit += 24
  }

  private func newChat() {
    Task { @MainActor in
      await Task.yield()
      _ = companion.createAndSelectNewCodexAgentSession()
    }
  }
}

/// Gemini-style sidebar glyph: rounded window outline with a vertical divider
/// near the left and the left chamber filled.
struct KlickSidebarGlyph: View {
  var size: CGFloat = 18
  var tint: Color = .primary

  var body: some View {
    let height = size * 0.82
    let lineWidth = max(1.4, size * 0.085)
    let radius = size * 0.22
    let dividerX = size * 0.36

    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(tint)
        .frame(width: dividerX - lineWidth / 2, height: height - 2 * lineWidth)
        .offset(x: lineWidth, y: lineWidth)
      Rectangle()
        .fill(tint)
        .frame(width: lineWidth, height: height - 2 * lineWidth)
        .offset(x: dividerX - lineWidth / 2, y: lineWidth)
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .strokeBorder(tint, lineWidth: lineWidth)
    }
    .frame(width: size, height: height)
    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
  }
}

/// Circular sidebar toggle button (soft circle on hover).
struct KlickSidebarToggleButton: View {
  var tint: Color
  var diameter: CGFloat = 40
  var glyphSize: CGFloat = 20
  var help: String = ""
  var action: () -> Void
  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      KlickSidebarGlyph(size: glyphSize, tint: tint)
        .frame(width: diameter, height: diameter)
        .background(Circle().fill(tint.opacity(isHovering ? 0.12 : 0.0)))
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .help(help)
  }
}
