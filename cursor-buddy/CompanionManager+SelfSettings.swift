//
//  CompanionManager+SelfSettings.swift
//  cursor-buddy
//

import Combine
import Foundation

nonisolated enum OpenClickySelfSettingKind {
    case choice([String])
    case flag
    case percent(range: ClosedRange<Double>, step: Double, defaultValue: Double)
    case step(values: [String], defaultValue: String)
}

nonisolated enum OpenClickySelfSettingWriteTarget {
    case userDefaults(key: String)
    case setter(name: String)

    var executionMethod: String {
        switch self {
        case .userDefaults(let key):
            return "UserDefaults.\(key)"
        case .setter(let name):
            return "CompanionManager.\(name)"
        }
    }
}

nonisolated struct OpenClickySelfSettingDefinition {
    let id: String
    let title: String
    let kind: OpenClickySelfSettingKind
    let writeTarget: OpenClickySelfSettingWriteTarget
    let settingsTab: String
}

nonisolated enum OpenClickySelfSettingValue: Equatable {
    case string(String)
    case bool(Bool)
    case double(Double)

    var logDescription: String {
        switch self {
        case .string(let value):
            return value
        case .bool(let value):
            return value ? "true" : "false"
        case .double(let value):
            return String(format: "%.2f", value)
        }
    }
}

nonisolated struct OpenClickySelfSettingsChangeRequest {
    let settingID: String
    let value: OpenClickySelfSettingValue
    let executionMethod: String
    let settingsTab: String
}

extension CompanionManager {
    // MARK: - Self Settings Catalog

    static let selfSettingsCatalog: [OpenClickySelfSettingDefinition] = [
        // a) interfaceTextSize
        OpenClickySelfSettingDefinition(
            id: "interfaceTextSize",
            title: "interface text size",
            kind: .step(
                values: [
                    OpenClickyInterfaceTextSize.small.rawValue,
                    OpenClickyInterfaceTextSize.medium.rawValue,
                    OpenClickyInterfaceTextSize.large.rawValue,
                    OpenClickyInterfaceTextSize.extraLarge.rawValue
                ],
                defaultValue: OpenClickyInterfaceTextSize.fallback.rawValue
            ),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userInterfaceTextSizeDefaultsKey),
            settingsTab: "Appearance"
        ),

        // b) appBoldText
        OpenClickySelfSettingDefinition(
            id: "appBoldText",
            title: "bold interface text",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAppBoldTextDefaultsKey),
            settingsTab: "Appearance"
        ),

        // c) appFont
        OpenClickySelfSettingDefinition(
            id: "appFont",
            title: "app font",
            kind: .choice([
                OpenClickyResponseCaptionFont.systemRounded.rawValue,
                OpenClickyResponseCaptionFont.systemSerif.rawValue,
                OpenClickyResponseCaptionFont.systemMonospaced.rawValue,
                OpenClickyResponseCaptionFont.avenirRounded.rawValue,
                OpenClickyResponseCaptionFont.avenirNext.rawValue,
                OpenClickyResponseCaptionFont.helveticaNeue.rawValue,
                OpenClickyResponseCaptionFont.georgia.rawValue,
                OpenClickyResponseCaptionFont.baskerville.rawValue,
                OpenClickyResponseCaptionFont.palatino.rawValue,
                OpenClickyResponseCaptionFont.markerFelt.rawValue,
                OpenClickyResponseCaptionFont.chalkboard.rawValue,
                OpenClickyResponseCaptionFont.comicSans.rawValue,
                OpenClickyResponseCaptionFont.noteworthy.rawValue
            ]),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAppFontDefaultsKey),
            settingsTab: "Appearance"
        ),

        // d) glassOpacity
        OpenClickySelfSettingDefinition(
            id: "glassOpacity",
            title: "glass tint",
            kind: .percent(range: 0.1...1.0, step: 0.10, defaultValue: 0.75),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userGlassOpacityDefaultsKey),
            settingsTab: "Appearance"
        ),

        // e) glassFrosting
        OpenClickySelfSettingDefinition(
            id: "glassFrosting",
            title: "glass frosting",
            kind: .percent(range: 0.0...1.0, step: 0.10, defaultValue: 0.20),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userGlassFrostingDefaultsKey),
            settingsTab: "Appearance"
        ),

        // f) voiceVolume
        OpenClickySelfSettingDefinition(
            id: "voiceVolume",
            title: "Klick volume",
            kind: .percent(range: 0.0...1.0, step: 0.10, defaultValue: 1.0),
            writeTarget: .userDefaults(key: AppBundleConfiguration.openClickyVoicePlaybackVolumeDefaultsKey),
            settingsTab: "Basic"
        ),

        // g) voiceResponseCaptions
        OpenClickySelfSettingDefinition(
            id: "voiceResponseCaptions",
            title: "response captions",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userVoiceResponseCaptionsEnabledDefaultsKey),
            settingsTab: "Basic"
        ),

        // h) circleWhileTalking
        OpenClickySelfSettingDefinition(
            id: "circleWhileTalking",
            title: "circle while talking",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userCircleWhileTalkingEnabledDefaultsKey),
            settingsTab: "Basic"
        ),

        // i) circleWhileTalkingRequireClick
        OpenClickySelfSettingDefinition(
            id: "circleWhileTalkingRequireClick",
            title: "click and drag to draw",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userCircleWhileTalkingRequireClickDefaultsKey),
            settingsTab: "Basic"
        ),

        // j) showCursor
        OpenClickySelfSettingDefinition(
            id: "showCursor",
            title: "Klick cursor",
            kind: .flag,
            writeTarget: .setter(name: "setClickyCursorEnabled"),
            settingsTab: "Basic"
        ),

        // k) selfSettingsChange
        OpenClickySelfSettingDefinition(
            id: "selfSettingsChange",
            title: "changing own settings",
            kind: .flag,
            writeTarget: .setter(name: "setSelfSettingsChangeEnabled"),
            settingsTab: "Basic"
        ),

        // l) clickAndType
        OpenClickySelfSettingDefinition(
            id: "clickAndType",
            title: "click and type",
            kind: .flag,
            writeTarget: .setter(name: "setNativeComputerUseEnabled"),
            settingsTab: "Basic"
        ),

        // m) answerMode
        OpenClickySelfSettingDefinition(
            id: "answerMode",
            title: "answer mode",
            kind: .choice([
                OpenClickyAnswerMode.automatic.rawValue,
                OpenClickyAnswerMode.textOnly.rawValue,
                OpenClickyAnswerMode.voiceOnly.rawValue
            ]),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAnswerModeDefaultsKey),
            settingsTab: "Basic"
        ),

        // n) voiceActivationMode
        OpenClickySelfSettingDefinition(
            id: "voiceActivationMode",
            title: "voice controls",
            kind: .choice([
                "push_to_talk",
                "always_wake_word"
            ]),
            writeTarget: .setter(name: "setVoiceActivationMode"),
            settingsTab: "Basic"
        )
    ]

    // MARK: - Resolution

    static func selfSettingDefinition(matching query: String) -> OpenClickySelfSettingDefinition? {
        let normalizedQuery = normalizedSelfSettingKey(query)
        guard !normalizedQuery.isEmpty else { return nil }
        return selfSettingsCatalog.first { definition in
            normalizedSelfSettingKey(definition.id) == normalizedQuery
                || normalizedSelfSettingKey(definition.title) == normalizedQuery
        }
    }

    static func selfSettingsChangeRequest(
        setting: String,
        value: String
    ) -> OpenClickySelfSettingsChangeRequest? {
        guard let definition = selfSettingDefinition(matching: setting) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let resolvedValue: OpenClickySelfSettingValue
        switch definition.kind {
        case .flag:
            let folded = trimmed
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .lowercased()
            switch folded {
            case "on", "true", "1", "yes":
                resolvedValue = .bool(true)
            case "off", "false", "0", "no":
                resolvedValue = .bool(false)
            default:
                return nil
            }

        case .percent(let range, _, _):
            let hasPercentSign = trimmed.hasSuffix("%")
            let numericString = (hasPercentSign ? String(trimmed.dropLast()) : trimmed)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let rawNumber = Double(numericString), rawNumber.isFinite else {
                return nil
            }
            let scaled = (hasPercentSign || rawNumber > 1.0) ? (rawNumber / 100.0) : rawNumber
            let clamped = min(range.upperBound, max(range.lowerBound, scaled))
            let rounded = (clamped * 100.0).rounded() / 100.0
            resolvedValue = .double(rounded)

        case .choice(let allowedValues):
            guard let matched = allowedValues.first(where: {
                $0.caseInsensitiveCompare(trimmed) == .orderedSame
            }) else {
                return nil
            }
            resolvedValue = .string(matched)

        case .step(let orderedValues, _):
            guard let matched = orderedValues.first(where: {
                $0.caseInsensitiveCompare(trimmed) == .orderedSame
            }) else {
                return nil
            }
            resolvedValue = .string(matched)
        }

        return OpenClickySelfSettingsChangeRequest(
            settingID: definition.id,
            value: resolvedValue,
            executionMethod: definition.writeTarget.executionMethod,
            settingsTab: definition.settingsTab
        )
    }

    // MARK: - Execution

    func applySelfSettingChange(_ request: OpenClickySelfSettingsChangeRequest) {
        switch request.settingID {
        case "showCursor":
            if case .bool(let enabled) = request.value {
                setClickyCursorEnabled(enabled)
            }
        case "selfSettingsChange":
            if case .bool(let enabled) = request.value {
                setSelfSettingsChangeEnabled(enabled)
            }
        case "clickAndType":
            if case .bool(let enabled) = request.value {
                setNativeComputerUseEnabled(enabled)
            }
        case "voiceActivationMode":
            if case .string(let rawValue) = request.value,
               let mode = OpenClickyVoiceActivationMode(rawValue: rawValue) {
                setVoiceActivationMode(mode)
            }
        default:
            guard let definition = Self.selfSettingsCatalog.first(where: { $0.id == request.settingID }),
                  case .userDefaults(let key) = definition.writeTarget else {
                return
            }
            switch request.value {
            case .string(let value):
                UserDefaults.standard.set(value, forKey: key)
            case .bool(let value):
                UserDefaults.standard.set(value, forKey: key)
            case .double(let value):
                UserDefaults.standard.set(value, forKey: key)
            }
            objectWillChange.send()
        }
    }

    // MARK: - Helpers

    private static func normalizedSelfSettingKey(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
            .filter { !$0.isWhitespace && $0 != "_" && $0 != "-" }
    }
}
