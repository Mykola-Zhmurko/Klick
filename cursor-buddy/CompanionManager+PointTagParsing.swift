//
//  CompanionManager+PointTagParsing.swift
//  cursor-buddy
//

@preconcurrency import AVFoundation
import OCComputerUseCore
import AppKit
import Combine
import CoreAudio
import Foundation
import os
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers
import OCCore
import OCUI
@preconcurrency import OCBrowser
import OCMarkdown
import OCMemory

extension CompanionManager {
    // MARK: - Point Tag Parsing

    /// Result of parsing a [POINT:...] tag from Claude's response.
    struct PointingParseResult {
        /// The response text with the [POINT:...] tag, coordinate mentions, and code removed — this is what gets spoken.
        let spokenText: String
        /// The response text with the [POINT:...] tag and coordinate mentions removed, keeping code/commands for on-screen display.
        let displayText: String
        /// The parsed pixel coordinate, or nil if Claude said "none" or no tag was found.
        let coordinate: CGPoint?
        /// Short label describing the element (e.g. "run button"), or "none".
        let elementLabel: String?
        /// Which screen the coordinate refers to (1-based), or nil to default to cursor screen.
        let screenNumber: Int?
        /// Optional temporary visual overlay parsed from a voice-lane draw/highlight tag.
        let visualOverlay: KlickVisualGuidanceOverlay?
        /// Optional accessibility element reference parsed from a [REF:...] tag (e.g. "r12").
        let elementRef: String?

        init(
            spokenText: String,
            displayText: String? = nil,
            coordinate: CGPoint?,
            elementLabel: String?,
            screenNumber: Int?,
            visualOverlay: KlickVisualGuidanceOverlay?,
            elementRef: String? = nil
        ) {
            self.spokenText = spokenText
            self.displayText = displayText ?? spokenText
            self.coordinate = coordinate
            self.elementLabel = elementLabel
            self.screenNumber = screenNumber
            self.visualOverlay = visualOverlay
            self.elementRef = elementRef
        }
    }

    /// Strips a trailing partial private visual-guidance control tag from a
    /// parsed spoken-text string. During streaming the `[POINT:]`, `[RECT:]`,
    /// or `[SCRIBBLE:]` tag arrives one token at a time; until the closing `]`
    /// lands, `parsePointingCoordinates` can't match it and the half-formed tag
    /// would otherwise leak into the TTS pipeline. This keeps overlays as a
    /// separate control action instead of spoken instructions.
    static func stripTrailingVisualGuidanceTagFragment(_ text: String) -> String {
        guard let openBracket = text.lastIndex(of: "[") else { return text }
        let fragment = text[openBracket...]
        guard !fragment.contains("]") else { return text }

        let upperFragment = fragment.uppercased()
        let visualPrefixes = ["[POINT", "[RECT", "[SCRIBBLE", "[REF"]
        let isPartialVisualTag = visualPrefixes.contains { prefix in
            prefix.hasPrefix(upperFragment) || upperFragment.hasPrefix(prefix + ":")
        }
        guard isPartialVisualTag else { return text }
        return String(text[..<openBracket]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Holds back an incomplete trailing inline code span or partial fence opener
    /// on the last line during streaming so TTS never speaks half-formed backticks
    /// or code before the closing delimiter arrives.
    static func stripTrailingStreamingCodeFragment(_ text: String) -> String {
        let lineStart = text.lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        guard let backtickIndex = text[lineStart...].firstIndex(of: "`") else {
            return text
        }
        return String(text[..<backtickIndex])
    }

    /// Computes the next unemitted TTS delta for streaming spoken text.
    /// Tolerates trailing horizontal whitespace being trimmed from an earlier
    /// emitted chunk once a following code block is stripped.
    static func streamingSpokenDelta(safeSpoken: String, emittedSoFar: String) -> (delta: String, nextEmitted: String)? {
        if safeSpoken.hasPrefix(emittedSoFar) {
            guard safeSpoken.count > emittedSoFar.count else { return nil }
            return (String(safeSpoken.dropFirst(emittedSoFar.count)), safeSpoken)
        }
        let trimmedEmitted = emittedSoFar.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !trimmedEmitted.isEmpty,
              safeSpoken.hasPrefix(trimmedEmitted),
              safeSpoken.count > trimmedEmitted.count else {
            return nil
        }
        return (String(safeSpoken.dropFirst(trimmedEmitted.count)), safeSpoken)
    }

    static func combinedVoiceResponseText(prefill: String, continuation: String) -> String {
        let trimmedPrefill = prefill.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrefill.isEmpty else { return continuation }
        guard !continuation.isEmpty else { return trimmedPrefill }
        if continuation.first?.isWhitespace == true {
            return trimmedPrefill + continuation
        }
        return trimmedPrefill + " " + continuation
    }

    private static let coordinateMentionReplacements: [(regex: NSRegularExpression, template: String)] = {
        let specs: [(pattern: String, template: String)] = [
            (#"\(\s*x\s*[:=]\s*\d{1,5}(?:\.\d+)?(?:\s*[,;]\s*|\s+)y\s*[:=]\s*\d{1,5}(?:\.\d+)?\s*\)"#, " "),
            (#"\[\s*x\s*[:=]\s*\d{1,5}(?:\.\d+)?(?:\s*[,;]\s*|\s+)y\s*[:=]\s*\d{1,5}(?:\.\d+)?\s*\]"#, " "),
            (#"\(\s*\d{1,5}(?:\.\d+)?\s*[,;]\s*\d{1,5}(?:\.\d+)?\s*\)"#, " "),
            (#"\[\s*\d{1,5}(?:\.\d+)?\s*[,;]\s*\d{1,5}(?:\.\d+)?\s*\]"#, " "),
            (#"\bx\s*[:=]\s*\d{1,5}(?:\.\d+)?(?:\s*[,;]\s*|\s+)y\s*[:=]\s*\d{1,5}(?:\.\d+)?(?!\d)(?!\.\d)"#, " "),
            (#"(?<!\[)\b(?:bei|at|auf|position|koordinaten|koordinate|coordinates|coordinate|punkt|point)(?:\s+|:\s*)\d{1,5}(?:\.\d+)?\s*[,;]\s*\d{1,5}(?:\.\d+)?(?!\d)(?!\.\d)"#, ""),
            (#"(?<!\d)\d{3,5}\s*[,;]\s*\d{3,5}(?!\d)(?!\.\d)"#, " "),
            (#"\bx\s*[=:]?\s*\d{2,5}\s*,?\s*y\s*[=:]?\s*\d{2,5}(?!\d)(?!\.\d)"#, " ")
        ]
        return specs.compactMap { spec in
            guard let regex = try? NSRegularExpression(pattern: spec.pattern, options: [.caseInsensitive]) else {
                return nil
            }
            return (regex: regex, template: spec.template)
        }
    }()

    private static let coordinateCleanupReplacements: [(regex: NSRegularExpression, template: String)] = {
        let specs: [(pattern: String, template: String)] = [
            (#"[ \t]{2,}"#, " "),
            (#"[ \t]+([.,!?)\]])"#, "$1")
        ]
        return specs.compactMap { spec in
            guard let regex = try? NSRegularExpression(pattern: spec.pattern, options: []) else {
                return nil
            }
            return (regex: regex, template: spec.template)
        }
    }()

    // User-facing answers (including German replies) must never contain raw
    // screen coordinates — the user reads or hears words and cannot act on
    // pixel numbers like "49,84". This guard strips leaked coordinate mentions
    // from spoken text while keeping bare numbers (prices, dates, sizes) intact.
    static func removingCoordinateMentions(from text: String) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }

        var working = text
        for entry in coordinateMentionReplacements {
            let range = NSRange(working.startIndex..., in: working)
            working = entry.regex.stringByReplacingMatches(
                in: working,
                options: [],
                range: range,
                withTemplate: entry.template
            )
        }

        guard working != text else {
            return text
        }

        for entry in coordinateCleanupReplacements {
            let range = NSRange(working.startIndex..., in: working)
            working = entry.regex.stringByReplacingMatches(
                in: working,
                options: [],
                range: range,
                withTemplate: entry.template
            )
        }

        let cleaned = working.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.contains(where: { $0.isLetter || $0.isNumber }) else {
            return text
        }
        return cleaned
    }

    private static let singleLineTripleBacktickSpanRegex = try? NSRegularExpression(
        pattern: #"`{3,}[^`\n]*`{3,}"#,
        options: []
    )

    private static let inlineCodeSpanRegex = try? NSRegularExpression(
        pattern: #"`[^`\n]+`"#,
        options: []
    )

    private static let speechCodeCleanupReplacements: [(regex: NSRegularExpression, template: String)] = {
        let specs: [(pattern: String, template: String)] = [
            (#"(?m)[ \t]+$"#, ""),
            (#"[ \t]{2,}"#, " "),
            (#"[ \t]+([.,!?)\]])"#, "$1"),
            (#"\n{3,}"#, "\n\n")
        ]
        return specs.compactMap { spec in
            guard let regex = try? NSRegularExpression(pattern: spec.pattern, options: []) else {
                return nil
            }
            return (regex: regex, template: spec.template)
        }
    }()

    /// Removes fenced code blocks (including unterminated trailing fences from
    /// streaming chunks) and single-line backtick inline code spans from text
    /// destined for TTS. Answers without backticks are returned unchanged.
    static func removingCodeForSpeech(from text: String) -> String {
        guard text.contains("`") else {
            return text
        }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var inFence = false
        var removedAnyCode = false
        var keptLines: [Substring] = []

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))
            if !inFence {
                if trimmed.hasPrefix("```") {
                    let afterOpeningTicks = trimmed.drop { $0 == "`" }
                    if afterOpeningTicks.contains("```") {
                        keptLines.append(rawLine)
                    } else {
                        inFence = true
                        removedAnyCode = true
                        continue
                    }
                } else {
                    keptLines.append(rawLine)
                }
            } else {
                removedAnyCode = true
                if trimmed.hasPrefix("```") {
                    inFence = false
                }
                continue
            }
        }

        var working = keptLines.joined(separator: "\n")

        if let regex = singleLineTripleBacktickSpanRegex {
            let before = working
            let range = NSRange(working.startIndex..., in: working)
            working = regex.stringByReplacingMatches(in: working, options: [], range: range, withTemplate: "")
            if working != before {
                removedAnyCode = true
            }
        }

        if let regex = inlineCodeSpanRegex {
            let before = working
            let range = NSRange(working.startIndex..., in: working)
            working = regex.stringByReplacingMatches(in: working, options: [], range: range, withTemplate: "")
            if working != before {
                removedAnyCode = true
            }
        }

        guard removedAnyCode else {
            return text
        }

        for entry in speechCodeCleanupReplacements {
            let range = NSRange(working.startIndex..., in: working)
            working = entry.regex.stringByReplacingMatches(
                in: working,
                options: [],
                range: range,
                withTemplate: entry.template
            )
        }

        return working.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Parses a [POINT:x,y:label:screenN], [POINT:none], [REF:rN:label], or [REF:none] tag from the end of Claude's response.
    /// Returns the display text (tag and coordinate mentions removed, code preserved), the spoken text (also stripped of code),
    /// and the optional coordinate + label + screen number + element ref.
    static func parsePointingCoordinates(from responseText: String) -> PointingParseResult {
        let raw = parsePointingCoordinatesRaw(from: responseText)
        let sanitizedDisplayText = removingCoordinateMentions(from: raw.spokenText)
        if sanitizedDisplayText != raw.spokenText {
            print("[OpenClicky][Output] coordinate mention removed from user text")
        }
        let sanitizedSpokenText = removingCodeForSpeech(from: sanitizedDisplayText)
        return PointingParseResult(
            spokenText: sanitizedSpokenText,
            displayText: sanitizedDisplayText,
            coordinate: raw.coordinate,
            elementLabel: raw.elementLabel,
            screenNumber: raw.screenNumber,
            visualOverlay: raw.visualOverlay,
            elementRef: raw.elementRef
        )
    }

    /// Raw parser for [POINT:x,y:label:screenN], [POINT:none], [REF:rN:label], or [REF:none] tags before spoken-text coordinate sanitization.
    static func parsePointingCoordinatesRaw(from responseText: String) -> PointingParseResult {
        if let rectangleResult = parseRectangleGuidance(from: responseText) {
            return rectangleResult
        }
        if let scribbleResult = parseScribbleGuidance(from: responseText) {
            return scribbleResult
        }
        if let refResult = parseElementRef(from: responseText) {
            return refResult
        }

        // Match [POINT:none] or [POINT:123,456:label] or [POINT:123,456:label:screen2]
        let pattern = #"\[POINT:(?:none|(\d+)\s*,\s*(\d+)(?::([^\]:\s][^\]:]*?))?(?::screen(\d+))?)\]\s*$"#

        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: responseText, range: NSRange(responseText.startIndex..., in: responseText)) else {
            // No tag found at all
            return PointingParseResult(spokenText: responseText, coordinate: nil, elementLabel: nil, screenNumber: nil, visualOverlay: nil)
        }

        // Remove the tag from the spoken text
        let tagRange = Range(match.range, in: responseText)!
        let spokenText = String(responseText[..<tagRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)

        // Check if it's [POINT:none]
        guard match.numberOfRanges >= 3,
              let xRange = Range(match.range(at: 1), in: responseText),
              let yRange = Range(match.range(at: 2), in: responseText),
              let x = Double(responseText[xRange]),
              let y = Double(responseText[yRange]) else {
            return PointingParseResult(spokenText: spokenText, coordinate: nil, elementLabel: "none", screenNumber: nil, visualOverlay: nil)
        }

        var elementLabel: String? = nil
        if match.numberOfRanges >= 4, let labelRange = Range(match.range(at: 3), in: responseText) {
            elementLabel = String(responseText[labelRange]).trimmingCharacters(in: .whitespaces)
        }

        var screenNumber: Int? = nil
        if match.numberOfRanges >= 5, let screenRange = Range(match.range(at: 4), in: responseText) {
            screenNumber = Int(responseText[screenRange])
        }

        return PointingParseResult(
            spokenText: spokenText,
            coordinate: CGPoint(x: x, y: y),
            elementLabel: elementLabel,
            screenNumber: screenNumber,
            visualOverlay: nil
        )
    }

    private static func parseRectangleGuidance(from responseText: String) -> PointingParseResult? {
        let pattern = #"\[RECT:(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)(?::([^\]:\s][^\]:]*?))?(?::screen(\d+))?\]\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: responseText, range: NSRange(responseText.startIndex..., in: responseText)),
              let tagRange = Range(match.range, in: responseText),
              let xRange = Range(match.range(at: 1), in: responseText),
              let yRange = Range(match.range(at: 2), in: responseText),
              let widthRange = Range(match.range(at: 3), in: responseText),
              let heightRange = Range(match.range(at: 4), in: responseText),
              let x = Double(responseText[xRange]),
              let y = Double(responseText[yRange]),
              let width = Double(responseText[widthRange]),
              let height = Double(responseText[heightRange]) else { return nil }

        let spokenText = String(responseText[..<tagRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let label = guidanceLabel(from: responseText, match: match, index: 5)
        let screenNumber = guidanceScreenNumber(from: responseText, match: match, index: 6)
        let overlay = KlickVisualGuidanceOverlay.rectangle(
            rect: CGRect(x: x, y: y, width: width, height: height),
            caption: label
        )

        return PointingParseResult(
            spokenText: spokenText,
            coordinate: nil,
            elementLabel: label,
            screenNumber: screenNumber,
            visualOverlay: overlay
        )
    }

    private static func parseScribbleGuidance(from responseText: String) -> PointingParseResult? {
        let pattern = #"\[SCRIBBLE:([^:\]]+)(?::([^\]:\s][^\]:]*?))?(?::screen(\d+))?\]\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: responseText, range: NSRange(responseText.startIndex..., in: responseText)),
              let tagRange = Range(match.range, in: responseText),
              let pointsRange = Range(match.range(at: 1), in: responseText) else { return nil }

        let points = responseText[pointsRange]
            .split(separator: ";")
            .compactMap { rawPair -> CGPoint? in
                let values = rawPair.split(separator: ",", maxSplits: 1).map {
                    Double($0.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                guard values.count == 2, let x = values[0], let y = values[1] else { return nil }
                return CGPoint(x: x, y: y)
            }
        guard points.count >= 2 else { return nil }

        let spokenText = String(responseText[..<tagRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let label = guidanceLabel(from: responseText, match: match, index: 2)
        let screenNumber = guidanceScreenNumber(from: responseText, match: match, index: 3)
        let overlay = KlickVisualGuidanceOverlay.scribble(points: points, caption: label)

        return PointingParseResult(
            spokenText: spokenText,
            coordinate: nil,
            elementLabel: label,
            screenNumber: screenNumber,
            visualOverlay: overlay
        )
    }

    private static func parseElementRef(from responseText: String) -> PointingParseResult? {
        // Match [REF:none], [REF:r12], or [REF:r12:label]
        let pattern = #"\[REF:(?:none|(r\d+)(?::\s*([^\]]*))?)\]\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: responseText, range: NSRange(responseText.startIndex..., in: responseText)),
              let tagRange = Range(match.range, in: responseText) else {
            return nil
        }

        let spokenText = String(responseText[..<tagRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)

        guard match.numberOfRanges >= 2,
              let refRange = Range(match.range(at: 1), in: responseText) else {
            return PointingParseResult(
                spokenText: spokenText,
                coordinate: nil,
                elementLabel: "none",
                screenNumber: nil,
                visualOverlay: nil,
                elementRef: nil
            )
        }

        let elementRef = String(responseText[refRange])
        let elementLabel = guidanceLabel(from: responseText, match: match, index: 2)
        return PointingParseResult(
            spokenText: spokenText,
            coordinate: nil,
            elementLabel: elementLabel,
            screenNumber: nil,
            visualOverlay: nil,
            elementRef: elementRef
        )
    }

    private static func guidanceLabel(from responseText: String, match: NSTextCheckingResult, index: Int) -> String? {
        guard match.numberOfRanges > index,
              let range = Range(match.range(at: index), in: responseText) else { return nil }
        let label = String(responseText[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? nil : label
    }

    private static func guidanceScreenNumber(from responseText: String, match: NSTextCheckingResult, index: Int) -> Int? {
        guard match.numberOfRanges > index,
              let range = Range(match.range(at: index), in: responseText) else { return nil }
        return Int(responseText[range])
    }
}
