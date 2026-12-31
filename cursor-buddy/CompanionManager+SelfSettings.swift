//
//  CompanionManager+SelfSettings.swift
//  cursor-buddy
//

import Combine
import Foundation

nonisolated enum KlickSelfSettingKind {
    case choice([String])
    case flag
    case percent(range: ClosedRange<Double>, step: Double, defaultValue: Double)
    case step(values: [String], defaultValue: String)
}

nonisolated enum KlickSelfSettingWriteTarget {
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

nonisolated struct KlickSelfSettingDefinition {
    let id: String
    let title: String
    let kind: KlickSelfSettingKind
    let writeTarget: KlickSelfSettingWriteTarget
    let settingsTab: String
}

nonisolated enum KlickSelfSettingValue: Equatable {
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

nonisolated struct KlickSelfSettingsChangeRequest {
    let settingID: String
    let value: KlickSelfSettingValue
    let executionMethod: String
    let settingsTab: String
}

extension CompanionManager {
    // MARK: - Self Settings Catalog

    static let selfSettingsCatalog: [KlickSelfSettingDefinition] = [
        // a) interfaceTextSize
        KlickSelfSettingDefinition(
            id: "interfaceTextSize",
            title: "interface text size",
            kind: .step(
                values: [
                    KlickInterfaceTextSize.small.rawValue,
                    KlickInterfaceTextSize.medium.rawValue,
                    KlickInterfaceTextSize.large.rawValue,
                    KlickInterfaceTextSize.extraLarge.rawValue
                ],
                defaultValue: KlickInterfaceTextSize.fallback.rawValue
            ),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userInterfaceTextSizeDefaultsKey),
            settingsTab: "Appearance"
        ),

        // b) appBoldText
        KlickSelfSettingDefinition(
            id: "appBoldText",
            title: "bold interface text",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAppBoldTextDefaultsKey),
            settingsTab: "Appearance"
        ),

        // c) appFont
        KlickSelfSettingDefinition(
            id: "appFont",
            title: "app font",
            kind: .choice([
                KlickResponseCaptionFont.systemRounded.rawValue,
                KlickResponseCaptionFont.systemSerif.rawValue,
                KlickResponseCaptionFont.systemMonospaced.rawValue,
                KlickResponseCaptionFont.avenirRounded.rawValue,
                KlickResponseCaptionFont.avenirNext.rawValue,
                KlickResponseCaptionFont.helveticaNeue.rawValue,
                KlickResponseCaptionFont.georgia.rawValue,
                KlickResponseCaptionFont.baskerville.rawValue,
                KlickResponseCaptionFont.palatino.rawValue,
                KlickResponseCaptionFont.markerFelt.rawValue,
                KlickResponseCaptionFont.chalkboard.rawValue,
                KlickResponseCaptionFont.comicSans.rawValue,
                KlickResponseCaptionFont.noteworthy.rawValue
            ]),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAppFontDefaultsKey),
            settingsTab: "Appearance"
        ),

        // d) glassOpacity
        KlickSelfSettingDefinition(
            id: "glassOpacity",
            title: "glass tint",
            kind: .percent(range: 0.1...1.0, step: 0.10, defaultValue: 0.75),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userGlassOpacityDefaultsKey),
            settingsTab: "Appearance"
        ),

        // e) glassFrosting
        KlickSelfSettingDefinition(
            id: "glassFrosting",
            title: "glass frosting",
            kind: .percent(range: 0.0...1.0, step: 0.10, defaultValue: 0.20),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userGlassFrostingDefaultsKey),
            settingsTab: "Appearance"
        ),

        // f) voiceVolume
        KlickSelfSettingDefinition(
            id: "voiceVolume",
            title: "Klick volume",
            kind: .percent(range: 0.0...1.0, step: 0.10, defaultValue: 1.0),
            writeTarget: .userDefaults(key: AppBundleConfiguration.openClickyVoicePlaybackVolumeDefaultsKey),
            settingsTab: "Basic"
        ),

        // g) voiceResponseCaptions
        KlickSelfSettingDefinition(
            id: "voiceResponseCaptions",
            title: "response captions",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userVoiceResponseCaptionsEnabledDefaultsKey),
            settingsTab: "Basic"
        ),

        // h) circleWhileTalking
        KlickSelfSettingDefinition(
            id: "circleWhileTalking",
            title: "circle while talking",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userCircleWhileTalkingEnabledDefaultsKey),
            settingsTab: "Basic"
        ),

        // i) circleWhileTalkingRequireClick
        KlickSelfSettingDefinition(
            id: "circleWhileTalkingRequireClick",
            title: "click and drag to draw",
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userCircleWhileTalkingRequireClickDefaultsKey),
            settingsTab: "Basic"
        ),

        // j) showCursor
        KlickSelfSettingDefinition(
            id: "showCursor",
            title: "Klick cursor",
            kind: .flag,
            writeTarget: .setter(name: "setClickyCursorEnabled"),
            settingsTab: "Basic"
        ),

        // k) selfSettingsChange
        KlickSelfSettingDefinition(
            id: "selfSettingsChange",
            title: "changing own settings",
            kind: .flag,
            writeTarget: .setter(name: "setSelfSettingsChangeEnabled"),
            settingsTab: "Basic"
        ),

        // l) clickAndType
        KlickSelfSettingDefinition(
            id: "clickAndType",
            title: "click and type",
            kind: .flag,
            writeTarget: .setter(name: "setNativeComputerUseEnabled"),
            settingsTab: "Basic"
        ),

        // m) answerMode
        KlickSelfSettingDefinition(
            id: "answerMode",
            title: "answer mode",
            kind: .choice([
                KlickAnswerMode.automatic.rawValue,
                KlickAnswerMode.textOnly.rawValue,
                KlickAnswerMode.voiceOnly.rawValue
            ]),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAnswerModeDefaultsKey),
            settingsTab: "Basic"
        ),

        // n) voiceActivationMode
        KlickSelfSettingDefinition(
            id: "voiceActivationMode",
            title: "voice controls",
            kind: .choice([
                "push_to_talk",
                "always_wake_word"
            ]),
            writeTarget: .setter(name: "setVoiceActivationMode"),
            settingsTab: "Basic"
        ),

        // o) ttsProvider
        KlickSelfSettingDefinition(
            id: "ttsProvider",
            title: "TTS method",
            kind: .choice([
                "local",
                "mac_voice",
                "main_model",
                "cloud"
            ]),
            writeTarget: .setter(name: "setTTSProvider"),
            settingsTab: "Models"
        )
    ]

    // MARK: - Resolution

    static func selfSettingDefinition(matching query: String) -> KlickSelfSettingDefinition? {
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
    ) -> KlickSelfSettingsChangeRequest? {
        guard let definition = selfSettingDefinition(matching: setting) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let resolvedValue: KlickSelfSettingValue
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

        return KlickSelfSettingsChangeRequest(
            settingID: definition.id,
            value: resolvedValue,
            executionMethod: definition.writeTarget.executionMethod,
            settingsTab: definition.settingsTab
        )
    }

    // MARK: - Execution

    func applySelfSettingChange(_ request: KlickSelfSettingsChangeRequest) {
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
               let mode = KlickVoiceActivationMode(rawValue: rawValue) {
                setVoiceActivationMode(mode)
            }
        case "ttsProvider":
            if case .string(let rawValue) = request.value {
                let provider: KlickTTSProvider
                switch rawValue {
                case "local": provider = .localEndpoint
                case "main_model": provider = .mainModel
                case "cloud": provider = .cloud
                default: provider = .systemVoice
                }
                setTTSProvider(provider)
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
