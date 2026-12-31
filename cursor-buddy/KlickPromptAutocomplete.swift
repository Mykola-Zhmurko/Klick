import SwiftUI

struct KlickPromptAutocompleteOption: Identifiable, Equatable {
  enum Trigger: String {
    case slash = "/"
    case mention = "@"
  }

  let id: String
  let trigger: Trigger
  let title: String
  let subtitle: String
  let completion: String
  let systemImage: String
}

enum KlickPromptAutocomplete {
  private struct Context {
    let trigger: KlickPromptAutocompleteOption.Trigger
    let query: String
  }

  static func options(
    for text: String,
    agents: [KlickAgentDefinition],
    skillSuggestions: [KlickSkillDiscoverySuggestion]
  ) -> [KlickPromptAutocompleteOption] {
    guard let context = context(for: text) else { return [] }

    let baseOptions: [KlickPromptAutocompleteOption]
    switch context.trigger {
    case .slash:
      baseOptions = slashOptions
    case .mention:
      baseOptions = mentionOptions(agents: agents, skillSuggestions: skillSuggestions)
    }

    let query = context.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let filtered = query.isEmpty ? baseOptions : baseOptions.filter { option in
      option.title.lowercased().contains(query)
        || option.subtitle.lowercased().contains(query)
        || option.completion.lowercased().contains(query)
    }
    return filtered
  }

  @discardableResult
  static func acceptFirstOption(
    in text: inout String,
    agents: [KlickAgentDefinition],
    skillSuggestions: [KlickSkillDiscoverySuggestion]
  ) -> Bool {
    guard let option = options(for: text, agents: agents, skillSuggestions: skillSuggestions).first else {
      return false
    }
    apply(option, to: &text)
    return true
  }

  static func apply(_ option: KlickPromptAutocompleteOption, to text: inout String) {
    guard let range = activeTokenRange(in: text) else { return }
    let suffix = text[range.upperBound...]
    let needsSpace = suffix.first.map { !$0.isWhitespace } ?? true
    text.replaceSubrange(range, with: option.completion + (needsSpace ? " " : ""))
  }

  private static func context(for text: String) -> Context? {
    guard let range = activeTokenRange(in: text) else { return nil }
    let token = String(text[range])
    guard let first = token.first else { return nil }
    switch first {
    case "/":
      return Context(trigger: .slash, query: String(token.dropFirst()))
    case "@":
      return Context(trigger: .mention, query: String(token.dropFirst()))
    default:
      return nil
    }
  }

  private static func activeTokenRange(in text: String) -> Range<String.Index>? {
    guard !text.isEmpty else { return nil }
    var start = text.startIndex
    var index = text.startIndex
    while index < text.endIndex {
      if text[index].isWhitespace {
        start = text.index(after: index)
      }
      index = text.index(after: index)
    }
    guard start < text.endIndex else { return nil }
    return start..<text.endIndex
  }

  private static var slashOptions: [KlickPromptAutocompleteOption] {
    [
      KlickPromptAutocompleteOption(id: "slash-agent", trigger: .slash, title: "/agent", subtitle: "Start a background Klick agent task", completion: "/agent", systemImage: "bolt.fill"),
      KlickPromptAutocompleteOption(id: "slash-chat", trigger: .slash, title: "/chat", subtitle: "Keep this in the Klick chat lane", completion: "/chat", systemImage: "bubble.left.and.bubble.right.fill"),
      KlickPromptAutocompleteOption(id: "slash-ask", trigger: .slash, title: "/ask", subtitle: "Ask Klick with current context", completion: "/ask", systemImage: "sparkles"),
      KlickPromptAutocompleteOption(id: "slash-screen", trigger: .slash, title: "/screen", subtitle: "Use current screen context", completion: "/screen", systemImage: "rectangle.dashed"),
      KlickPromptAutocompleteOption(id: "slash-search", trigger: .slash, title: "/search", subtitle: "Search the web through Klick", completion: "/search", systemImage: "magnifyingglass"),
      KlickPromptAutocompleteOption(id: "slash-3d", trigger: .slash, title: "/3d", subtitle: "Generate a 3D object preview", completion: "/3d", systemImage: "cube.fill"),
      KlickPromptAutocompleteOption(id: "slash-gmail", trigger: .slash, title: "/gmail", subtitle: "Use Klick's gog Gmail workflow", completion: "/gmail", systemImage: "envelope.fill"),
      KlickPromptAutocompleteOption(id: "slash-skill", trigger: .slash, title: "/skill", subtitle: "Ask Klick to use or install a skill", completion: "/skill", systemImage: "wrench.and.screwdriver.fill")
    ]
  }

  private static func mentionOptions(
    agents: [KlickAgentDefinition],
    skillSuggestions: [KlickSkillDiscoverySuggestion]
  ) -> [KlickPromptAutocompleteOption] {
    let agentOptions = agents.map { agent in
      KlickPromptAutocompleteOption(
        id: "agent-\(agent.slug)",
        trigger: .mention,
        title: "@\(agent.metadata.displayName)",
        subtitle: agent.metadata.description.isEmpty ? "Klick specialist" : agent.metadata.description,
        completion: "@\(agent.slug)",
        systemImage: "person.crop.circle.badge.checkmark"
      )
    }

    var seenSkillIDs = Set<String>()
    let skillOptions = skillSuggestions.compactMap { suggestion -> KlickPromptAutocompleteOption? in
      let id = suggestion.id.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !id.isEmpty, !seenSkillIDs.contains(id.lowercased()) else { return nil }
      seenSkillIDs.insert(id.lowercased())
      return KlickPromptAutocompleteOption(
        id: "skill-\(id)",
        trigger: .mention,
        title: "@\(suggestion.chipTitle ?? suggestion.title)",
        subtitle: "Skill · \(suggestion.detail)",
        completion: "@skill:\(id)",
        systemImage: suggestion.systemImage ?? "puzzlepiece.extension.fill"
      )
    }

    return agentOptions + skillOptions
  }
}

struct KlickPromptAutocompletePanel: View {
  private static let visibleOptionLimit = 5
  private static let estimatedOptionHeight: CGFloat = 42
  private static let optionSpacing: CGFloat = 4
  private static let chromePadding: CGFloat = 10

  let options: [KlickPromptAutocompleteOption]
  let select: (KlickPromptAutocompleteOption) -> Void

  var body: some View {
    if !options.isEmpty {
      ScrollView {
        VStack(alignment: .leading, spacing: Self.optionSpacing) {
          ForEach(options) { option in
            Button {
              select(option)
            } label: {
              HStack(spacing: 8) {
                Image(systemName: option.systemImage)
                  .clickyInterfaceFont(size: 11, weight: .bold)
                  .foregroundColor(DS.Colors.accentText)
                  .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                  Text(option.title)
                    .clickyInterfaceFont(size: 11, weight: .heavy)
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                  Text(option.subtitle)
                    .clickyInterfaceFont(size: 9, weight: .semibold)
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("Tab")
                  .clickyInterfaceFont(size: 8, weight: .black, design: .rounded)
                  .foregroundColor(DS.Colors.textTertiary)
                  .padding(.horizontal, 5)
                  .padding(.vertical, 3)
                  .background(Capsule(style: .continuous).fill(Color.white.opacity(0.08)))
              }
              .padding(.horizontal, 9)
              .padding(.vertical, 7)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
          }
        }
      }
      .frame(maxHeight: maxPanelHeight)
      .padding(5)
      .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DS.Colors.surface1.opacity(0.98)))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DS.Colors.borderSubtle, lineWidth: 0.8))
      .shadow(color: Color.black.opacity(0.22), radius: 16, x: 0, y: 8)
    }
  }

  private var maxPanelHeight: CGFloat {
    let visibleCount = min(options.count, Self.visibleOptionLimit)
    let rows = CGFloat(visibleCount) * Self.estimatedOptionHeight
    let spacing = CGFloat(max(visibleCount - 1, 0)) * Self.optionSpacing
    return rows + spacing + Self.chromePadding
  }
}

// MARK: - Word-based undo for prompt text fields

/// Word-by-word undo/redo for SwiftUI text fields: Cmd+Z removes the last word,
/// Cmd+Shift+Z restores it. A snapshot is stored whenever a word is completed
/// (text ends with whitespace) or the field is cleared.
struct KlickWordUndoHistory {
  private var snapshots: [String] = [""]
  private var redoStack: [String] = []

  mutating func record(_ text: String) {
    guard text != snapshots.last else { return }
    redoStack.removeAll()
    guard text.isEmpty || text.last?.isWhitespace == true else { return }
    guard text.count > (snapshots.last?.count ?? 0) else { return }
    snapshots.append(text)
  }

  mutating func undo(_ text: inout String) -> Bool {
    guard let last = snapshots.last else { return false }
    if text != last {
      redoStack.append(text)
      text = last
      return true
    }
    guard snapshots.count > 1 else { return false }
    redoStack.append(text)
    snapshots.removeLast()
    text = snapshots.last ?? ""
    return true
  }

  mutating func redo(_ text: inout String) -> Bool {
    guard let next = redoStack.popLast() else { return false }
    if snapshots.last != text { snapshots.append(text) }
    snapshots.append(next)
    text = next
    return true
  }
}

private struct KlickWordUndoModifier: ViewModifier {
  @Binding var text: String
  @State private var history = KlickWordUndoHistory()

  func body(content: Content) -> some View {
    content
      .onChange(of: text) { _, newValue in
        history.record(newValue)
      }
      .onKeyPress(phases: .down) { keyPress in
        guard keyPress.modifiers.contains(.command) else { return .ignored }
        guard keyPress.key == "z" || keyPress.characters.lowercased() == "z" else { return .ignored }
        if keyPress.modifiers.contains(.shift) {
          _ = history.redo(&text)
        } else {
          _ = history.undo(&text)
        }
        return .handled
      }
  }
}

extension View {
  /// Cmd+Z removes the last word, Cmd+Shift+Z restores it.
  func klickWordUndo(text: Binding<String>) -> some View {
    modifier(KlickWordUndoModifier(text: text))
  }
}
