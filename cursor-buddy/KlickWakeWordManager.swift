//
//  KlickWakeWordManager.swift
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
enum KlickVoiceActivationMode: String, CaseIterable, Identifiable {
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

    static func resolved(rawValue: String?) -> KlickVoiceActivationMode {
        guard let rawValue else { return .pushToTalk }
        if rawValue == "toggle_wake_word" { return .alwaysWakeWord }
        return KlickVoiceActivationMode(rawValue: rawValue) ?? .pushToTalk
    }
}

@MainActor
final class KlickWakeWordManager: NSObject, ObservableObject {
    static let defaultWakePhrase = "Hey Klick"
    static weak var shared: KlickWakeWordManager?
    private static let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 24_000,
        channels: 1,
        interleaved: false
    )

    @Published private(set) var wakePhrase: String = KlickWakeWordManager.storedWakePhrase()
    @Published private(set) var isListening = false
    @Published private(set) var isStarting = false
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
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.wake_phrase.changed",
            fields: ["wakePhrase": normalized]
        )
    }

    var onWakeWordDetected: ((String) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var playbackNode: AVAudioPlayerNode?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let requestBox = WakeRecognitionRequestBox()
    private var hasInstalledInputTap = false
    private var sessionID = UUID()
    private var restartTask: Task<Void, Never>?
    private var audioWatchdogTask: Task<Void, Never>?
    private var pendingVoiceProcessingDisableTask: Task<Void, Never>?
    private var carryOverTranscript = ""
    private var wakePlaybackGeneration: UInt64 = 0
    private var isPlaybackVoiceProcessingEnabled = false
    private var lastAudioTapRebuildDate: Date?

    override init() {
        super.init()
        Self.shared = self
    }

    /// Playback through the wake engine is available while the wake listener is
    /// running. Voice processing (echo cancellation) is switched on only for the
    /// duration of a playback, because macOS ducks other audio for as long as a
    /// voice processing unit runs.
    var isWakePlaybackAvailable: Bool {
        audioEngine?.isRunning == true && playbackNode != nil
    }

    var isWakePlaybackActive: Bool {
        playbackNode?.engine != nil && playbackNode?.isPlaying == true
    }

    func stopWakePlayback(resumeListening: Bool = true) {
        cancelPendingVoiceProcessingDisable()
        wakePlaybackGeneration &+= 1
        if let playbackNode, playbackNode.engine != nil {
            playbackNode.stop()
        }
        disablePlaybackVoiceProcessingIfNeeded(reason: "playback_stopped", resumeListening: resumeListening)
    }

    @discardableResult
    func playWAVData(
        _ wavData: Data,
        volume: Float,
        waitUntilFinished: Bool,
        onPlaybackStarted: (() -> Void)?
    ) async throws -> Double {
        guard audioEngine?.isRunning == true,
              playbackNode != nil,
              let playbackFormat = Self.playbackFormat else {
            throw WakeWordError("wake playback engine is not running")
        }

        let buffer = try Self.decodeWAVBuffer(wavData, targetFormat: playbackFormat)
        let seconds = Double(buffer.frameLength) / playbackFormat.sampleRate

        cancelPendingVoiceProcessingDisable()
        wakePlaybackGeneration &+= 1
        let generation = wakePlaybackGeneration

        if !isPlaybackVoiceProcessingEnabled {
            do {
                try rebuildAudioEngine(voiceProcessing: true)
            } catch {
                // Keep the idle listener alive; the TTS client falls back to AVAudioPlayer.
                try? rebuildAudioEngine(voiceProcessing: false)
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "voice.wake_listener.voice_processing_failed",
                    fields: ["error": error.localizedDescription]
                )
                if isListening {
                    scheduleRecognitionRestart(afterMilliseconds: 500, sessionID: sessionID)
                }
                throw error
            }
            isPlaybackVoiceProcessingEnabled = true
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "voice.wake_listener.voice_processing_enabled",
                fields: ["reason": "playback_started"]
            )
        }

        guard let playbackNode, let audioEngine, audioEngine.isRunning else {
            disablePlaybackVoiceProcessingIfNeeded(reason: "playback_finished")
            throw WakeWordError("wake playback engine is not running")
        }

        playbackNode.volume = volume
        playbackNode.stop()
        playbackNode.scheduleBuffer(buffer, completionHandler: nil)
        playbackNode.play()
        onPlaybackStarted?()

        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.wake_listener.playback_started",
            fields: ["durationSeconds": seconds]
        )

        let targetFrames = AVAudioFramePosition(buffer.frameLength)
        let deadline = Date().addingTimeInterval(seconds + 3.0)

        if !waitUntilFinished {
            Task { @MainActor [weak self] in
                guard let self else { return }
                try? await self.waitForWakePlaybackToFinish(
                    playbackNode: playbackNode,
                    audioEngine: audioEngine,
                    targetFrames: targetFrames,
                    deadline: deadline,
                    generation: generation
                )
                self.finishWakePlayback(playbackNode: playbackNode, generation: generation)
            }
            return seconds
        }

        do {
            try await waitForWakePlaybackToFinish(
                playbackNode: playbackNode,
                audioEngine: audioEngine,
                targetFrames: targetFrames,
                deadline: deadline,
                generation: generation
            )
        } catch is CancellationError {
            finishWakePlayback(playbackNode: playbackNode, generation: generation)
            throw CancellationError()
        } catch {
            finishWakePlayback(playbackNode: playbackNode, generation: generation)
            throw error
        }
        finishWakePlayback(playbackNode: playbackNode, generation: generation)
        return seconds
    }

    private func waitForWakePlaybackToFinish(
        playbackNode: AVAudioPlayerNode,
        audioEngine: AVAudioEngine,
        targetFrames: AVAudioFramePosition,
        deadline: Date,
        generation: UInt64
    ) async throws {
        while true {
            try Task.checkCancellation()
            guard wakePlaybackGeneration == generation else {
                throw CancellationError()
            }
            guard audioEngine.isRunning, playbackNode.engine != nil, playbackNode.isPlaying else {
                break
            }
            if let nodeTime = playbackNode.lastRenderTime,
               let playerTime = playbackNode.playerTime(forNodeTime: nodeTime),
               playerTime.sampleTime >= targetFrames {
                break
            }
            if Date() >= deadline {
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    /// Stops the player and schedules voice-processing teardown after 3 s if this
    /// playback is still the current one; a newer playback, stopWakePlayback or tearDown
    /// cancels or supersedes the pending teardown.
    private func finishWakePlayback(playbackNode: AVAudioPlayerNode, generation: UInt64) {
        guard wakePlaybackGeneration == generation else { return }
        if playbackNode.engine != nil {
            playbackNode.stop()
        }
        schedulePlaybackVoiceProcessingDisable(afterMilliseconds: 3000, generation: generation)
    }

    private func cancelPendingVoiceProcessingDisable() {
        pendingVoiceProcessingDisableTask?.cancel()
        pendingVoiceProcessingDisableTask = nil
    }

    private func schedulePlaybackVoiceProcessingDisable(afterMilliseconds delay: Int, generation: UInt64) {
        cancelPendingVoiceProcessingDisable()
        guard isPlaybackVoiceProcessingEnabled else { return }
        pendingVoiceProcessingDisableTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(delay))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.wakePlaybackGeneration == generation else { return }
            self.pendingVoiceProcessingDisableTask = nil
            self.disablePlaybackVoiceProcessingIfNeeded(reason: "playback_finished")
        }
    }

    func start() async {
        guard !isListening, !isStarting else { return }

        restartTask?.cancel()
        restartTask = nil
        isStarting = true
        latestTranscript = ""
        carryOverTranscript = ""
        let nextSessionID = UUID()
        sessionID = nextSessionID

        do {
            guard await requestMicrophonePermission() else {
                throw WakeWordError("Microphone permission is required for Hey Klick listening.")
            }
            guard isCurrentStart(nextSessionID) else {
                if sessionID == nextSessionID {
                    isStarting = false
                }
                return
            }
            guard await requestSpeechPermission() else {
                throw WakeWordError("Speech Recognition permission is required for Hey Klick listening.")
            }
            guard isCurrentStart(nextSessionID) else {
                if sessionID == nextSessionID {
                    isStarting = false
                }
                return
            }
            guard let speechRecognizer = Self.makeBestAvailableSpeechRecognizer() else {
                throw WakeWordError("On-device wake-word listening is not available on this Mac.")
            }
            guard speechRecognizer.supportsOnDeviceRecognition else {
                throw WakeWordError("This Mac does not expose on-device Speech recognition for the current locale, so Klick will not run an always-listening remote gate.")
            }
            guard isCurrentStart(nextSessionID) else {
                if sessionID == nextSessionID {
                    isStarting = false
                }
                return
            }

            try startRecognitionSession(speechRecognizer: speechRecognizer, sessionID: nextSessionID)
            guard isCurrentStart(nextSessionID) else {
                if sessionID == nextSessionID {
                    isStarting = false
                }
                tearDownRecognition(cancelTask: true)
                return
            }
            isStarting = false
            isListening = true
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "internal",
                event: "voice.wake_listener.started",
                fields: [
                    "engine": "apple_speech_on_device",
                    "wakePhrase": wakePhrase
                ]
            )
            lastAudioTapRebuildDate = nil
            startAudioWatchdog()
        } catch {
            // Stop may have happened while macOS was showing a permission
            // prompt. That invalidates this start; it must not tear down or
            // overwrite a newer session when the prompt finally returns.
            guard sessionID == nextSessionID else { return }
            isStarting = false
            isListening = false
            tearDownRecognition(cancelTask: true)
            KlickMessageLogStore.shared.append(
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
        audioWatchdogTask?.cancel()
        audioWatchdogTask = nil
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
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.wake_listener.stopped",
            fields: ["reason": reason]
        )
    }

    private func ensureAudioEngine() throws {
        let engine: AVAudioEngine
        if let existing = audioEngine {
            engine = existing
        } else {
            let created = AVAudioEngine()
            audioEngine = created
            engine = created
        }

        if playbackNode == nil {
            guard let playbackFormat = Self.playbackFormat else {
                throw WakeWordError("Could not initialize wake playback audio format.")
            }
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: playbackFormat)
            playbackNode = node
        }

        installInputTapIfNeeded(on: engine)
    }

    private func installInputTapIfNeeded(on engine: AVAudioEngine) {
        guard !hasInstalledInputTap else { return }
        let inputFormat = engine.inputNode.outputFormat(forBus: 0)
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [requestBox] buffer, _ in
            requestBox.append(buffer)
        }
        requestBox.markAudioEpoch()
        hasInstalledInputTap = true
    }

    /// Replaces the wake engine with a fresh instance. Voice processing is never
    /// toggled on a reused engine: macOS ducks other audio for as long as a voice
    /// processing unit runs, so it is only enabled while Klick speaks.
    private func rebuildAudioEngine(voiceProcessing: Bool) throws {
        requestBox.set(nil)
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil

        if let playbackNode, playbackNode.engine != nil {
            playbackNode.stop()
        }
        if let audioEngine, audioEngine.isRunning {
            audioEngine.stop()
        }
        if hasInstalledInputTap {
            audioEngine?.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        playbackNode = nil
        hasInstalledInputTap = false

        guard let playbackFormat = Self.playbackFormat else {
            throw WakeWordError("Could not initialize wake playback audio format.")
        }
        let created = AVAudioEngine()
        let node = AVAudioPlayerNode()
        created.attach(node)
        created.connect(node, to: created.mainMixerNode, format: playbackFormat)

        if voiceProcessing {
            try created.inputNode.setVoiceProcessingEnabled(true)
            created.inputNode.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                enableAdvancedDucking: true,
                duckingLevel: .min
            )
        }

        let inputFormat = created.inputNode.outputFormat(forBus: 0)
        created.inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [requestBox] buffer, _ in
            requestBox.append(buffer)
        }
        requestBox.markAudioEpoch()
        created.prepare()
        do {
            try created.start()
        } catch {
            created.inputNode.removeTap(onBus: 0)
            throw error
        }
        audioEngine = created
        playbackNode = node
        hasInstalledInputTap = true
        if isListening {
            if let recognizer = Self.makeBestAvailableSpeechRecognizer() {
                beginRecognitionRequest(speechRecognizer: recognizer, sessionID: sessionID)
            } else {
                scheduleRecognitionRestart(afterMilliseconds: 0, sessionID: sessionID)
            }
        }
    }

    private func disablePlaybackVoiceProcessingIfNeeded(reason: String, resumeListening: Bool = true) {
        cancelPendingVoiceProcessingDisable()
        guard isPlaybackVoiceProcessingEnabled else { return }
        isPlaybackVoiceProcessingEnabled = false
        let shouldResumeListening = isListening
        tearDownRecognition(cancelTask: true)
        isListening = false
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.wake_listener.voice_processing_disabled",
            fields: ["reason": reason]
        )
        if shouldResumeListening && resumeListening {
            scheduleFreshListenerRestart(afterMilliseconds: 400)
        }
    }

    private func startAudioWatchdog() {
        audioWatchdogTask?.cancel()
        audioWatchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled, let self else { return }
                guard self.isListening, !self.isStarting, !self.isPlaybackVoiceProcessingEnabled else { continue }
                if (self.requestBox.secondsSinceLastBuffer() ?? .infinity) > 2.0 {
                    self.recoverFromSilentAudioTapIfNeeded()
                }
            }
        }
    }

    /// macOS stops delivering input-tap buffers after a voice-processing engine is
    /// torn down; the recognizer then fails instantly with "No speech detected" in a
    /// loop. Restart the whole listener when no buffer has arrived (at most once per 3 s).
    private func recoverFromSilentAudioTapIfNeeded() {
        guard isListening, !isPlaybackVoiceProcessingEnabled, !isStarting, (requestBox.secondsSinceLastBuffer() ?? .infinity) > 2.0 else { return }
        if let last = lastAudioTapRebuildDate, Date().timeIntervalSince(last) < 3.0 { return }
        lastAudioTapRebuildDate = Date()
        requestBox.markAudioEpoch()
        tearDownRecognition(cancelTask: true)
        isListening = false
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.wake_listener.audio_tap_rebuilt",
            fields: ["reason": "no_audio_buffers"]
        )
        scheduleFreshListenerRestart(afterMilliseconds: 300)
    }

    /// After voice processing has run, macOS leaves the input tap silent on a fresh
    /// engine; only a full stop/start of the listener brings audio back.
    private func scheduleFreshListenerRestart(afterMilliseconds delay: Int) {
        restartTask?.cancel()
        let scheduledSessionID = sessionID
        restartTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(delay))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.sessionID == scheduledSessionID,
                  !self.isListening,
                  !self.isStarting else { return }
            self.restartTask = nil
            await self.start()
        }
    }

    private func beginRecognitionRequest(
        speechRecognizer: SFSpeechRecognizer,
        sessionID: UUID
    ) {
        requestBox.set(nil)
        recognitionTask?.cancel()
        recognitionTask = nil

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
        requestBox.set(recognitionRequest)

        recognitionTask = speechRecognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor [weak self] in
                self?.handleRecognitionEvent(result: result, error: error, sessionID: sessionID)
            }
        }
    }

    private func startRecognitionSession(
        speechRecognizer: SFSpeechRecognizer,
        sessionID: UUID
    ) throws {
        try ensureAudioEngine()
        beginRecognitionRequest(speechRecognizer: speechRecognizer, sessionID: sessionID)
        if let engine = audioEngine, !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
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
            if Self.isNoSpeechDetectedError(error) {
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.wake_listener.recognition_error",
                    fields: ["error": message, "benign": true]
                )
            } else if !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "voice.wake_listener.recognition_error",
                    fields: ["error": message]
                )
            }
            let rawCarrySource = result?.bestTranscription.formattedString
            let carrySource = rawCarrySource.flatMap { $0.isEmpty ? nil : $0 } ?? latestTranscript
            carryOverTranscript = String(carrySource.suffix(60))
            recoverFromSilentAudioTapIfNeeded()
            scheduleRecognitionRestart(afterMilliseconds: 500, sessionID: sessionID)
        } else if result?.isFinal == true {
            let rawCarrySource = result?.bestTranscription.formattedString
            let carrySource = rawCarrySource.flatMap { $0.isEmpty ? nil : $0 } ?? latestTranscript
            carryOverTranscript = String(carrySource.suffix(60))
            scheduleRecognitionRestart(afterMilliseconds: 200, sessionID: sessionID)
        }
    }

    private static func isNoSpeechDetectedError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == "kAFAssistantErrorDomain", nsError.code == 1110 {
            return true
        }
        return error.localizedDescription
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .contains("no speech detected")
    }

    private func scheduleRecognitionRestart(afterMilliseconds delay: Int, sessionID: UUID) {
        guard self.sessionID == sessionID, isListening else { return }
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(delay))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.sessionID == sessionID,
                  self.isListening,
                  !self.isStarting else { return }
            self.restartTask = nil
            do {
                guard let recognizer = Self.makeBestAvailableSpeechRecognizer() else {
                    throw WakeWordError("On-device wake-word listening is not available on this Mac.")
                }
                try self.startRecognitionSession(speechRecognizer: recognizer, sessionID: sessionID)
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.wake_listener.restarted",
                    fields: ["wakePhrase": self.wakePhrase]
                )
            } catch {
                self.isListening = false
                self.tearDownRecognition(cancelTask: true)
                KlickMessageLogStore.shared.append(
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
        restartTask?.cancel()
        restartTask = nil
        sessionID = UUID()
        isStarting = false
        isListening = false
        carryOverTranscript = ""
        tearDownRecognition(cancelTask: true)
        KlickMessageLogStore.shared.append(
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
        cancelPendingVoiceProcessingDisable()
        audioWatchdogTask?.cancel()
        audioWatchdogTask = nil
        wakePlaybackGeneration &+= 1
        if let playbackNode, playbackNode.engine != nil {
            playbackNode.stop()
        }
        requestBox.set(nil)
        if hasInstalledInputTap {
            audioEngine?.inputNode.removeTap(onBus: 0)
            hasInstalledInputTap = false
        }
        if let audioEngine, audioEngine.isRunning {
            audioEngine.stop()
        }
        if let audioEngine, audioEngine.inputNode.isVoiceProcessingEnabled {
            try? audioEngine.inputNode.setVoiceProcessingEnabled(false)
        }
        isPlaybackVoiceProcessingEnabled = false
        audioEngine = nil
        playbackNode = nil
        hasInstalledInputTap = false
        if cancelTask {
            recognitionTask?.cancel()
        } else {
            recognitionRequest?.endAudio()
        }
        recognitionTask = nil
        recognitionRequest = nil
    }

    private static func decodeWAVBuffer(
        _ wavData: Data,
        targetFormat: AVAudioFormat
    ) throws -> AVAudioPCMBuffer {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-wake-tts-\(UUID().uuidString).wav")
        try wavData.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let file = try AVAudioFile(forReading: tempURL)
        guard file.length > 0,
              let sourceBuffer = AVAudioPCMBuffer(
                  pcmFormat: file.processingFormat,
                  frameCapacity: AVAudioFrameCount(file.length)
              ) else {
            throw WakeWordError("wake playback WAV buffer is empty")
        }
        try file.read(into: sourceBuffer)
        guard sourceBuffer.frameLength > 0 else {
            throw WakeWordError("wake playback WAV buffer contained no frames")
        }

        if sourceBuffer.format == targetFormat {
            return sourceBuffer
        }

        guard sourceBuffer.format.sampleRate > 0,
              let converter = AVAudioConverter(from: sourceBuffer.format, to: targetFormat) else {
            throw WakeWordError("could not create audio converter for wake playback")
        }

        let ratio = targetFormat.sampleRate / sourceBuffer.format.sampleRate
        let outputCapacity = max(AVAudioFrameCount(ceil(Double(sourceBuffer.frameLength) * ratio)) + 64, 1)
        guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            throw WakeWordError("could not allocate converted buffer for wake playback")
        }

        var providedInput = false
        var conversionError: NSError?
        let status = converter.convert(to: convertedBuffer, error: &conversionError) { _, outStatus in
            if providedInput {
                outStatus.pointee = .endOfStream
                return nil
            }
            providedInput = true
            outStatus.pointee = .haveData
            return sourceBuffer
        }

        if status == .error || conversionError != nil {
            throw conversionError ?? WakeWordError("audio format conversion failed for wake playback")
        }
        guard convertedBuffer.frameLength > 0 else {
            throw WakeWordError("converted wake playback buffer contained no frames")
        }
        return convertedBuffer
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

        let paddedTranscript = " " + transcriptNorm + " "
        if paddedTranscript.contains(" " + phraseNorm + " ") {
            return true
        }

        // Default phrase ("Hey Klick"): only the fixed alias pairs below count
        // as misrecognitions, checked at word boundaries. No generic fuzzy
        // matching — the former compact edit-distance rule also fired on
        // similar-sounding everyday words ("hey clock", "hey gluck",
        // "hey kick", "they click").
        if phraseNorm == normalizedForMatching(defaultWakePhrase) {
            let aliases = [
                "hey clicky", "hay clicky",
                "hey cliquey", "hay cliquey",
                "hay klick", "hey click", "hay click",
                "hei klick", "hey klik"
            ]
            return aliases.contains { paddedTranscript.contains(" " + $0 + " ") }
        }

        // Custom phrase: token window of exactly the phrase length, at most
        // one token off by a single character (tokens of 5+ characters only).
        let phraseTokens = phraseNorm.split(separator: " ").map(String.init)
        let transcriptTokens = transcriptNorm.split(separator: " ").map(String.init)
        guard phraseTokens.count >= 2,
              phraseTokens.joined().count >= 8,
              transcriptTokens.count >= phraseTokens.count else { return false }

        for start in 0...(transcriptTokens.count - phraseTokens.count) {
            var nonExactCount = 0
            var matches = true
            for (phraseToken, transcriptToken) in zip(phraseTokens, transcriptTokens[start..<(start + phraseTokens.count)]) {
                if phraseToken == transcriptToken { continue }
                nonExactCount += 1
                if nonExactCount > 1 || phraseToken.count < 5 || levenshteinDistance(phraseToken, transcriptToken) > 1 {
                    matches = false
                    break
                }
            }
            if matches { return true }
        }

        return false
    }

    static func transcriptIsOnlyWakePhrase(_ transcript: String, phrase: String) -> Bool {
        let phraseNorm = normalizedForMatching(phrase)
        let transcriptNorm = normalizedForMatching(transcript)
        guard !phraseNorm.isEmpty, !transcriptNorm.isEmpty else { return false }
        guard Self.transcript(transcript, containsWakePhrase: phrase) else { return false }
        let phraseCompact = phraseNorm.replacingOccurrences(of: " ", with: "")
        let transcriptCompact = transcriptNorm.replacingOccurrences(of: " ", with: "")
        return abs(transcriptCompact.count - phraseCompact.count) <= 2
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

private final class WakeRecognitionRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRequest: SFSpeechAudioBufferRecognitionRequest?
    private var lastBufferDate: Date?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        storedRequest = request
        lock.unlock()
    }

    func current() -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock()
        defer { lock.unlock() }
        return storedRequest
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let request = storedRequest
        if request != nil {
            lastBufferDate = Date()
        }
        lock.unlock()
        request?.append(buffer)
    }

    func markAudioEpoch() {
        lock.lock()
        lastBufferDate = nil
        lock.unlock()
    }

    func secondsSinceLastBuffer() -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        guard let lastBufferDate else { return nil }
        return Date().timeIntervalSince(lastBufferDate)
    }
}

private struct WakeWordError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
