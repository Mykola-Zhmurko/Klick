//
//  OpenClickyWakeWordManager.swift
//  cursor-buddy
//
//  Local-only wake-word listener for hands-free OpenClicky voice activation.
//  This first implementation uses Apple's on-device Speech recognizer so the
//  room audio gate stays local until the wake phrase is detected.
//

import AVFoundation
import Combine
import Foundation
import Speech

@MainActor
enum OpenClickyVoiceActivationMode: String, CaseIterable, Identifiable {
    case pushToTalk = "push_to_talk"
    case alwaysWakeWord = "always_wake_word"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pushToTalk: return "Push to talk"
        case .alwaysWakeWord: return "Always listening"
        }
    }

    var subtitle: String {
        switch self {
        case .pushToTalk:
            return "Hold the activation keys"
        case .alwaysWakeWord:
            return "Hey Klick stays armed"
        }
    }

    var usesWakeWord: Bool {
        self != .pushToTalk
    }

    static func resolved(rawValue: String?) -> OpenClickyVoiceActivationMode {
        guard let rawValue else { return .pushToTalk }
        if rawValue == "toggle_wake_word" { return .alwaysWakeWord }
        return OpenClickyVoiceActivationMode(rawValue: rawValue) ?? .pushToTalk
    }
}

@MainActor
final class OpenClickyWakeWordManager: NSObject, ObservableObject {
    static let defaultWakePhrase = "Hey Klick"

    @Published private(set) var wakePhrase: String = OpenClickyWakeWordManager.storedWakePhrase()
    @Published private(set) var isListening = false
    @Published private(set) var isStarting = false
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var latestTranscript = ""

    private static func storedWakePhrase() -> String {
        normalizedWakePhrase(UserDefaults.standard.string(forKey: AppBundleConfiguration.userWakePhraseDefaultsKey) ?? "")
    }

    static func normalizedWakePhrase(_ raw: String) -> String {
        let collapsed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let clipped = String(collapsed.prefix(48)).trimmingCharacters(in: .whitespacesAndNewlines)
        return clipped.isEmpty ? defaultWakePhrase : clipped
    }

    func setWakePhrase(_ raw: String) {
        let normalized = Self.normalizedWakePhrase(raw)
        guard normalized != wakePhrase else { return }
        wakePhrase = normalized
        UserDefaults.standard.set(normalized, forKey: AppBundleConfiguration.userWakePhraseDefaultsKey)
        OpenClickyMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.wake_phrase.changed",
            fields: ["wakePhrase": normalized]
        )
    }

    var onWakeWordDetected: ((String) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var hasInstalledInputTap = false
    private var sessionID = UUID()
    private var restartTask: Task<Void, Never>?
    private var carryOverTranscript = ""

    func start() async {
        guard !isListening, !isStarting else { return }

        restartTask?.cancel()
        restartTask = nil
        isStarting = true
        lastErrorMessage = nil
        latestTranscript = ""
        carryOverTranscript = ""
        let nextSessionID = UUID()
        sessionID = nextSessionID

        do {
            guard await requestMicrophonePermission() else {
                throw WakeWordError("Microphone permission is required for Hey Klick listening.")
            }
            guard isCurrentStart(nextSessionID) else { return }
            guard await requestSpeechPermission() else {
                throw WakeWordError("Speech Recognition permission is required for Hey Klick listening.")
            }
            guard isCurrentStart(nextSessionID) else { return }
            guard let speechRecognizer = Self.makeBestAvailableSpeechRecognizer() else {
                throw WakeWordError("On-device wake-word listening is not available on this Mac.")
            }
            guard speechRecognizer.supportsOnDeviceRecognition else {
                throw WakeWordError("This Mac does not expose on-device Speech recognition for the current locale, so Klick will not run an always-listening remote gate.")
            }
            guard isCurrentStart(nextSessionID) else { return }

            try startRecognitionSession(speechRecognizer: speechRecognizer, sessionID: nextSessionID)
            guard isCurrentStart(nextSessionID) else {
                tearDownRecognition(cancelTask: true)
                return
            }
            isStarting = false
            isListening = true
            OpenClickyMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "voice.wake_listener.started",
                fields: [
                    "engine": "apple_speech_on_device",
                    "wakePhrase": wakePhrase
                ]
            )
        } catch {
            // Stop may have happened while macOS was showing a permission
            // prompt. That invalidates this start; it must not tear down or
            // overwrite a newer session when the prompt finally returns.
            guard sessionID == nextSessionID else { return }
            isStarting = false
            isListening = false
            lastErrorMessage = error.localizedDescription
            tearDownRecognition(cancelTask: true)
            OpenClickyMessageLogStore.shared.append(
                lane: "voice",
                direction: "error",
                event: "voice.wake_listener.start_failed",
                fields: ["error": error.localizedDescription]
            )
        }
    }

    func stop(reason: String = "stopped") {
        restartTask?.cancel()
        restartTask = nil
        carryOverTranscript = ""
        let hadActiveSession = isListening || isStarting || recognitionTask != nil || (audioEngine?.isRunning ?? false)
        // Invalidate an in-flight async permission/start sequence before
        // changing the visible state. Without this, granting a permission
        // after Stop would start the microphone listener again.
        sessionID = UUID()
        isStarting = false
        isListening = false
        tearDownRecognition(cancelTask: true)
        guard hadActiveSession else { return }
        OpenClickyMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.wake_listener.stopped",
            fields: ["reason": reason]
        )
    }

    private func startRecognitionSession(
        speechRecognizer: SFSpeechRecognizer,
        sessionID: UUID
    ) throws {
        tearDownRecognition(cancelTask: true)

        let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest.shouldReportPartialResults = true
        recognitionRequest.requiresOnDeviceRecognition = true
        recognitionRequest.addsPunctuation = false
        recognitionRequest.taskHint = .search
        var contextualStrings: [String] = []
        for candidate in [wakePhrase, Self.defaultWakePhrase, "Klick"] where !contextualStrings.contains(candidate) {
            contextualStrings.append(candidate)
        }
        recognitionRequest.contextualStrings = contextualStrings
        self.recognitionRequest = recognitionRequest

        recognitionTask = speechRecognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor [weak self] in
                self?.handleRecognitionEvent(result: result, error: error, sessionID: sessionID)
            }
        }

        let engine: AVAudioEngine
        if let existing = audioEngine {
            engine = existing
        } else {
            let created = AVAudioEngine()
            audioEngine = created
            engine = created
        }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak recognitionRequest] buffer, _ in
            recognitionRequest?.append(buffer)
        }
        hasInstalledInputTap = true
        engine.prepare()
        try engine.start()
    }

    private func handleRecognitionEvent(
        result: SFSpeechRecognitionResult?,
        error: Error?,
        sessionID: UUID
    ) {
        guard self.sessionID == sessionID else { return }

        if let result {
            let transcript = result.bestTranscription.formattedString
            latestTranscript = transcript
            let combinedTranscript = carryOverTranscript.isEmpty
                ? transcript
                : carryOverTranscript + " " + transcript
            if Self.transcript(combinedTranscript, containsWakePhrase: wakePhrase) {
                handleWakeDetected(combinedTranscript)
                return
            }
        }

        if let error {
            let message = error.localizedDescription
            if !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lastErrorMessage = message
                OpenClickyMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "voice.wake_listener.recognition_error",
                    fields: ["error": message]
                )
            }
            let rawCarrySource = result?.bestTranscription.formattedString
            let carrySource = (rawCarrySource?.isEmpty == false ? rawCarrySource! : latestTranscript)
            carryOverTranscript = String(carrySource.suffix(60))
            scheduleRecognitionRestart(afterMilliseconds: 500, sessionID: sessionID)
        } else if result?.isFinal == true {
            let rawCarrySource = result?.bestTranscription.formattedString
            let carrySource = (rawCarrySource?.isEmpty == false ? rawCarrySource! : latestTranscript)
            carryOverTranscript = String(carrySource.suffix(60))
            scheduleRecognitionRestart(afterMilliseconds: 200, sessionID: sessionID)
        }
    }

    private func scheduleRecognitionRestart(afterMilliseconds delay: Int, sessionID: UUID) {
        guard self.sessionID == sessionID, isListening else { return }
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard let self, self.sessionID == sessionID, self.isListening, !self.isStarting else { return }
            self.restartTask = nil
            do {
                guard let recognizer = Self.makeBestAvailableSpeechRecognizer() else {
                    throw WakeWordError("On-device wake-word listening is not available on this Mac.")
                }
                try self.startRecognitionSession(speechRecognizer: recognizer, sessionID: sessionID)
                self.lastErrorMessage = nil
                OpenClickyMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.wake_listener.restarted",
                    fields: ["wakePhrase": self.wakePhrase]
                )
            } catch {
                self.lastErrorMessage = error.localizedDescription
                self.isListening = false
                self.tearDownRecognition(cancelTask: true)
                OpenClickyMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "voice.wake_listener.start_failed",
                    fields: ["error": error.localizedDescription]
                )
            }
        }
    }

    private func handleWakeDetected(_ transcript: String) {
        let callback = onWakeWordDetected
        // Suppress any queued recognition callbacks from the completed
        // listener before handing control back to the app.
        sessionID = UUID()
        isListening = false
        carryOverTranscript = ""
        tearDownRecognition(cancelTask: true)
        OpenClickyMessageLogStore.shared.append(
            lane: "voice",
            direction: "incoming",
            event: "voice.wake_word.detected",
            fields: [
                "wakePhrase": wakePhrase,
                "transcriptLength": transcript.count
            ]
        )
        callback?(transcript)
    }

    private func isCurrentStart(_ candidateSessionID: UUID) -> Bool {
        sessionID == candidateSessionID && isStarting && !isListening
    }

    private func tearDownRecognition(cancelTask: Bool) {
        if hasInstalledInputTap {
            audioEngine?.inputNode.removeTap(onBus: 0)
            hasInstalledInputTap = false
        }
        if let audioEngine, audioEngine.isRunning {
            audioEngine.stop()
        }
        if cancelTask {
            recognitionTask?.cancel()
        } else {
            recognitionRequest?.endAudio()
        }
        recognitionTask = nil
        recognitionRequest = nil
    }

    private static func makeBestAvailableSpeechRecognizer() -> SFSpeechRecognizer? {
        let preferredLocales = [Locale(identifier: "en-US"), Locale.autoupdatingCurrent]
        for locale in preferredLocales {
            if let speechRecognizer = SFSpeechRecognizer(locale: locale), speechRecognizer.supportsOnDeviceRecognition {
                return speechRecognizer
            }
        }
        return SFSpeechRecognizer()
    }

    private static func normalizedForMatching(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }

    static func transcript(_ transcript: String, containsWakePhrase phrase: String) -> Bool {
        let phraseNorm = normalizedForMatching(phrase)
        guard !phraseNorm.isEmpty else { return false }

        let transcriptNorm = normalizedForMatching(transcript)
        guard !transcriptNorm.isEmpty else { return false }

        if (" " + transcriptNorm + " ").contains(" " + phraseNorm + " ") {
            return true
        }

        if phraseNorm == normalizedForMatching(defaultWakePhrase) {
            if transcriptNorm.contains("hey clicky")
                || transcriptNorm.contains("hay clicky")
                || transcriptNorm.contains("hey cliquey")
                || transcriptNorm.contains("hay cliquey")
                || transcriptNorm.contains("hay klick")
                || transcriptNorm.contains("hey click")
                || transcriptNorm.contains("hay click")
                || transcriptNorm.contains("hei klick")
                || transcriptNorm.contains("hey klik") {
                return true
            }
        }

        guard phraseNorm.count >= 8 else { return false }

        let phraseTokens = phraseNorm.split(separator: " ").map(String.init)
        let transcriptTokens = transcriptNorm.split(separator: " ").map(String.init)
        guard !phraseTokens.isEmpty, !transcriptTokens.isEmpty else { return false }

        let phraseCompact = phraseTokens.joined()
        let minWindowSize = max(1, phraseTokens.count - 1)
        let maxWindowSize = phraseTokens.count + 1

        for windowSize in minWindowSize...maxWindowSize where windowSize <= transcriptTokens.count {
            for start in 0...(transcriptTokens.count - windowSize) {
                let window = Array(transcriptTokens[start..<(start + windowSize)])

                if windowSize == phraseTokens.count {
                    var allMatchWithCloseRule = true
                    var relaxedCount = 0
                    var nonExactCount = 0

                    for (pTok, tTok) in zip(phraseTokens, window) {
                        if pTok == tTok {
                            continue
                        }
                        nonExactCount += 1
                        let dist = levenshteinDistance(pTok, tTok)
                        if !(pTok.count >= 4 && dist <= 1) {
                            allMatchWithCloseRule = false
                        }
                        if pTok.count >= 6 && dist <= 2 {
                            relaxedCount += 1
                        }
                    }

                    if allMatchWithCloseRule || (nonExactCount == 1 && relaxedCount == 1) {
                        return true
                    }
                }

                let windowCompact = window.joined()
                if abs(windowCompact.count - phraseCompact.count) <= 2,
                   levenshteinDistance(windowCompact, phraseCompact) <= 2 {
                    return true
                }
            }
        }

        return false
    }

    private static func levenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }

        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)

        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + cost
                )
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    private func requestSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}

private struct WakeWordError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
