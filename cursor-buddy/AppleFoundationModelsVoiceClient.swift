//
//  AppleFoundationModelsVoiceClient.swift
//  cursor-buddy
//
//  On-device voice responses via Apple Foundation Models (Apple Intelligence).
//  Free local inference — no API key. Text-only; screenshots are described
//  as "not available to this model" rather than uploaded.
//

import CoreGraphics
import Foundation
import ImageIO
import Vision

#if canImport(FoundationModels)
import FoundationModels 
#endif

@MainActor
enum AppleFoundationModelsVoiceClient {
    private static let contextCharacterBudget = 11_000
    private static let minimumScreenLineCount = 12

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    /// Generate a spoken-style reply. Emits a single full-text chunk when complete
    /// (FoundationModels does not expose the same SSE delta path as cloud models).
    static func analyzeVoiceResponse(
        images: [(data: Data, label: String)],
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        expectedLanguageHint: String? = nil,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void
    ) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard model.isAvailable else {
                throw NSError(
                    domain: "AppleFoundationModelsVoiceClient",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Apple Foundation Models are not available on this Mac."]
                )
            }

            let baseChars = systemPrompt.count + userPrompt.count
            let remainingAfterBase = max(0, Self.contextCharacterBudget - baseChars)
            // Screen text is this model's only view of the screen, so its minimum share is
            // reserved before any history is admitted. Without the reserve a long system
            // prompt plus history left maxScreenLines at 0 and every reply claimed the
            // screen text could not be read.
            let minimumScreenChars = Self.minimumScreenLineCount * 130
            let historyBudget = max(0, remainingAfterBase - minimumScreenChars) * 40 / 100

            var selectedTurns: [String] = []
            var historyChars = 0
            for turn in conversationHistory.suffix(4).reversed() {
                let assistantText = turn.assistantResponse.count > 300
                    ? String(turn.assistantResponse.prefix(300)) + "…"
                    : turn.assistantResponse
                let formattedTurn = "User: \(turn.userPlaceholder)\nAssistant: \(assistantText)\n\n"
                if historyChars + formattedTurn.count <= historyBudget {
                    selectedTurns.append(formattedTurn)
                    historyChars += formattedTurn.count
                } else {
                    break
                }
            }
            let usedTurns = selectedTurns.count
            let prompt = selectedTurns.reversed().joined() + userPrompt

            let remainingChars = max(0, Self.contextCharacterBudget - systemPrompt.count - prompt.count)
            let maxScreenLines: Int
            if images.isEmpty {
                maxScreenLines = 0
            } else {
                maxScreenLines = min(80, max(Self.minimumScreenLineCount, remainingChars / 130))
            }

            let assembled = await Self.buildInstructions(
                systemPrompt: systemPrompt,
                images: images,
                maxScreenLines: maxScreenLines
            )
            let instructions = assembled.instructions
            let usedLines = assembled.screenLines

            let session = LanguageModelSession(instructions: instructions)
            print("[AppleFM] respond attempt=1 instructionChars=\(instructions.count) promptChars=\(prompt.count) historyTurns=\(usedTurns) screenLines=\(usedLines)")

            let response: LanguageModelSession.Response<String>
            do {
                response = try await session.respond(to: prompt)
            } catch {
                let lowercased = error.localizedDescription.lowercased()
                guard lowercased.contains("context") && lowercased.contains("exceeded") else {
                    throw error
                }
                let retrySystemPromptBudget = max(0, Self.contextCharacterBudget - userPrompt.count - minimumScreenChars)
                let retryScreenReserve = images.isEmpty ? 0 : minimumScreenChars
                let retrySystemPrompt: String
                if systemPrompt.count + userPrompt.count + retryScreenReserve > Self.contextCharacterBudget,
                   systemPrompt.count > retrySystemPromptBudget {
                    retrySystemPrompt = String(systemPrompt.prefix(retrySystemPromptBudget))
                } else {
                    retrySystemPrompt = systemPrompt
                }
                let retryAssembled = await Self.buildInstructions(
                    systemPrompt: retrySystemPrompt,
                    images: images,
                    maxScreenLines: images.isEmpty ? 0 : Self.minimumScreenLineCount
                )
                var retryInstructions = retryAssembled.instructions
                if retryInstructions.count + userPrompt.count > Self.contextCharacterBudget,
                   retrySystemPrompt.count > retrySystemPromptBudget {
                    let suffix = retryInstructions.dropFirst(retrySystemPrompt.count)
                    retryInstructions = String(retrySystemPrompt.prefix(retrySystemPromptBudget)) + suffix
                }
                let retryLines = retryAssembled.screenLines
                let retrySession = LanguageModelSession(instructions: retryInstructions)
                print("[AppleFM] respond attempt=2 instructionChars=\(retryInstructions.count) promptChars=\(userPrompt.count) historyTurns=0 screenLines=\(retryLines)")
                response = try await retrySession.respond(to: userPrompt)
            }

            var answerText = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answerText.isEmpty else {
                throw NSError(
                    domain: "AppleFoundationModelsVoiceClient",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Apple on-device model returned an empty response."]
                )
            }
            if let expectedLanguageHint,
               Self.answerLanguageLooksWrong(answerText, expectedHint: expectedLanguageHint) {
                let strictInstructions = """
                answer language for this turn: \(expectedLanguageHint). write the whole answer in that language, including the first word. the previous answer was in the wrong language; do not repeat it.

                \(instructions)
                """
                let strictSession = LanguageModelSession(instructions: strictInstructions)
                print("[AppleFM] respond attempt=2 reason=language_mismatch expected=\(expectedLanguageHint) firstChars=\(answerText.count)")
                if let strictResponse = try? await strictSession.respond(to: prompt) {
                    let strictText = strictResponse.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !strictText.isEmpty,
                       !Self.answerLanguageLooksWrong(strictText, expectedHint: expectedLanguageHint) {
                        answerText = strictText
                    }
                }
            }
            onTextChunk(answerText)
            return answerText
        }
        #endif

        throw NSError(
            domain: "AppleFoundationModelsVoiceClient",
            code: -3,
            userInfo: [NSLocalizedDescriptionKey: "Apple Foundation Models require macOS 26 with Apple Intelligence."]
        )
    }

    /// True when an answer contradicts a definitive utterance language. Deliberately
    /// conservative: only obviously non-matching answers trigger the retry.
    private static func answerLanguageLooksWrong(_ answer: String, expectedHint: String) -> Bool {
        let words = answer.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        guard words.count >= 6 else { return false }
        let germanMarkers: Set<String> = [
            "der", "die", "das", "und", "ist", "nicht", "ich", "du", "sie", "mit",
            "auf", "ein", "eine", "auch", "aber", "wenn", "weil", "kann", "hier",
            "dort", "noch", "sehr", "nur", "wie", "was", "dass", "sind", "hat",
            "habe", "wird", "bitte", "dir", "dein", "deine", "mein", "meine"
        ]
        let englishMarkers: Set<String> = [
            "the", "is", "are", "you", "your", "can", "please", "what", "how",
            "this", "that", "there", "with", "from", "have", "does", "will",
            "would", "should", "here", "which", "about", "than", "into"
        ]
        let hasGermanCharacter = answer.contains { "äöüÄÖÜß".contains($0) }
        let germanCount = words.filter { germanMarkers.contains($0) }.count
        let englishCount = words.filter { englishMarkers.contains($0) }.count
        if expectedHint.hasPrefix("german") {
            return !hasGermanCharacter && germanCount == 0 && englishCount >= 3
        }
        if expectedHint.hasPrefix("russian") || expectedHint.hasPrefix("ukrainian") {
            let hasCyrillic = answer.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
            return !hasCyrillic
        }
        return false
    }

    private static func buildInstructions(
        systemPrompt: String,
        images: [(data: Data, label: String)],
        maxScreenLines: Int
    ) async -> (instructions: String, screenLines: Int) {
        var instructions = systemPrompt
        guard !images.isEmpty else {
            return (instructions, 0)
        }

        if maxScreenLines <= 0 {
            instructions += """


            Note: this on-device model cannot see the attached screenshots and on-device text recognition found no readable text on the screen. Say briefly that the screen text could not be read.
            """
            return (instructions, 0)
        }

        let recognitionResult: (blocks: [String], emptyImageCount: Int, lineCount: Int) = await Task.detached(priority: .userInitiated) {
            var blocks: [String] = []
            var emptyImageCount = 0
            var totalLines = 0
            for image in images {
                let remainingLines = maxScreenLines - totalLines
                guard remainingLines > 0 else { break }
                let recognizedLines = Self.recognizedScreenLines(fromJPEGData: image.data, maxLines: remainingLines)
                if recognizedLines.isEmpty {
                    emptyImageCount += 1
                    continue
                }
                totalLines += recognizedLines.count
                let header = "screen \"\(image.label)\":"
                blocks.append(([header] + recognizedLines).joined(separator: "\n"))
            }
            return (blocks, emptyImageCount, totalLines)
        }.value

        if recognitionResult.blocks.isEmpty || recognitionResult.emptyImageCount == images.count {
            instructions += """


            Note: this on-device model cannot see the attached screenshots and on-device text recognition found no readable text on the screen. Say briefly that the screen text could not be read.
            """
            return (instructions, 0)
        }

        let assembledBlock = recognitionResult.blocks.joined(separator: "\n\n")
        instructions += """


        Note: this on-device model cannot see the attached screenshots. Klick therefore ran on-device text recognition on them. The lines below are the text that is visible on the user's screen right now, with approximate positions in percent from the top-left corner of that screen. Use these lines as your view of the screen: answer screen questions from them, name what is visible, and describe where something is (left, right, top, bottom) from the percentages. Never say that you cannot see the screen. If the user asks how, say briefly that you read the screen through text recognition. If the request needs something text recognition does not cover (colors, layout, images, icons without text), say that plainly in one short sentence. Each screen header names the frontmost app and, when known, the window title; that is what the user is looking at right now, even when the lines below also contain text from other windows.

        To point at a recognized line, convert its position into the image pixel size that is named in the screen header: x = left% divided by 100 times the image width, y = top% divided by 100 times the image height, and emit [POINT:x,y:short label]. Never invent coordinates for something that is not in the lines below.

        \(assembledBlock)
        """
        return (instructions, recognitionResult.lineCount)
    }

    private nonisolated static func recognizedScreenLines(fromJPEGData data: Data, maxLines: Int = 80) -> [String] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return []
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2200,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return []
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results, !observations.isEmpty else {
            return []
        }

        let sorted = observations.sorted { lhs, rhs in
            if lhs.boundingBox.maxY != rhs.boundingBox.maxY {
                return lhs.boundingBox.maxY > rhs.boundingBox.maxY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        // Apple's on-device model has a small context window (~4k tokens),
        // so keep the recognized text short: fewer lines, shorter strings.
        let resolvedMaxLines = max(0, maxLines)
        guard resolvedMaxLines > 0 else {
            return []
        }
        let maxLineLength = 120

        var lines: [String] = []
        lines.reserveCapacity(min(sorted.count, resolvedMaxLines))
        for observation in sorted {
            guard let candidate = observation.topCandidates(1).first else {
                continue
            }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                continue
            }
            let clippedText = text.count > maxLineLength
                ? String(text.prefix(maxLineLength)) + "…"
                : text
            let leftPercent = Int((observation.boundingBox.minX * 100).rounded())
            let topPercent = Int(((1 - observation.boundingBox.maxY) * 100).rounded())
            lines.append("'\(clippedText)' — left ~\(leftPercent)%, top ~\(topPercent)%")
            if lines.count >= resolvedMaxLines {
                break
            }
        }
        return lines
    }
}
