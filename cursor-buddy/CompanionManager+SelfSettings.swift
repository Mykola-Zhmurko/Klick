//
//  CompanionManager+SelfSettings.swift
//  cursor-buddy
//

import Combine
import Foundation

nonisolated enum OpenClickySelfSettingKind {
    case choice([String: String])
    case flag
    case percent(range: ClosedRange<Double>, step: Double, defaultValue: Double)
    case step(tokens: [String: String], orderedValues: [String], defaultValue: String)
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
    let aliases: [String]
    let verbFreeSingleWordAliases: Set<String>
    let kind: OpenClickySelfSettingKind
    let writeTarget: OpenClickySelfSettingWriteTarget
    let germanDisplayName: String
    let germanAccusativeDisplayName: String
    let englishDisplayName: String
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
    let germanDisplayName: String
    let germanAccusativeDisplayName: String
    let englishDisplayName: String
    let germanConfirmation: String
    let englishConfirmation: String
    let prefersGerman: Bool
    let settingsTab: String
}

extension CompanionManager {
    // MARK: - Self Settings Catalog

    static let selfSettingsCatalog: [OpenClickySelfSettingDefinition] = [
        // a) interfaceTextSize
        OpenClickySelfSettingDefinition(
            id: "interfaceTextSize",
            aliases: [
                "schriftgrosse", "schriftgroesse",
                "textgrosse", "textgroesse",
                "schrift",
                "interface text size", "text size", "font size"
            ],
            verbFreeSingleWordAliases: [],
            kind: .step(
                tokens: [
                    "klein": OpenClickyInterfaceTextSize.small.rawValue,
                    "small": OpenClickyInterfaceTextSize.small.rawValue,
                    "mittel": OpenClickyInterfaceTextSize.medium.rawValue,
                    "medium": OpenClickyInterfaceTextSize.medium.rawValue,
                    "normal": OpenClickyInterfaceTextSize.medium.rawValue,
                    "gross": OpenClickyInterfaceTextSize.large.rawValue,
                    "large": OpenClickyInterfaceTextSize.large.rawValue,
                    "sehr gross": OpenClickyInterfaceTextSize.extraLarge.rawValue,
                    "extra large": OpenClickyInterfaceTextSize.extraLarge.rawValue,
                    "riesig": OpenClickyInterfaceTextSize.extraLarge.rawValue
                ],
                orderedValues: [
                    OpenClickyInterfaceTextSize.small.rawValue,
                    OpenClickyInterfaceTextSize.medium.rawValue,
                    OpenClickyInterfaceTextSize.large.rawValue,
                    OpenClickyInterfaceTextSize.extraLarge.rawValue
                ],
                defaultValue: OpenClickyInterfaceTextSize.fallback.rawValue
            ),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userInterfaceTextSizeDefaultsKey),
            germanDisplayName: "die schriftgröße",
            germanAccusativeDisplayName: "die schriftgröße",
            englishDisplayName: "the interface text size",
            settingsTab: "Appearance"
        ),

        // b) appBoldText
        OpenClickySelfSettingDefinition(
            id: "appBoldText",
            aliases: [
                "fette schrift", "fetter text", "schrift fett",
                "bold interface text", "bold text"
            ],
            verbFreeSingleWordAliases: [],
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAppBoldTextDefaultsKey),
            germanDisplayName: "fette schrift",
            germanAccusativeDisplayName: "fette schrift",
            englishDisplayName: "bold interface text",
            settingsTab: "Appearance"
        ),

        // c) appFont
        OpenClickySelfSettingDefinition(
            id: "appFont",
            aliases: [
                "schriftart", "schriftfamilie",
                "font", "app font", "font family"
            ],
            verbFreeSingleWordAliases: [],
            kind: .choice([
                "system rounded": OpenClickyResponseCaptionFont.systemRounded.rawValue,
                "system serif": OpenClickyResponseCaptionFont.systemSerif.rawValue,
                "system mono": OpenClickyResponseCaptionFont.systemMonospaced.rawValue,
                "avenir rounded": OpenClickyResponseCaptionFont.avenirRounded.rawValue,
                "avenir next": OpenClickyResponseCaptionFont.avenirNext.rawValue,
                "helvetica neue": OpenClickyResponseCaptionFont.helveticaNeue.rawValue,
                "georgia": OpenClickyResponseCaptionFont.georgia.rawValue,
                "baskerville": OpenClickyResponseCaptionFont.baskerville.rawValue,
                "palatino": OpenClickyResponseCaptionFont.palatino.rawValue,
                "marker felt": OpenClickyResponseCaptionFont.markerFelt.rawValue,
                "chalkboard": OpenClickyResponseCaptionFont.chalkboard.rawValue,
                "comic sans": OpenClickyResponseCaptionFont.comicSans.rawValue,
                "noteworthy": OpenClickyResponseCaptionFont.noteworthy.rawValue,
                "system": OpenClickyResponseCaptionFont.systemRounded.rawValue,
                "standard": OpenClickyResponseCaptionFont.systemRounded.rawValue,
                "rounded": OpenClickyResponseCaptionFont.systemRounded.rawValue,
                "rund": OpenClickyResponseCaptionFont.systemRounded.rawValue,
                "serif": OpenClickyResponseCaptionFont.systemSerif.rawValue,
                "mono": OpenClickyResponseCaptionFont.systemMonospaced.rawValue,
                "monospace": OpenClickyResponseCaptionFont.systemMonospaced.rawValue,
                "monospaced": OpenClickyResponseCaptionFont.systemMonospaced.rawValue,
                "avenir": OpenClickyResponseCaptionFont.avenirNext.rawValue,
                "helvetica": OpenClickyResponseCaptionFont.helveticaNeue.rawValue,
                "marker": OpenClickyResponseCaptionFont.markerFelt.rawValue,
                "comic": OpenClickyResponseCaptionFont.comicSans.rawValue
            ]),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAppFontDefaultsKey),
            germanDisplayName: "die schriftart",
            germanAccusativeDisplayName: "die schriftart",
            englishDisplayName: "the app font",
            settingsTab: "Appearance"
        ),

        // d) glassOpacity
        OpenClickySelfSettingDefinition(
            id: "glassOpacity",
            aliases: [
                "glastonung", "glastoenung",
                "glas tonung", "glas toenung",
                "tonung", "toenung",
                "glass tint", "glass tint strength"
            ],
            verbFreeSingleWordAliases: [],
            kind: .percent(range: 0.1...1.0, step: 0.10, defaultValue: 0.75),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userGlassOpacityDefaultsKey),
            germanDisplayName: "die glastönung",
            germanAccusativeDisplayName: "die glastönung",
            englishDisplayName: "the glass tint",
            settingsTab: "Appearance"
        ),

        // e) glassFrosting
        OpenClickySelfSettingDefinition(
            id: "glassFrosting",
            aliases: [
                "glasfrost", "frostung", "frost",
                "glas unscharfe", "glas unschaerfe",
                "glasunscharfe", "glasunschaerfe",
                "glass frosting"
            ],
            verbFreeSingleWordAliases: [],
            kind: .percent(range: 0.0...1.0, step: 0.10, defaultValue: 0.20),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userGlassFrostingDefaultsKey),
            germanDisplayName: "der glasfrost",
            germanAccusativeDisplayName: "den glasfrost",
            englishDisplayName: "the glass frosting",
            settingsTab: "Appearance"
        ),

        // f) voiceVolume (ONLY with explicit Klick / voice reference)
        OpenClickySelfSettingDefinition(
            id: "voiceVolume",
            aliases: [
                "klick lautstarke", "klick lautstaerke",
                "lautstarke von klick", "lautstaerke von klick",
                "klicks lautstarke", "klicks lautstaerke",
                "stimmlautstarke", "stimmlautstaerke",
                "klick volume", "voice volume", "volume of klick"
            ],
            verbFreeSingleWordAliases: [],
            kind: .percent(range: 0.0...1.0, step: 0.10, defaultValue: 1.0),
            writeTarget: .userDefaults(key: AppBundleConfiguration.openClickyVoicePlaybackVolumeDefaultsKey),
            germanDisplayName: "die klick-lautstärke",
            germanAccusativeDisplayName: "die klick-lautstärke",
            englishDisplayName: "Klick volume",
            settingsTab: "Basic"
        ),

        // g) voiceResponseCaptions
        OpenClickySelfSettingDefinition(
            id: "voiceResponseCaptions",
            aliases: [
                "beschriftung", "untertitel", "beschriftung jeder antwort",
                "captions", "caption every spoken response", "response captions"
            ],
            verbFreeSingleWordAliases: ["beschriftung", "untertitel", "captions"],
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userVoiceResponseCaptionsEnabledDefaultsKey),
            germanDisplayName: "die beschriftung",
            germanAccusativeDisplayName: "die beschriftung",
            englishDisplayName: "response captions",
            settingsTab: "Basic"
        ),

        // h) circleWhileTalking
        OpenClickySelfSettingDefinition(
            id: "circleWhileTalking",
            aliases: [
                "kreis wahrend des sprechens", "kreis waehrend des sprechens",
                "kreis beim sprechen",
                "circle while talking"
            ],
            verbFreeSingleWordAliases: [],
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userCircleWhileTalkingEnabledDefaultsKey),
            germanDisplayName: "kreis während des sprechens",
            germanAccusativeDisplayName: "kreis während des sprechens",
            englishDisplayName: "circle while talking",
            settingsTab: "Basic"
        ),

        // i) circleWhileTalkingRequireClick
        OpenClickySelfSettingDefinition(
            id: "circleWhileTalkingRequireClick",
            aliases: [
                "klicken und ziehen zum zeichnen",
                "klicken und ziehen",
                "click and drag to draw"
            ],
            verbFreeSingleWordAliases: [],
            kind: .flag,
            writeTarget: .userDefaults(key: AppBundleConfiguration.userCircleWhileTalkingRequireClickDefaultsKey),
            germanDisplayName: "klicken und ziehen zum zeichnen",
            germanAccusativeDisplayName: "klicken und ziehen zum zeichnen",
            englishDisplayName: "click and drag to draw",
            settingsTab: "Basic"
        ),

        // j) showCursor
        OpenClickySelfSettingDefinition(
            id: "showCursor",
            aliases: [
                "klick cursor", "cursor anzeigen", "mauszeiger anzeigen",
                "show klick cursor"
            ],
            verbFreeSingleWordAliases: [],
            kind: .flag,
            writeTarget: .setter(name: "setClickyCursorEnabled"),
            germanDisplayName: "der klick-cursor",
            germanAccusativeDisplayName: "den klick-cursor",
            englishDisplayName: "the Klick cursor",
            settingsTab: "Basic"
        ),

        // k) selfSettingsChange
        OpenClickySelfSettingDefinition(
            id: "selfSettingsChange",
            aliases: [
                "einstellungen andern", "einstellungen aendern",
                "eigene einstellungen andern", "eigene einstellungen aendern",
                "einstellungen",
                "change its own settings", "change own settings",
                "let klick change its own settings", "let klick change own settings"
            ],
            verbFreeSingleWordAliases: [],
            kind: .flag,
            writeTarget: .setter(name: "setSelfSettingsChangeEnabled"),
            germanDisplayName: "das ändern eigener einstellungen",
            germanAccusativeDisplayName: "das ändern eigener einstellungen",
            englishDisplayName: "changing own settings",
            settingsTab: "Basic"
        ),

        // l) clickAndType
        OpenClickySelfSettingDefinition(
            id: "clickAndType",
            aliases: [
                "klick klicken und tippen",
                "klicken und tippen",
                "computer use",
                "let klick click and type",
                "click and type"
            ],
            verbFreeSingleWordAliases: [],
            kind: .flag,
            writeTarget: .setter(name: "setNativeComputerUseEnabled"),
            germanDisplayName: "klicken und tippen",
            germanAccusativeDisplayName: "klicken und tippen",
            englishDisplayName: "click and type",
            settingsTab: "Basic"
        ),

        // m) answerMode
        OpenClickySelfSettingDefinition(
            id: "answerMode",
            aliases: [
                "antwortmodus", "klick antwortet",
                "answer mode", "how klick answers"
            ],
            verbFreeSingleWordAliases: [],
            kind: .choice([
                "automatisch": OpenClickyAnswerMode.automatic.rawValue,
                "automatic": OpenClickyAnswerMode.automatic.rawValue,
                "nur text": OpenClickyAnswerMode.textOnly.rawValue,
                "nur mit text": OpenClickyAnswerMode.textOnly.rawValue,
                "text": OpenClickyAnswerMode.textOnly.rawValue,
                "text only": OpenClickyAnswerMode.textOnly.rawValue,
                "nur stimme": OpenClickyAnswerMode.voiceOnly.rawValue,
                "nur mit stimme": OpenClickyAnswerMode.voiceOnly.rawValue,
                "stimme": OpenClickyAnswerMode.voiceOnly.rawValue,
                "voice": OpenClickyAnswerMode.voiceOnly.rawValue,
                "voice only": OpenClickyAnswerMode.voiceOnly.rawValue
            ]),
            writeTarget: .userDefaults(key: AppBundleConfiguration.userAnswerModeDefaultsKey),
            germanDisplayName: "der antwortmodus",
            germanAccusativeDisplayName: "den antwortmodus",
            englishDisplayName: "the answer mode",
            settingsTab: "Basic"
        ),

        // n) voiceActivationMode
        OpenClickySelfSettingDefinition(
            id: "voiceActivationMode",
            aliases: [
                "sprachsteuerung", "sprachmodus",
                "voice controls", "voice activation"
            ],
            verbFreeSingleWordAliases: [],
            kind: .choice([
                "push to talk": "push_to_talk",
                "drucken zum sprechen": "push_to_talk",
                "druecken zum sprechen": "push_to_talk",
                "immer push to talk": "push_to_talk",
                "immer zuhoren": "always_wake_word",
                "immer zuhoeren": "always_wake_word",
                "immer listening": "always_wake_word",
                "always listening": "always_wake_word",
                "wachwort": "always_wake_word",
                "wake word": "always_wake_word"
            ]),
            writeTarget: .setter(name: "setVoiceActivationMode"),
            germanDisplayName: "die sprachsteuerung",
            germanAccusativeDisplayName: "die sprachsteuerung",
            englishDisplayName: "voice controls",
            settingsTab: "Basic"
        )
    ]

    // MARK: - Parser

    static func selfSettingsChangeRequest(from transcript: String) -> OpenClickySelfSettingsChangeRequest? {
        var candidate = SpokenText.normalizedCommandCandidate(from: transcript)
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }

        // Strip optional wake/address prefix ONLY when followed by comma, period, or colon.
        if let prefixRegex = try? NSRegularExpression(pattern: #"(?i)^(?:hey[\s,]+)?(?:klick|clicky|openclicky)\s*[,.:]+\s*"#),
           let match = prefixRegex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)),
           let range = Range(match.range, in: candidate) {
            candidate.removeSubrange(range)
            candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !candidate.isEmpty else { return nil }

        // Preserve "%" before punctuation stripping so "1%" is distinguished from "1".
        let percentPreserved = candidate.replacingOccurrences(of: "%", with: " percent ")
        let folded = SpokenText.normalizedSpokenCommandText(percentPreserved)
            .replacingOccurrences(of: "ß", with: "ss")
        guard !folded.isEmpty else { return nil }

        // Questions stay with the model.
        let questionPrefixPattern = #"^(?:wo|was|wie|warum|wieso|wer|welche|welcher|which|where|what|who|why|when|how)\b"#
        if folded.range(of: questionPrefixPattern, options: .regularExpression) != nil {
            return nil
        }

        let prefersGerman = selfSettingsPrefersGerman(folded: folded, rawTranscript: transcript)
        let trailingFillers = #"(?:\s+(?:bitte|mal|doch|kurz|please|just|danke|thanks|now|wieder|um))*"#
        let leadingFillers = #"(?:(?:bitte|mal|doch|kurz|please|just)\s+)*"#
        let fullRange = NSRange(folded.startIndex..<folded.endIndex, in: folded)

        // 1) Relative step ("mach die schrift größer", "turn klick volume up", "mach klick lauter")
        let stepDirectionTokens = #"grosser|groesser|kleiner|starker|staerker|schwacher|schwaecher|lauter|leiser|hoher|hoeher|niedriger|up|down|bigger|smaller|louder|quieter|higher|lower|darker|lighter|more|less"#
        let stepPatterns: [(pattern: String, targetGroup: Int, stepGroup: Int)] = [
            (
                #"^"# + leadingFillers
                    + #"(?:mache?|stelle?|setze?|turn|make)\s+(.+?)\s+("# + stepDirectionTokens + #")"#
                    + trailingFillers + #"$"#,
                1, 2
            ),
            (
                #"^"# + leadingFillers
                    + #"(?:turn)\s+(up|down)\s+(.+?)"#
                    + trailingFillers + #"$"#,
                2, 1
            )
        ]

        for entry in stepPatterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern),
                  let match = regex.firstMatch(in: folded, range: fullRange),
                  let targetRange = Range(match.range(at: entry.targetGroup), in: folded),
                  let stepRange = Range(match.range(at: entry.stepGroup), in: folded) else {
                continue
            }
            let rawTarget = String(folded[targetRange])
            let stepToken = String(folded[stepRange])
            if let request = resolveStepRequest(
                rawTarget: rawTarget,
                stepToken: stepToken,
                prefersGerman: prefersGerman
            ) {
                return request
            }
        }

        // 2) Flag toggle with verb ("schalte fette schrift aus", "turn captions on", "turn on captions")
        let flagWithVerbPatterns: [(pattern: String, targetGroup: Int, stateGroup: Int)] = [
            (
                #"^"# + leadingFillers
                    + #"(?:schalte?|mache?|stelle?|setze?|turn|switch|set)\s+(.+?)\s+(an|ein|aus|ab|on|off)"#
                    + trailingFillers + #"$"#,
                1, 2
            ),
            (
                #"^"# + leadingFillers
                    + #"(?:turn|switch)\s+(on|off)\s+(.+?)"#
                    + trailingFillers + #"$"#,
                2, 1
            )
        ]

        for entry in flagWithVerbPatterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern),
                  let match = regex.firstMatch(in: folded, range: fullRange),
                  let targetRange = Range(match.range(at: entry.targetGroup), in: folded),
                  let stateRange = Range(match.range(at: entry.stateGroup), in: folded) else {
                continue
            }
            let rawTarget = String(folded[targetRange])
            let stateToken = String(folded[stateRange])
            if let definition = resolveSettingDefinition(from: rawTarget, requireVerbFreeEligible: false),
               case .flag = definition.kind,
               let boolValue = parseFlagToken(stateToken) {
                return buildSelfSettingsRequest(
                    definition: definition,
                    value: .bool(boolValue),
                    prefersGerman: prefersGerman
                )
            }
        }

        // 3) Value change ("ändere die schriftart auf georgia", "stelle glastönung auf 60 prozent", "set answer mode to text only")
        let setValuePatterns: [String] = [
            #"^"# + leadingFillers
                + #"(?:aendere?|andere?|stelle?|setze?|mache?|schalte?|change|set|switch|make|turn)\s+(.+?)\s+(?:auf|zu|in|to)\s+(.+?)"#
                + trailingFillers + #"$"#,
            #"^"# + leadingFillers
                + #"(?:mache?|make)\s+(.+?)\s+([a-z0-9]+(?:\s+[a-z0-9]+)?)"#
                + trailingFillers + #"$"#
        ]

        for pattern in setValuePatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: folded, range: fullRange),
                  let targetRange = Range(match.range(at: 1), in: folded),
                  let valueRange = Range(match.range(at: 2), in: folded) else {
                continue
            }
            let rawTarget = String(folded[targetRange])
            let rawValue = String(folded[valueRange])
            guard let definition = resolveSettingDefinition(from: rawTarget, requireVerbFreeEligible: false),
                  let resolvedValue = resolveSettingValue(rawValue, for: definition) else {
                continue
            }
            return buildSelfSettingsRequest(
                definition: definition,
                value: resolvedValue,
                prefersGerman: prefersGerman
            )
        }

        // 4) Verb-free flag toggle ("fette schrift aus", "captions on") — only for multi-word or unambiguous aliases.
        let verbFreeFlagPattern = #"^"# + leadingFillers + #"(.+?)\s+(an|ein|aus|ab|on|off)"# + trailingFillers + #"$"#
        if let regex = try? NSRegularExpression(pattern: verbFreeFlagPattern),
           let match = regex.firstMatch(in: folded, range: fullRange),
           let targetRange = Range(match.range(at: 1), in: folded),
           let stateRange = Range(match.range(at: 2), in: folded) {
            let rawTarget = String(folded[targetRange])
            let stateToken = String(folded[stateRange])
            if let definition = resolveSettingDefinition(from: rawTarget, requireVerbFreeEligible: true),
               case .flag = definition.kind,
               let boolValue = parseFlagToken(stateToken) {
                return buildSelfSettingsRequest(
                    definition: definition,
                    value: .bool(boolValue),
                    prefersGerman: prefersGerman
                )
            }
        }

        return nil
    }

    // MARK: - Execution

    func handleSelfSettingsChangeRequest(
        _ request: OpenClickySelfSettingsChangeRequest,
        transcript: String,
        source: String
    ) -> Bool {
        let timing = activeRequestTiming
        let isAllowed = isSelfSettingsChangeEnabled
        let route = isAllowed
            ? "self_settings.command.applied"
            : "self_settings.command.disabled"
        var logFields: [String: Any] = [
            "source": source,
            "executor": "self_settings",
            "executionMethod": request.executionMethod,
            "setting": request.settingID,
            "value": request.value.logDescription,
            "selfSettingsChangeEnabled": isAllowed,
            "modelSkipped": true
        ]
        let executionStartedAt = markRequestExecutionStarted(
            route: route,
            timing: timing,
            extra: logFields
        )

        let responseText: String
        if isAllowed {
            applySelfSettingChange(request)
            responseText = request.prefersGerman
                ? request.germanConfirmation
                : request.englishConfirmation
        } else {
            responseText = requiredSettingOffMessage(
                setting: .changeOwnSettings,
                action: .changeOwnSettings,
                prefersGerman: request.prefersGerman
            )
            presentSettingsInMainPanel(section: .basic, groupID: OpenClickyRequiredSetting.changeOwnSettings.groupID)
            logFields["settingsOpened"] = true
        }

        latestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: responseText,
            contextTitle: transcript
        )
        speakShortSystemResponse(
            responseText,
            route: route,
            timing: timing,
            executionStartedAt: executionStartedAt,
            extra: logFields
        )
        return true
    }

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

    private static let leadingTargetStopWords: Set<String> = [
        "bitte", "mal", "doch", "kurz", "please", "just",
        "die", "den", "das", "der", "dem",
        "meine", "meinen", "mein", "deine", "deinen", "dein",
        "the", "my", "your",
        "klick", "klicks", "clicky", "clickys"
    ]

    private static let trailingTargetStopWords: Set<String> = [
        "bitte", "mal", "doch", "kurz", "please", "just", "wieder", "um"
    ]

    private static func resolveSettingDefinition(
        from rawTarget: String,
        requireVerbFreeEligible: Bool
    ) -> OpenClickySelfSettingDefinition? {
        var words = rawTarget
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        while let last = words.last, trailingTargetStopWords.contains(last) {
            words.removeLast()
        }

        while !words.isEmpty {
            let candidate = words.joined(separator: " ")
            if let definition = selfSettingsCatalog.first(where: { $0.aliases.contains(candidate) }) {
                if requireVerbFreeEligible {
                    let wordCount = candidate.split(separator: " ").count
                    if wordCount < 2 && !definition.verbFreeSingleWordAliases.contains(candidate) {
                        return nil
                    }
                }
                return definition
            }
            if leadingTargetStopWords.contains(words[0]) {
                words.removeFirst()
            } else {
                break
            }
        }
        return nil
    }

    private static func parseFlagToken(_ token: String) -> Bool? {
        switch token {
        case "an", "ein", "on":
            return true
        case "aus", "ab", "off":
            return false
        default:
            return nil
        }
    }

    private static func resolveSettingValue(
        _ rawValue: String,
        for definition: OpenClickySelfSettingDefinition
    ) -> OpenClickySelfSettingValue? {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        switch definition.kind {
        case .choice(let tokens):
            if let mapped = tokens[cleaned] {
                return .string(mapped)
            }
            return nil

        case .step(let tokens, _, _):
            if let mapped = tokens[cleaned] {
                return .string(mapped)
            }
            return nil

        case .flag:
            if let boolValue = parseFlagToken(cleaned) {
                return .bool(boolValue)
            }
            return nil

        case .percent(let range, _, _):
            guard let parsed = parsePercentValue(cleaned) else { return nil }
            let clamped = min(range.upperBound, max(range.lowerBound, parsed))
            let rounded = (clamped * 100.0).rounded() / 100.0
            return .double(rounded)
        }
    }

    private static func parsePercentValue(_ cleaned: String) -> Double? {
        let tokens = cleaned.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return nil }

        let hasUnit = tokens.last == "prozent" || tokens.last == "percent"
        let numericTokens = hasUnit ? Array(tokens.dropLast()) : tokens
        guard !numericTokens.isEmpty else { return nil }

        if numericTokens.count == 1, let intValue = Int(numericTokens[0]) {
            if hasUnit {
                return Double(intValue) / 100.0
            }
            if intValue == 0 { return 0.0 }
            if intValue == 1 { return 1.0 }
            return Double(intValue) / 100.0
        }

        if numericTokens.count == 2,
           let whole = Int(numericTokens[0]),
           numericTokens[1].allSatisfy(\.isNumber),
           let decimalValue = Double("\(whole).\(numericTokens[1])") {
            if hasUnit {
                return decimalValue / 100.0
            }
            if whole == 0 || (whole == 1 && decimalValue == 1.0) {
                return decimalValue
            }
            return decimalValue / 100.0
        }

        return nil
    }

    private static func resolveStepRequest(
        rawTarget: String,
        stepToken: String,
        prefersGerman: Bool
    ) -> OpenClickySelfSettingsChangeRequest? {
        let direction: Int
        switch stepToken {
        case "grosser", "groesser", "starker", "staerker", "lauter", "hoher", "hoeher",
             "up", "bigger", "louder", "higher", "darker", "more":
            direction = 1
        case "kleiner", "schwacher", "schwaecher", "leiser", "niedriger",
             "down", "smaller", "quieter", "lower", "lighter", "less":
            direction = -1
        default:
            return nil
        }

        var definition = resolveSettingDefinition(from: rawTarget, requireVerbFreeEligible: false)

        // Special phrasing: "mach klick lauter/leiser", "make klick louder/quieter"
        if definition == nil {
            let trimmedTarget = rawTarget
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .filter { !["bitte", "mal", "doch", "kurz", "please", "just", "die", "den", "das", "the"].contains($0) }
                .joined(separator: " ")
            let volumeSpecificSteps: Set<String> = ["lauter", "leiser", "louder", "quieter"]
            if (trimmedTarget == "klick" || trimmedTarget == "clicky") && volumeSpecificSteps.contains(stepToken) {
                definition = selfSettingsCatalog.first(where: { $0.id == "voiceVolume" })
            }
        }

        guard let definition else { return nil }

        switch definition.kind {
        case .step(_, let orderedValues, let defaultValue):
            let allowedSteps: Set<String> = [
                "grosser", "groesser", "kleiner", "hoher", "hoeher", "niedriger",
                "up", "down", "bigger", "smaller", "higher", "lower"
            ]
            guard allowedSteps.contains(stepToken),
                  case .userDefaults(let key) = definition.writeTarget else {
                return nil
            }
            let currentRaw = UserDefaults.standard.string(forKey: key) ?? defaultValue
            let currentIndex = orderedValues.firstIndex(of: currentRaw)
                ?? orderedValues.firstIndex(of: defaultValue)
                ?? 0
            let nextIndex = min(orderedValues.count - 1, max(0, currentIndex + direction))
            return buildSelfSettingsRequest(
                definition: definition,
                value: .string(orderedValues[nextIndex]),
                prefersGerman: prefersGerman
            )

        case .percent(let range, let step, let defaultValue):
            guard case .userDefaults(let key) = definition.writeTarget else { return nil }
            let current: Double
            if definition.id == "voiceVolume" {
                current = AppBundleConfiguration.voicePlaybackVolume()
            } else if UserDefaults.standard.object(forKey: key) != nil {
                current = UserDefaults.standard.double(forKey: key)
            } else {
                current = defaultValue
            }
            let next = min(range.upperBound, max(range.lowerBound, current + (Double(direction) * step)))
            let rounded = (next * 100.0).rounded() / 100.0
            return buildSelfSettingsRequest(
                definition: definition,
                value: .double(rounded),
                prefersGerman: prefersGerman
            )

        case .choice, .flag:
            return nil
        }
    }

    private static func buildSelfSettingsRequest(
        definition: OpenClickySelfSettingDefinition,
        value: OpenClickySelfSettingValue,
        prefersGerman: Bool
    ) -> OpenClickySelfSettingsChangeRequest {
        let (deConfirmation, enConfirmation) = confirmationSentences(for: definition, value: value)
        return OpenClickySelfSettingsChangeRequest(
            settingID: definition.id,
            value: value,
            executionMethod: definition.writeTarget.executionMethod,
            germanDisplayName: definition.germanDisplayName,
            germanAccusativeDisplayName: definition.germanAccusativeDisplayName,
            englishDisplayName: definition.englishDisplayName,
            germanConfirmation: deConfirmation,
            englishConfirmation: enConfirmation,
            prefersGerman: prefersGerman,
            settingsTab: definition.settingsTab
        )
    }

    private static func confirmationSentences(
        for definition: OpenClickySelfSettingDefinition,
        value: OpenClickySelfSettingValue
    ) -> (german: String, english: String) {
        switch (definition.id, value) {
        case ("interfaceTextSize", .string(let rawValue)):
            let (deLabel, enLabel): (String, String)
            switch OpenClickyInterfaceTextSize.resolved(rawValue) {
            case .small:
                (deLabel, enLabel) = ("klein", "small")
            case .medium:
                (deLabel, enLabel) = ("mittel", "medium")
            case .large:
                (deLabel, enLabel) = ("groß", "large")
            case .extraLarge:
                (deLabel, enLabel) = ("sehr groß", "extra large")
            }
            return (
                "\(definition.germanDisplayName) ist jetzt \(deLabel).",
                "\(definition.englishDisplayName) is now \(enLabel)."
            )

        case ("appFont", .string(let rawValue)):
            let label = OpenClickyResponseCaptionFont.resolved(rawValue).label
            return (
                "\(definition.germanDisplayName) ist jetzt \(label).",
                "\(definition.englishDisplayName) is now \(label)."
            )

        case ("answerMode", .string(let rawValue)):
            switch OpenClickyAnswerMode(rawValue: rawValue) ?? .automatic {
            case .automatic:
                return (
                    "klick antwortet jetzt automatisch.",
                    "Klick now answers automatically."
                )
            case .textOnly:
                return (
                    "klick antwortet jetzt nur mit text.",
                    "Klick now answers with text only."
                )
            case .voiceOnly:
                return (
                    "klick antwortet jetzt nur mit stimme.",
                    "Klick now answers with voice only."
                )
            }

        case ("voiceActivationMode", .string(let rawValue)):
            if rawValue == "always_wake_word" {
                return (
                    "die sprachsteuerung steht jetzt auf immer zuhören.",
                    "voice controls are now set to always listening."
                )
            } else {
                return (
                    "die sprachsteuerung steht jetzt auf push to talk.",
                    "voice controls are now set to push to talk."
                )
            }

        case ("voiceResponseCaptions", .bool(let enabled)):
            return (
                "\(definition.germanDisplayName) ist jetzt \(enabled ? "an" : "aus").",
                "\(definition.englishDisplayName) are now \(enabled ? "on" : "off")."
            )

        case (_, .bool(let enabled)):
            return (
                "\(definition.germanDisplayName) ist jetzt \(enabled ? "an" : "aus").",
                "\(definition.englishDisplayName) is now \(enabled ? "on" : "off")."
            )

        case (_, .double(let ratio)):
            let percent = Int((ratio * 100.0).rounded())
            return (
                "\(definition.germanDisplayName) ist jetzt \(percent) prozent.",
                "\(definition.englishDisplayName) is now \(percent) percent."
            )

        case (_, .string(let rawValue)):
            return (
                "\(definition.germanDisplayName) ist jetzt \(rawValue).",
                "\(definition.englishDisplayName) is now \(rawValue)."
            )
        }
    }

    private static func selfSettingsPrefersGerman(folded: String, rawTranscript: String) -> Bool {
        if preferredSystemVoiceLanguageCode(for: rawTranscript) == "de-DE" {
            return true
        }
        let tokens = Set(
            folded
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
        )
        let germanMarkers: Set<String> = [
            "andere", "aendere", "ander", "aender", "andern", "aendern",
            "stelle", "stell", "setze", "setz", "mach", "mache", "schalte", "schalt",
            "auf", "zu", "bitte", "mal", "doch", "kurz",
            "die", "den", "das", "der", "meine", "meinen", "mein", "deine", "deinen", "dein",
            "an", "ein", "aus", "ab",
            "klein", "mittel", "gross", "sehr", "riesig",
            "grosser", "groesser", "kleiner", "starker", "staerker",
            "schwacher", "schwaecher", "lauter", "leiser", "hoher", "hoeher", "niedriger",
            "prozent", "automatisch", "nur", "stimme", "immer", "zuhoren", "zuhoeren",
            "drucken", "druecken", "sprechen", "wachwort", "rund",
            "schriftgrosse", "schriftgroesse", "textgrosse", "textgroesse", "schrift",
            "fette", "fetter", "schriftart", "schriftfamilie",
            "glastonung", "glastoenung", "tonung", "toenung",
            "glasfrost", "frostung", "unscharfe", "unschaerfe",
            "lautstarke", "lautstaerke", "stimmlautstarke", "stimmlautstaerke",
            "beschriftung", "untertitel", "antwort",
            "kreis", "wahrend", "waehrend", "beim", "sprechens",
            "klicken", "ziehen", "zeichnen", "mauszeiger", "anzeigen",
            "einstellungen", "eigene", "tippen",
            "antwortmodus", "antwortet", "sprachsteuerung", "sprachmodus"
        ]
        return !tokens.isDisjoint(with: germanMarkers)
    }
}
