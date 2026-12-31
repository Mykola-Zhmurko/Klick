import AppKit
import SwiftUI
import OCCore

struct CodexAgentModePanelSection: View {
    @ObservedObject var session: CodexAgentSession
    var activeDockItem: ClickyAgentDockItem?
    var knowledgeIndex: OCCore.WikiManager.Index
    var responseCard: ClickyResponseCard?
    var transcriptionProviderDisplayName: String
    var transcriptionProviderID: String
    var setVoiceTranscriptionProvider: (String) -> Void
    var isClickyCursorEnabled: Bool
    var setClickyCursorEnabled: (Bool) -> Void
    var isAdvancedModeEnabled: Bool
    var setAdvancedModeEnabled: (Bool) -> Void
    var selectedCompanionModelID: String
    var setSelectedCompanionModel: (String) -> Void
    var selectedComputerUseModelID: String
    var setSelectedComputerUseModel: (String) -> Void
    var submitAgentPrompt: (String) -> Void
    var setAnthropicAPIKey: (String) -> Void
    var setElevenLabsAPIKey: (String) -> Void
    var setElevenLabsVoiceID: (String) -> Void
    var setAssemblyAIAPIKey: (String) -> Void
    var setDeepgramAPIKey: (String) -> Void
    var setCodexAgentAPIKey: (String) -> Void
    var replayOnboarding: () -> Void
    var quitClicky: () -> Void
    var openHUD: () -> Void
    var openMemory: () -> Void
    var dismissResponseCard: () -> Void
    var runSuggestedNextAction: (String) -> Void
    var prepareVoiceFollowUp: () -> Void
    var openFeedback: () -> Void
    var showSettings: () -> Void
    @State private var prompt = ""
    private static let inlineResponseBottomID = "inline-agent-response-bottom"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: statusColor.opacity(0.55), radius: 4)

                Text("Ask Agent")
                    .clickyInterfaceFont(size: 12, weight: .semibold)
                    .foregroundColor(DS.Colors.textPrimary)

                Spacer()

                Text(session.status.label)
                    .clickyInterfaceFont(size: 10, weight: .medium)
                    .foregroundColor(DS.Colors.textTertiary)
            }

            Text(summaryText)
                .clickyInterfaceFont(size: 11)
                .foregroundColor(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            stageStatusRow

            TextField("Ask Klick to do something...", text: $prompt, axis: .vertical)
                .lineLimit(1...8)
                .textFieldStyle(.plain)
                .clickyInterfaceFont(size: 12)
                .foregroundColor(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                        .stroke(DS.Colors.borderSubtle, lineWidth: 0.5)
                )
                .onSubmit(runPrompt)
                .onKeyPress(.return, phases: .down) { keyPress in
                    if keyPress.modifiers.contains(.shift) {
                        prompt.append("\n")
                        return .handled
                    }
                    runPrompt()
                    return .handled
                }

            Text("Shift + Enter: new line")
                .clickyInterfaceFont(size: 10, weight: .medium)
                .foregroundColor(DS.Colors.textSecondary)
                .allowsHitTesting(false)

            if let error = visibleInlineErrorMessage {
                Text(error)
                    .clickyInterfaceFont(size: 10)
                    .foregroundColor(DS.Colors.destructiveText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if shouldShowInlineAgentResponse {
                inlineAgentResponse
            }

            if shouldShowNextStepChoices {
                nextStepChoices
            }

            HStack(spacing: 8) {
                Button(action: openHUD) {
                    Label("Chat", systemImage: "message")
                        .clickyInterfaceFont(size: 11, weight: .semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .foregroundColor(DS.Colors.textSecondary)
                .background(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )

                Button(action: runPrompt) {
                    Image(systemName: "paperplane.fill")
                        .clickyInterfaceFont(size: 12, weight: .bold)
                        .frame(width: 42, height: 30)
                }
                .buttonStyle(.plain)
                .pointerCursor(isEnabled: canRun)
                .foregroundColor(DS.Colors.textOnAccent)
                .background(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                        .fill(canRun ? DS.Colors.accent : DS.Colors.accent.opacity(0.35))
                )
                .disabled(!canRun)
                .accessibilityLabel("Send prompt")
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                .stroke(DS.Colors.borderSubtle, lineWidth: 0.5)
        )
    }

    private var canRun: Bool {
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shouldShowInlineAgentResponse: Bool {
        activeDockItem != nil || inlineAgentResponseText != nil || session.status == .starting || session.status == .running
    }

    private var inlineAgentResponseText: String? {
        session.entries.last(where: { entry in
            switch entry.role {
            case .assistant, .plan, .command, .system:
                return !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .user:
                return false
            }
        })?.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var inlineAgentResponse: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text("AGENT")
                    .clickyInterfaceFont(size: 9, weight: .heavy, design: .rounded)
                    .kerning(1.2)
                    .foregroundColor(activeDockItem?.accentTheme.cursorColor ?? DS.Colors.textTertiary)

                Spacer()

                Text(statusBadgeText)
                    .clickyInterfaceFont(size: 9, weight: .semibold)
                    .foregroundColor(statusBadgeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(statusBadgeColor.opacity(0.16)))
            }

            Text(inlineOverlayTitle)
                .clickyInterfaceFont(size: 11, weight: .semibold)
                .foregroundColor(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Stage: \(inlineStageLabel)")
                    .clickyInterfaceFont(size: 10, weight: .semibold)
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)

                if let statusLine = inlineStatusLine {
                    Text("\(inlineStatusLineLabel): \(statusLine)")
                        .clickyInterfaceFont(size: 10, weight: .regular)
                        .foregroundColor(DS.Colors.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(inlineOverlayCaption)
                            .clickyInterfaceFont(size: 11, weight: .medium)
                            .foregroundColor(DS.Colors.textPrimary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Color.clear
                            .frame(height: 1)
                            .id(Self.inlineResponseBottomID)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 78, alignment: .topLeading)
                .mask(CodexInlineResponseScrollFadeMask())
                .onAppear { scrollInlineResponseToBottom(proxy, animated: false) }
                .onChange(of: inlineOverlayCaption) { _, _ in
                    scrollInlineResponseToBottom(proxy, animated: true)
                }
            }

            if !inlineSuggestedActions.isEmpty {
                // H13: de-duplicate suggested actions so ForEach(id: \.self) can
                // never trap on duplicate titles emitted by the model.
                let uniqueActions = NSOrderedSet(array: inlineSuggestedActions).compactMap { $0 as? String }
                HStack(spacing: 6) {
                    ForEach(uniqueActions, id: \.self) { actionTitle in
                        Button(actionTitle) {
                            runSuggestedNextAction(actionTitle)
                        }
                        .buttonStyle(.plain)
                        .clickyInterfaceFont(size: 10, weight: .semibold)
                        .foregroundColor(DS.Colors.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.07))
                        )
                    }
                }
            }

            HStack(spacing: 6) {
                Button {
                    prepareVoiceFollowUp()
                } label: {
                    Label("Voice", systemImage: "mic")
                }
                .buttonStyle(.plain)
                .clickyInterfaceFont(size: 10, weight: .semibold)
                .foregroundColor(DS.Colors.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )

                Button {
                    openHUD()
                } label: {
                    Label("Text", systemImage: "text.cursor")
                }
                .buttonStyle(.plain)
                .clickyInterfaceFont(size: 10, weight: .semibold)
                .foregroundColor(DS.Colors.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .stroke(DS.Colors.borderSubtle.opacity(0.75), lineWidth: 0.5)
        )
    }

    private var statusBadgeText: String {
        if let item = activeDockItem {
            switch item.status {
            case .starting: return "Starting"
            case .running: return "Working"
            case .done: return "Done"
            case .failed: return "Attention"
            }
        }
        return inlineAgentResponseLabel
    }

    private var statusBadgeColor: Color {
        if let item = activeDockItem {
            switch item.status {
            case .starting, .running: return item.accentTheme.cursorColor
            case .done: return Color(hex: "#65D28B")
            case .failed: return Color(hex: "#FF7D85")
            }
        }
        return DS.Colors.textTertiary
    }

    private var inlineOverlayTitle: String {
        let fallback = session.lastSubmittedPromptText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = activeDockItem?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? fallback
        return title.isEmpty ? "Agent task" : title
    }

    private var inlineStageLabel: String {
        activeDockItem?.progressStageLabel ?? session.progressStage.label
    }

    private var inlineStatusLine: String? {
        if let item = activeDockItem {
            let lines = (item.activityStatusLines + [item.progressStepText ?? ""])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return lines.first
        }
        return nil
    }

    private var inlineStatusLineLabel: String {
        "Step"
    }

    private var inlineOverlayCaption: String {
        if let caption = activeDockItem?.caption?.trimmingCharacters(in: .whitespacesAndNewlines),
           !caption.isEmpty {
            return caption
        }
        return inlineAgentResponseText ?? inlineAgentPlaceholder
    }


    private func scrollInlineResponseToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            let action = {
                proxy.scrollTo(Self.inlineResponseBottomID, anchor: .bottom)
            }
            if animated {
                withAnimation(.easeOut(duration: 0.18), action)
            } else {
                action()
            }
        }
    }

    private var inlineSuggestedActions: [String] {
        activeDockItem?.suggestedNextActions ?? []
    }

    private var inlineAgentResponseLabel: String {
        switch session.status {
        case .starting:
            return "STARTING"
        case .running:
            return "WORKING"
        case .failed:
            return "NEEDS ATTENTION"
        case .ready:
            return "AGENT"
        case .stopped:
            return "OFFLINE"
        }
    }

    private var inlineAgentPlaceholder: String {
        switch session.status {
        case .starting:
            return "Starting the agent..."
        case .running:
            return "Working through the task..."
        case .failed:
            return "Open chat for details."
        case .ready:
            return "Ready."
        case .stopped:
            return "Agent is offline."
        }
    }

    private var summaryText: String {
        if visibleInlineErrorMessage != nil {
            return "Agent stopped. Open chat for details."
        }
        return "Ask for coding, research, writing, or app tasks."
    }

    private var stageStatusRow: some View {
        HStack(spacing: 6) {
            Text("Stage")
                .clickyInterfaceFont(size: 9, weight: .bold)
                .foregroundColor(DS.Colors.textTertiary)
            Text(session.progressStage.label)
                .clickyInterfaceFont(size: 9, weight: .semibold)
                .foregroundColor(DS.Colors.textSecondary)
        }
    }

    private var shouldShowNextStepChoices: Bool {
        switch session.status {
        case .ready, .failed:
            return session.hasVisibleActivity
        case .starting, .running, .stopped:
            return false
        }
    }

    private var nextStepChoices: some View {
        HStack(spacing: 8) {
            compactChoiceButton(
                title: "Voice follow-up",
                systemImage: "mic"
            ) {
                prepareVoiceFollowUp()
            }

            compactChoiceButton(
                title: "Open chat",
                systemImage: "message"
            ) {
                openHUD()
            }
        }
    }

    private func compactChoiceButton(
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .clickyInterfaceFont(size: 10, weight: .semibold)
                .foregroundColor(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                        .stroke(DS.Colors.borderSubtle.opacity(0.8), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private var visibleInlineErrorMessage: String? {
        guard let lastErrorMessage = session.lastErrorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !lastErrorMessage.isEmpty else {
            return nil
        }

        let foldedMessage = lastErrorMessage.lowercased()
        if foldedMessage.contains("agent session token") || foldedMessage.contains("sync keys") {
            return nil
        }

        return lastErrorMessage
    }

    private var statusColor: Color {
        switch session.status {
        case .ready: return DS.Colors.accentText
        case .running, .starting: return Color.yellow
        case .failed: return DS.Colors.destructiveText
        case .stopped: return DS.Colors.textTertiary
        }
    }

    private func runPrompt() {
        guard canRun else { return }
        let submitted = prompt
        prompt = ""
        submitAgentPrompt(submitted)
    }
}

private struct CodexInlineResponseScrollFadeMask: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .black, location: 0.05),
                .init(color: .black, location: 0.95),
                .init(color: .clear, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

struct CodexAgentModeSettingsSheet: View {
    @ObservedObject var session: CodexAgentSession
    @AppStorage(ClickyAccentTheme.userDefaultsKey) private var selectedAccentThemeID = ClickyAccentTheme.blue.rawValue
    @State private var userAnthropicAPIKey = ""
    @State private var userElevenLabsAPIKey = ""
    @AppStorage(AppBundleConfiguration.userElevenLabsVoiceIDDefaultsKey) private var userElevenLabsVoiceID = ""
    @State private var userCodexAgentAPIKey = ""
    @State private var userAssemblyAIAPIKey = ""
    @State private var userDeepgramAPIKey = ""
    var knowledgeIndex: OCCore.WikiManager.Index
    var responseCard: ClickyResponseCard?
    var transcriptionProviderDisplayName: String
    var transcriptionProviderID: String
    var setVoiceTranscriptionProvider: (String) -> Void
    var isClickyCursorEnabled: Bool
    var setClickyCursorEnabled: (Bool) -> Void
    var isAdvancedModeEnabled: Bool
    var setAdvancedModeEnabled: (Bool) -> Void
    var selectedCompanionModelID: String
    var setSelectedCompanionModel: (String) -> Void
    var selectedComputerUseModelID: String
    var setSelectedComputerUseModel: (String) -> Void
    var setAnthropicAPIKey: (String) -> Void
    var setElevenLabsAPIKey: (String) -> Void
    var setElevenLabsVoiceID: (String) -> Void
    var setAssemblyAIAPIKey: (String) -> Void
    var setDeepgramAPIKey: (String) -> Void
    var setCodexAgentAPIKey: (String) -> Void
    var replayOnboarding: () -> Void
    var quitClicky: () -> Void
    var openHUD: () -> Void
    var openMemory: () -> Void
    var dismissResponseCard: () -> Void
    var runSuggestedNextAction: (String) -> Void
    var prepareVoiceFollowUp: () -> Void
    var openFeedback: () -> Void
    var closeSettings: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            settingsHeader

            settingsDivider

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    settingsSection(
                        title: "Response reasoning model",
                        subtitle: "Chooses the text model behind Klick's spoken replies. Realtime speech models live in Voice settings."
                    ) {
                        modelOptionGrid(
                            options: KlickModelCatalog.voiceResponseModels,
                            selectedModelID: selectedCompanionModelID,
                            select: setSelectedCompanionModel
                        )
                    }

                    if isAdvancedModeEnabled {
                        settingsSection(
                            title: "Screen pointing model",
                            subtitle: "The model that finds things on screen. Claude uses Anthropic Computer Use; Codex uses your ChatGPT sign-in and sees the screen as an image."
                        ) {
                            modelOptionGrid(
                                options: KlickModelCatalog.computerUseModels,
                                selectedModelID: selectedComputerUseModelID,
                                select: setSelectedComputerUseModel
                            )
                        }

                        settingsSection(
                            title: "Coding and actions model",
                            subtitle: "The model for bigger agent tasks that need tools, files, research, or coding. Uses your ChatGPT sign-in when no OpenAI key is set."
                        ) {
                            VStack(spacing: 7) {
                                modelOptionGrid(
                                    options: KlickModelCatalog.codexActionsModels,
                                    selectedModelID: session.model,
                                    select: session.setModel
                                )

                                if session.resolvedModel != session.model {
                                    Text("Active model: \(session.resolvedModel)")
                                        .clickyInterfaceFont(size: 10, weight: .medium)
                                        .foregroundColor(DS.Colors.textSecondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                settingsActionButton(
                                    title: "Open Agent chat",
                                    systemImage: "message",
                                    action: {
                                        dismissSettings()
                                        openHUD()
                                    }
                                )
                            }
                        }

                        settingsSection(
                            title: "API keys",
                            subtitle: "Optional. Leave blank to use your Claude Code or Codex sign-in when available."
                        ) {
                            VStack(spacing: 7) {
                                settingsSecureField(
                                    label: "Anthropic key",
                                    placeholder: "Voice responses",
                                    systemImage: "waveform",
                                    value: Binding(
                                        get: { userAnthropicAPIKey },
                                        set: { newValue in
                                            userAnthropicAPIKey = newValue
                                            setAnthropicAPIKey(newValue)
                                        }
                                    )
                                )

                                settingsSecureField(
                                    label: "ElevenLabs key",
                                    placeholder: "Voice playback",
                                    systemImage: "speaker.wave.2",
                                    value: Binding(
                                        get: { userElevenLabsAPIKey },
                                        set: { newValue in
                                            userElevenLabsAPIKey = newValue
                                            setElevenLabsAPIKey(newValue)
                                        }
                                    )
                                )

                                settingsSecureField(
                                    label: "AssemblyAI key",
                                    placeholder: "Streaming transcription",
                                    systemImage: "waveform",
                                    value: Binding(
                                        get: { userAssemblyAIAPIKey },
                                        set: { newValue in
                                            userAssemblyAIAPIKey = newValue
                                            setAssemblyAIAPIKey(newValue)
                                        }
                                    )
                                )

                                settingsSecureField(
                                    label: "Deepgram key",
                                    placeholder: "Streaming transcription",
                                    systemImage: "waveform",
                                    value: Binding(
                                        get: { userDeepgramAPIKey },
                                        set: { newValue in
                                            userDeepgramAPIKey = newValue
                                            setDeepgramAPIKey(newValue)
                                        }
                                    )
                                )

                                settingsTextField(
                                    label: "ElevenLabs voice ID",
                                    placeholder: "Voice ID",
                                    systemImage: "person.wave.2",
                                    value: Binding(
                                        get: { userElevenLabsVoiceID },
                                        set: { newValue in
                                            userElevenLabsVoiceID = newValue
                                            setElevenLabsVoiceID(newValue)
                                        }
                                    )
                                )

                                settingsSecureField(
                                    label: "Codex/OpenAI key",
                                    placeholder: "Coding and actions",
                                    systemImage: "terminal",
                                    value: Binding(
                                        get: { userCodexAgentAPIKey },
                                        set: { newValue in
                                            userCodexAgentAPIKey = newValue
                                            setCodexAgentAPIKey(newValue)
                                        }
                                    )
                                )
                            }
                        }
                    }

                    settingsSection(
                        title: "Companion",
                        subtitle: "The passive companion controls now live here instead of taking up room in the main panel."
                    ) {
                        VStack(spacing: 8) {
                            settingsValueRow(
                                label: "Transcription provider",
                                systemImage: "waveform",
                                value: transcriptionProviderDisplayName
                            )

                            transcriptionProviderGrid

                            clickyCursorToggleRow
                        }
                    }

                    if isAdvancedModeEnabled {
                        ClickyKnowledgeIndexSummaryView(index: knowledgeIndex, openMemory: openMemory)

                        if let responseCard {
                            ClickyResponseCardCompactView(
                                card: responseCard,
                                actionHandlers: ClickyResponseCardActionHandlers(
                                    dismiss: dismissResponseCard,
                                    runSuggestedNextAction: { actionTitle in
                                        dismissSettings()
                                        runSuggestedNextAction(actionTitle)
                                    },
                                    openTextFollowUp: {
                                        dismissSettings()
                                        openHUD()
                                    },
                                    openVoiceFollowUp: {
                                        dismissSettings()
                                        prepareVoiceFollowUp()
                                    }
                                )
                            )
                        }
                    }

                    settingsActionButton(
                        title: "Report issues and star on GitHub",
                        systemImage: "star.bubble",
                        action: openFeedback
                    )

                    settingsSection(
                        title: "App",
                        subtitle: "Low-frequency app actions stay tucked away here."
                    ) {
                        VStack(spacing: 7) {
                            settingsActionButton(
                                title: "Play onboarding again",
                                systemImage: "play.circle",
                                isDisabled: true,
                                action: {}
                            )

                            settingsActionButton(
                                title: "Quit Klick",
                                systemImage: "power",
                                isDestructive: true,
                                action: quitClicky
                            )
                        }
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 7)
            }
        }
        .frame(
            minWidth: 356,
            maxWidth: .infinity,
            minHeight: 319,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(DS.Colors.background)
        )
        .animation(.easeOut(duration: 0.15), value: selectedAccentThemeID)
        .onAppear {
            userAnthropicAPIKey = AppBundleConfiguration.anthropicAPIKey() ?? ""
            userElevenLabsAPIKey = AppBundleConfiguration.elevenLabsAPIKey() ?? ""
            userCodexAgentAPIKey = AppBundleConfiguration.openAIAPIKey() ?? ""
            userAssemblyAIAPIKey = AppBundleConfiguration.assemblyAIAPIKey() ?? ""
            userDeepgramAPIKey = AppBundleConfiguration.deepgramAPIKey() ?? ""
        }
    }

    private var settingsHeader: some View {
        HStack(spacing: 8) {
            Button(action: dismissSettings) {
                Image(systemName: "chevron.left")
                    .clickyInterfaceFont(size: 10, weight: .bold)
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(width: 20, height: 20)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .accessibilityLabel("Back")

            Text("Settings")
                .clickyInterfaceFont(size: 14, weight: .bold)
                .foregroundColor(DS.Colors.textPrimary)

            Spacer()

            Button(action: dismissSettings) {
                Image(systemName: "xmark")
                    .clickyInterfaceFont(size: 9, weight: .bold)
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(width: 20, height: 20)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .accessibilityLabel("Close settings")
        }
        .padding(.horizontal, 7)
        .padding(.top, 12)
        .padding(.bottom, 11)
    }

    private func dismissSettings() {
        if let closeSettings {
            closeSettings()
        } else {
            dismiss()
        }
    }

    private var settingsDivider: some View {
        Divider()
            .background(DS.Colors.borderSubtle)
            .padding(.horizontal, 12)
    }

    private func settingsSection<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .clickyInterfaceFont(size: 12, weight: .bold)
                    .foregroundColor(DS.Colors.textSecondary)
                Text(subtitle)
                    .clickyInterfaceFont(size: 9, weight: .medium)
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(DS.Colors.borderSubtle.opacity(0.7), lineWidth: 1)
        )
    }

    private func modelOptionGrid(
        options: [KlickModelOption],
        selectedModelID: String,
        select: @escaping (String) -> Void
    ) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 6),
            GridItem(.flexible(), spacing: 6)
        ]

        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(options) { option in
                modelOptionButton(option: option, isSelected: selectedModelID == option.id) {
                    select(option.id)
                }
            }
        }
    }

    private func modelOptionButton(
        option: KlickModelOption,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(option.label)
                        .clickyInterfaceFont(size: 9, weight: .semibold)
                        .foregroundColor(isSelected ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Spacer(minLength: 4)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .clickyInterfaceFont(size: 9, weight: .bold)
                            .foregroundColor(DS.Colors.accentText)
                    }
                }

                Text(option.provider.displayName)
                    .clickyInterfaceFont(size: 8, weight: .medium)
                    .foregroundColor(DS.Colors.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? DS.Colors.accentText.opacity(0.14) : Color.white.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isSelected ? DS.Colors.accentText.opacity(0.7) : DS.Colors.borderSubtle.opacity(0.75), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private var transcriptionProviderGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 6),
            GridItem(.flexible(), spacing: 6)
        ]

        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(BuddyTranscriptionProviderFactory.providerIDsForSelectionGrid()) { option in
                Button {
                    setVoiceTranscriptionProvider(option.rawValue)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(option.label)
                                .clickyInterfaceFont(size: 9, weight: .semibold)
                                .foregroundColor(transcriptionProviderID == option.rawValue ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if transcriptionProviderID == option.rawValue {
                                Image(systemName: "checkmark")
                                    .clickyInterfaceFont(size: 9, weight: .bold)
                                    .foregroundColor(DS.Colors.accentText)
                            }
                        }

                        Text(option.subtitle)
                            .clickyInterfaceFont(size: 8, weight: .medium)
                            .foregroundColor(DS.Colors.textTertiary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(transcriptionProviderID == option.rawValue ? DS.Colors.accentText.opacity(0.14) : Color.white.opacity(0.055))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(transcriptionProviderID == option.rawValue ? DS.Colors.accentText.opacity(0.7) : DS.Colors.borderSubtle.opacity(0.75), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
    }

    private func settingsSecureField(label: String, placeholder: String, systemImage: String, value: Binding<String>) -> some View {
        settingsEditableField(label: label, placeholder: placeholder, systemImage: systemImage) {
            SecureField(placeholder, text: value)
                .textFieldStyle(.plain)
                .clickyInterfaceFont(size: 9, weight: .medium)
                .foregroundColor(DS.Colors.textPrimary)
        }
    }

    private func settingsTextField(label: String, placeholder: String, systemImage: String, value: Binding<String>) -> some View {
        settingsEditableField(label: label, placeholder: placeholder, systemImage: systemImage) {
            TextField(placeholder, text: value)
                .textFieldStyle(.plain)
                .clickyInterfaceFont(size: 9, weight: .medium)
                .foregroundColor(DS.Colors.textPrimary)
        }
    }

    private func settingsEditableField<Field: View>(
        label: String,
        placeholder: String,
        systemImage: String,
        @ViewBuilder field: () -> Field
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .clickyInterfaceFont(size: 10, weight: .medium)
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(width: 13)

                Text(label)
                    .clickyInterfaceFont(size: 9, weight: .semibold)
                    .foregroundColor(DS.Colors.textSecondary)
            }

            field()
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(DS.Colors.borderSubtle.opacity(0.75), lineWidth: 1)
                )
        }
    }

    private func settingsValueRow(label: String, systemImage: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .clickyInterfaceFont(size: 11, weight: .medium)
                .foregroundColor(DS.Colors.textTertiary)
                .frame(width: 14)

            Text(label)
                .clickyInterfaceFont(size: 10, weight: .semibold)
                .foregroundColor(DS.Colors.textSecondary)

            Spacer()

            Text(value)
                .clickyInterfaceFont(size: 9, weight: .medium)
                .foregroundColor(DS.Colors.textTertiary)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
    }

    private var clickyCursorToggleRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "cursorarrow")
                .clickyInterfaceFont(size: 11, weight: .medium)
                .foregroundColor(DS.Colors.textTertiary)
                .frame(width: 14)

            Text("Show Klick")
                .clickyInterfaceFont(size: 10, weight: .semibold)
                .foregroundColor(DS.Colors.textSecondary)

            Spacer()

            Toggle("", isOn: Binding(
                get: { isClickyCursorEnabled },
                set: { setClickyCursorEnabled($0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(DS.Colors.accent)
            .scaleEffect(0.7)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
    }

    private func settingsActionButton(
        title: String,
        systemImage: String,
        isDestructive: Bool = false,
        isDisabled: Bool = false,
        showsChevron: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .clickyInterfaceFont(size: 11, weight: .medium)
                    .frame(width: 14)
                Text(title)
                    .clickyInterfaceFont(size: 12, weight: .bold)
                Spacer()
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .clickyInterfaceFont(size: 11, weight: .bold)
                }
            }
            .foregroundColor(isDestructive ? Color(hex: "#FF6369") : DS.Colors.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(DS.Colors.borderSubtle.opacity(0.7), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .pointerCursor(isEnabled: !isDisabled)
    }
}
