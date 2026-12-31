import AppKit
import SwiftUI

struct KlickNotchHeroCard<Content: View>: View {
    @AppStorage(AppBundleConfiguration.userAppFontDefaultsKey) private var appFontRawValue = KlickResponseCaptionFont.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userAppBoldTextDefaultsKey) private var appBoldTextEnabled = false
    @AppStorage(AppBundleConfiguration.userInterfaceTextSizeDefaultsKey) private var interfaceTextSizeRawValue = KlickInterfaceTextSize.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userAppTitleFontSizeDefaultsKey) private var appTitleFontSize = 26.0
    @AppStorage(AppBundleConfiguration.userAppBodyFontSizeDefaultsKey) private var appBodyFontSize = 13.0
    @AppStorage(AppBundleConfiguration.userAppSubtextFontSizeDefaultsKey) private var appSubtextFontSize = 11.0

    private var typography: KlickPanelTypography {
        KlickPanelTypography(
            fontRawValue: appFontRawValue,
            boldTextEnabled: appBoldTextEnabled,
            interfaceTextSizeRawValue: interfaceTextSizeRawValue,
            titleFontSize: CGFloat(appTitleFontSize),
            bodyFontSize: CGFloat(appBodyFontSize),
            subtextFontSize: CGFloat(appSubtextFontSize)
        )
    }

    let title: String
    let subtitle: String
    let systemImageName: String
    let accent: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                    Image(systemName: systemImageName)
                        .font(typography.font(size: 18, weight: .black))
                        .foregroundColor(accent)
                        .frame(width: 38, height: 38)
                    .background(Circle().fill(accent.opacity(0.15)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(typography.font(size: 15, weight: .black))
                        .foregroundColor(DS.Colors.textPrimary)
                    Text(subtitle)
                        .font(typography.font(size: 10, weight: .semibold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.12), Color.primary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }
}

struct KlickNotchMetricCard: View {
    @AppStorage(AppBundleConfiguration.userAppFontDefaultsKey) private var appFontRawValue = KlickResponseCaptionFont.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userAppBoldTextDefaultsKey) private var appBoldTextEnabled = false
    @AppStorage(AppBundleConfiguration.userInterfaceTextSizeDefaultsKey) private var interfaceTextSizeRawValue = KlickInterfaceTextSize.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userAppTitleFontSizeDefaultsKey) private var appTitleFontSize = 26.0
    @AppStorage(AppBundleConfiguration.userAppBodyFontSizeDefaultsKey) private var appBodyFontSize = 13.0
    @AppStorage(AppBundleConfiguration.userAppSubtextFontSizeDefaultsKey) private var appSubtextFontSize = 11.0

    private var typography: KlickPanelTypography {
        KlickPanelTypography(
            fontRawValue: appFontRawValue,
            boldTextEnabled: appBoldTextEnabled,
            interfaceTextSizeRawValue: interfaceTextSizeRawValue,
            titleFontSize: CGFloat(appTitleFontSize),
            bodyFontSize: CGFloat(appBodyFontSize),
            subtextFontSize: CGFloat(appSubtextFontSize)
        )
    }

    let title: String
    let value: String
    let detail: String
    let color: Color
    let systemImageName: String
    var isSelected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: systemImageName)
                    .font(typography.font(size: 13, weight: .black))
                    .foregroundColor(isSelected ? .white : color)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(color.opacity(isSelected ? 0.92 : 0.13)))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(value)
                            .font(typography.font(size: 16, weight: .black))
                            .foregroundColor(DS.Colors.textPrimary)
                            .lineLimit(1)
                        Text(title)
                            .font(typography.font(size: 9, weight: .black))
                            .foregroundColor(DS.Colors.textTertiary)
                            .textCase(.uppercase)
                            .lineLimit(1)
                    }
                    Text(detail)
                        .font(typography.font(size: 9, weight: .semibold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isSelected ? color.opacity(0.14) : Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isSelected ? color.opacity(0.50) : color.opacity(0.18), lineWidth: isSelected ? 1.2 : 1)
        )
    }
}

private struct KlickBottomRoundedRectangle: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let radius = min(cornerRadius, rect.width / 2, rect.height / 2)
        var path = Path()

        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - radius),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct KlickRunningAgentIndicator: View {
    let color: Color
    @State private var isAnimating = false

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(color)
                    .frame(width: 4.5, height: 4.5)
                    .scaleEffect(isAnimating ? 1.0 : 0.55)
                    .opacity(isAnimating ? 1.0 : 0.45)
                    .animation(
                        .easeInOut(duration: 0.54)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.13),
                        value: isAnimating
                    )
            }
        }
        .frame(width: 18, height: 10)
        .onAppear { isAnimating = true }
        .onDisappear { isAnimating = false }
        .accessibilityLabel("Running")
    }
}

struct KlickNotchEmptyState: View {
    @AppStorage(AppBundleConfiguration.userAppFontDefaultsKey) private var appFontRawValue = KlickResponseCaptionFont.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userAppBoldTextDefaultsKey) private var appBoldTextEnabled = false
    @AppStorage(AppBundleConfiguration.userInterfaceTextSizeDefaultsKey) private var interfaceTextSizeRawValue = KlickInterfaceTextSize.fallback.rawValue
    @AppStorage(AppBundleConfiguration.userAppTitleFontSizeDefaultsKey) private var appTitleFontSize = 26.0
    @AppStorage(AppBundleConfiguration.userAppBodyFontSizeDefaultsKey) private var appBodyFontSize = 13.0
    @AppStorage(AppBundleConfiguration.userAppSubtextFontSizeDefaultsKey) private var appSubtextFontSize = 11.0
    @AppStorage(AppBundleConfiguration.userAppLineSpacingDefaultsKey) private var appLineSpacing = 2.0

    private var typography: KlickPanelTypography {
        KlickPanelTypography(
            fontRawValue: appFontRawValue,
            boldTextEnabled: appBoldTextEnabled,
            interfaceTextSizeRawValue: interfaceTextSizeRawValue,
            titleFontSize: CGFloat(appTitleFontSize),
            bodyFontSize: CGFloat(appBodyFontSize),
            subtextFontSize: CGFloat(appSubtextFontSize)
        )
    }

    let systemImageName: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: systemImageName)
                .font(typography.font(size: 22, weight: .heavy))
                .foregroundColor(DS.Colors.textSecondary)
            Text(title)
                .font(typography.font(size: 12, weight: .heavy))
                .foregroundColor(DS.Colors.textPrimary)
            Text(subtitle)
                .font(typography.font(size: 10, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .lineSpacing(CGFloat(appLineSpacing))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
    }
}

/// Compact context-usage meter: small fill bar + percent, tooltip with tokens,
/// plus optional active model names below the bar.
struct KlickContextIndicatorView: View {
    let usage: KlickContextUsage?
    var textColor: Color = DS.Colors.textSecondary
    var models: [String] = []
    var contextWindowTokens: Int = 0

    private var windowTokens: Int {
        if let usage, usage.maxTokens > 0 { return usage.maxTokens }
        return contextWindowTokens
    }

    private var modelLineText: String {
        let modelPart = models.joined(separator: " · ")
        guard windowTokens > 0 else { return modelPart }
        let contextPart = "\(Self.compactTokens(windowTokens)) context"
        return modelPart.isEmpty ? contextPart : "\(modelPart) · \(contextPart)"
    }

    var body: some View {
        if let usage, usage.maxTokens > 0 {
            meterRow(validUsage: usage)
                .help(helpText(usage))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(helpText(usage))
        } else {
            meterRow(validUsage: nil)
        }
    }

    private func meterRow(validUsage: KlickContextUsage?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if !models.isEmpty || windowTokens > 0 {
                Text(modelLineText)
                    .clickyInterfaceFont(size: 10, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .allowsHitTesting(false)
            }

            if let validUsage {
                Capsule()
                    .fill(tint(validUsage.percent).opacity(0.22))
                    .frame(minWidth: 60, maxWidth: .infinity)
                    .frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Capsule()
                                .fill(tint(validUsage.percent))
                                .frame(width: max(2, geometry.size.width * CGFloat(validUsage.percent) / 100))
                        }
                    }

                Text(usageLabel(validUsage))
                    .clickyInterfaceFont(size: 10, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Capsule()
                    .fill(textColor.opacity(0.18))
                    .frame(minWidth: 60, maxWidth: .infinity)
                    .frame(height: 5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tint(_ percent: Int) -> Color {
        if percent >= 95 { return .red }
        if percent > 80 { return .orange }
        if percent >= 50 { return .yellow }
        return .green
    }

    private func usageLabel(_ usage: KlickContextUsage) -> String {
        let mark = usage.isEstimated ? "~" : ""
        if usage.percent == 0, usage.usedTokens > 0 { return "\(mark)<1%" }
        return "\(mark)\(usage.percent)%"
    }

    private func helpText(_ usage: KlickContextUsage) -> String {
        let mark = usage.isEstimated ? "~" : ""
        return "Context: \(mark)\(Self.compactTokens(usage.usedTokens)) / \(Self.compactTokens(usage.maxTokens)) tokens (\(usage.percent)%)"
    }

    private static func compactTokens(_ tokens: Int) -> String {
        if tokens >= 1_000_000 { return String(format: "%.1fM", Double(tokens) / 1_000_000) }
        if tokens >= 1_000 { return String(format: "%.1fk", Double(tokens) / 1_000) }
        return "\(tokens)"
    }
}

enum KlickActiveModels {
    static func labels(sessionModel: String? = nil) -> [String] {
        var result: [String] = []

        func appendUnique(_ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !result.contains(trimmed) else { return }
            result.append(trimmed)
        }

        let catalog = KlickModelCatalog.voiceResponseModels
            + KlickModelCatalog.speechModels
            + KlickModelCatalog.codexActionsModels

        let resolvedID: String
        if let sessionModel {
            let trimmedSessionModel = sessionModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSessionModel.isEmpty {
                let normalized = KlickModelCatalog.normalizedModelID(trimmedSessionModel)
                if catalog.contains(where: { $0.id == normalized }) {
                    resolvedID = resolvedModelID(forCatalogModelID: normalized)
                } else {
                    resolvedID = normalized
                }
            } else {
                let selectedID = UserDefaults.standard.string(forKey: "selectedVoiceResponseModel")
                    ?? KlickModelCatalog.defaultVoiceResponseModelID
                resolvedID = resolvedModelID(forCatalogModelID: selectedID)
            }
        } else {
            let selectedID = UserDefaults.standard.string(forKey: "selectedVoiceResponseModel")
                ?? KlickModelCatalog.defaultVoiceResponseModelID
            resolvedID = resolvedModelID(forCatalogModelID: selectedID)
        }

        let resolvedLabel = catalog.first(where: { $0.id == resolvedID })?.label ?? displayModelName(resolvedID)
        appendUnique(resolvedLabel)

        if let ttsProvider = KlickTTSProvider(rawValue: AppBundleConfiguration.ttsProviderRaw()),
           ttsProvider == .localMLXAudio || ttsProvider == .localEndpoint {
            if hasPiperBinary() {
                appendUnique("Piper")
            } else {
                appendUnique(displayModelName(AppBundleConfiguration.localAudioTTSModelID()))
            }
        }

        let sttProviderRaw = UserDefaults.standard.string(
            forKey: AppBundleConfiguration.userVoiceTranscriptionProviderDefaultsKey
        ) ?? "automatic"
        if sttProviderRaw == "local_mlx_audio" || sttProviderRaw == "parakeet" || sttProviderRaw == "automatic" {
            appendUnique(displayModelName(AppBundleConfiguration.localAudioSTTModelID()))
        }

        return result
    }

    private static var shouldBypassOpenAIRealtime: Bool {
        if OpenAIEndpointResolver.usesCustomBaseURL() {
            return true
        }
        switch KlickTTSProvider.resolve(AppBundleConfiguration.ttsProviderRaw()) {
        case .systemVoice, .localMLXAudio:
            return true
        case .mainModel:
            return CompanionManager.isMainModelLocal()
        default:
            return false
        }
    }

    private static func resolvedModelID(forCatalogModelID catalogModelID: String) -> String {
        let option = KlickModelCatalog.voiceResponseModel(withID: catalogModelID)
        if (option.provider == .openAI || option.provider == .codex), !KlickModelCatalog.isSpeechModelID(option.id) {
            return OpenAIEndpointResolver.resolve(modelID: option.id).modelID
        }
        if option.provider == .openAI, KlickModelCatalog.isSpeechModelID(option.id), shouldBypassOpenAIRealtime {
            return OpenAIEndpointResolver.resolve(modelID: KlickModelCatalog.voiceAnalysisModel(withID: option.id).id).modelID
        }
        return option.id
    }

    private static func hasPiperBinary() -> Bool {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("piper/.venv/bin/piper").path,
            "/opt/homebrew/bin/piper",
            "/usr/local/bin/piper"
        ]
        return candidates.contains { fileManager.isExecutableFile(atPath: $0) }
    }

    /// Model id → compact display name: drops the provider prefix (`meta/x` → `x`)
    /// and separates a trailing version with a space (`muse-ember-1.1` → `muse-ember 1.1`).
    private static func displayModelName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var name = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        if let versionRange = name.range(of: #"-\d+(?:\.\d+)+$"#, options: .regularExpression) {
            name.replaceSubrange(versionRange, with: " " + name[versionRange].dropFirst())
        }
        return name
    }
}

/// Decision rules for "stick to bottom" chat auto-scroll.
enum ChatBottomFollowRule {
    static let bottomTolerance: CGFloat = 24

    static func isNearBottom(contentHeight: CGFloat, visibleMaxY: CGFloat) -> Bool {
        contentHeight - visibleMaxY <= bottomTolerance
    }

    /// `true` when the transcript content grew without visible-rect movement and
    /// the view was pinned to the bottom before that growth, so the caller
    /// should scroll to the bottom.
    static func shouldFollowContentGrowth(
        oldContentHeight: CGFloat,
        oldVisibleMaxY: CGFloat,
        newContentHeight: CGFloat,
        newVisibleMaxY: CGFloat,
        isPinnedToBottom: Bool
    ) -> Bool {
        guard newContentHeight > oldContentHeight + 0.5 else { return false }
        guard abs(newVisibleMaxY - oldVisibleMaxY) <= 0.5 else { return false }
        return isPinnedToBottom
    }
}

/// Keeps a chat transcript auto-scrolling only while it is parked at the bottom.
private struct ChatBottomFollowModifier: ViewModifier {
    @Binding var isPinnedToBottom: Bool
    let onFollowBottom: () -> Void

    private struct Snapshot: Equatable {
        var contentHeight: CGFloat
        var visibleMaxY: CGFloat
    }

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: Snapshot.self) { geometry in
            Snapshot(
                contentHeight: geometry.contentSize.height,
                visibleMaxY: geometry.visibleRect.maxY
            )
        } action: { old, new in
            let shouldFollow = ChatBottomFollowRule.shouldFollowContentGrowth(
                oldContentHeight: old.contentHeight,
                oldVisibleMaxY: old.visibleMaxY,
                newContentHeight: new.contentHeight,
                newVisibleMaxY: new.visibleMaxY,
                isPinnedToBottom: isPinnedToBottom
            )
            if shouldFollow {
                onFollowBottom()
                isPinnedToBottom = true
            } else {
                isPinnedToBottom = ChatBottomFollowRule.isNearBottom(
                    contentHeight: new.contentHeight,
                    visibleMaxY: new.visibleMaxY
                )
            }
        }
    }
}

extension View {
    /// Keeps a chat transcript auto-scrolling only while the view is parked at
    /// the bottom. While the user reads older messages, new entries no longer
    /// pull the scroll view back down.
    func chatBottomFollow(isPinnedToBottom: Binding<Bool>, onFollowBottom: @escaping () -> Void) -> some View {
        modifier(ChatBottomFollowModifier(isPinnedToBottom: isPinnedToBottom, onFollowBottom: onFollowBottom))
    }
}
