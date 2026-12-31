//
//  LocalMLXAudioTTSClient.swift
//  cursor-buddy
//
//  Local mlx-audio OpenAI-compatible text-to-speech client.
//  POSTs `<base>/v1/audio/speech` and plays the returned WAV bytes via AVAudioPlayer.
//

import AVFoundation
import Foundation
import NaturalLanguage

nonisolated enum LocalMLXAudioEndpoint {
    static let defaultBaseURLString = AppBundleConfiguration.defaultLocalAudioBaseURL
    static let defaultTTSModelID = AppBundleConfiguration.defaultLocalAudioTTSModelID
    static let defaultSTTModelID = AppBundleConfiguration.defaultLocalAudioSTTModelID

    /// Validates and normalizes the local mlx-audio server base URL.
    /// Strips trailing slashes and an optional trailing `/v1` so endpoint builders
    /// always produce `<base>/v1/audio/speech`, `<base>/v1/audio/transcriptions`,
    /// and `<base>/v1/models`.
    static func normalizedBaseURL(from rawValue: String? = AppBundleConfiguration.localAudioBaseURL()) -> URL? {
        let trimmed = (rawValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = trimmed.isEmpty ? defaultBaseURLString : trimmed

        while candidate.hasSuffix("/") {
            candidate.removeLast()
        }
        if candidate.lowercased().hasSuffix("/v1") {
            candidate.removeLast(3)
            while candidate.hasSuffix("/") {
                candidate.removeLast()
            }
        }

        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }

        return URL(string: candidate)
    }

    static func speechURL(baseURL: URL) -> URL {
        baseURL
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("audio", isDirectory: true)
            .appendingPathComponent("speech", isDirectory: false)
    }

    static func speechModelsURL(baseURL: URL) -> URL {
        baseURL
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("audio", isDirectory: true)
            .appendingPathComponent("speech", isDirectory: true)
            .appendingPathComponent("models", isDirectory: false)
    }

    static func transcriptionsURL(baseURL: URL) -> URL {
        baseURL
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("audio", isDirectory: true)
            .appendingPathComponent("transcriptions", isDirectory: false)
    }

    static func modelsURL(baseURL: URL) -> URL {
        baseURL
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("models", isDirectory: false)
    }

    static func extractServerErrorMessage(from data: Data, statusCode: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorDict = json["error"] as? [String: Any],
               let message = errorDict["message"] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "HTTP \(statusCode): \(message.trimmingCharacters(in: .whitespacesAndNewlines))"
            }
            if let detail = json["detail"] as? String,
               !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "HTTP \(statusCode): \(detail.trimmingCharacters(in: .whitespacesAndNewlines))"
            }
            if let message = json["message"] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "HTTP \(statusCode): \(message.trimmingCharacters(in: .whitespacesAndNewlines))"
            }
        }

        let rawText = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !rawText.isEmpty {
            return "HTTP \(statusCode): \(String(rawText.prefix(500)))"
        }
        return "HTTP \(statusCode): Local mlx-audio server returned an error."
    }
}

nonisolated struct LocalMLXAudioTTSError: LocalizedError, CustomNSError {
    static var errorDomain: String { "LocalMLXAudioTTS" }
    static let httpFailureCode: Int = -102

    let code: Int
    let message: String

    var errorCode: Int { code }

    var errorDescription: String? { message }

    var errorUserInfo: [String: Any] {
        [NSLocalizedDescriptionKey: message]
    }
}

private nonisolated final class LocalMLXAudioPlayerDelegate: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    weak var owner: LocalMLXAudioTTSClient?

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak owner] in
            owner?.handleAudioPlayerDidFinish(playerID: playerID, successfully: flag, decodeError: nil)
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak owner] in
            owner?.handleAudioPlayerDidFinish(
                playerID: playerID,
                successfully: false,
                decodeError: error
            )
        }
    }
}

nonisolated struct CloudTTSVoiceCatalogResult: Sendable, Equatable {
    let voices: [String]
    let reachedEndpoint: Bool
}

private nonisolated struct SpeechModelCatalogEntry: Sendable {
    let responseFormats: [String]
    let voices: [String]

    static let empty = SpeechModelCatalogEntry(responseFormats: [], voices: [])
}

private nonisolated final class SpeechModelCatalogCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: SpeechModelCatalogEntry] = [:]

    func value(forKey key: String) -> SpeechModelCatalogEntry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    func setValue(_ value: SpeechModelCatalogEntry, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        entries[key] = value
    }

    func removeValue(forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeValue(forKey: key)
    }
}

private nonisolated final class LanguageVoiceSelectionCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: String] = [:]

    func value(forKey key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    func setValue(_ value: String, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        entries[key] = value
    }

    func removeValues(withKeyPrefix prefix: String) {
        lock.lock()
        defer { lock.unlock() }
        entries = entries.filter { !$0.key.hasPrefix(prefix) }
    }
}

private nonisolated final class ResponseVoiceLock: @unchecked Sendable {
    private let lock = NSLock()
    private var voice: String?
    private var isResolved = false

    func resolve(_ candidate: String?) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if isResolved {
            return voice
        }
        voice = candidate
        isResolved = true
        return candidate
    }
}

private nonisolated enum SpeechCatalogFetchAttempt: Sendable {
    case success(SpeechModelCatalogEntry)
    case httpError(Int)
    case transportError
    case cancelled
}

private nonisolated struct ResolvedCloudSpeechParameters: Sendable {
    let responseFormats: [String]
    let voice: String?
    let fallbackVoice: String?
    let isExplicitVoice: Bool
}

private nonisolated struct ParsedCloudTTSVoice: Sendable {
    let person: String
    let languageCode: String
}

private nonisolated struct CloudVoicePerson: Sendable {
    let variants: [String: String]
    let defaultVoice: String

    func voice(forLanguageCode code: String?) -> String {
        if let code, let directVoice = variants[code] {
            return directVoice
        }
        if code == "uk", let russianVoice = variants["ru"] {
            return russianVoice
        }
        return defaultVoice
    }
}

@MainActor
final class LocalMLXAudioTTSClient: KlickTTSClient {
    /// Language code of the answer being spoken ("de"/"en"/"ru"/"uk"/"pl"/"es"/"sq"),
    /// set by CompanionManager from the user's utterance; nil = detect from the text.
    static var responseLanguageCode: String?
    nonisolated static let streamSampleRate: Double = 24_000
    nonisolated static let supportedCloudTTSLanguageCodes: [String] = [
        "de", "en", "ru", "uk", "pl", "es", "sq"
    ]
    nonisolated private static let minimumMultilingualVoiceVariantCount = 3
    nonisolated private static let speechModelCatalogCache = SpeechModelCatalogCache()
    nonisolated private static let languageVoiceSelectionCache = LanguageVoiceSelectionCache()
    nonisolated private static let catalogDiscoverySession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    private let session: URLSession
    private let playerDelegate = LocalMLXAudioPlayerDelegate()

    private var activeAudioPlayer: AVAudioPlayer?
    private var activePlayerID: ObjectIdentifier?
    private var playbackContinuation: CheckedContinuation<Void, Error>?
    private var activeRequestTask: Task<(Data, Int, URL), Error>?
    private var playbackGeneration: UInt64 = 0
    private var isPlaybackActive = false

    // Optional streaming fallback engine (only created if beginStreamingResponse is called)
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private weak var activeStreamingSession: StreamingTTSSession?

    private var selectedTTSProvider: KlickTTSProvider {
        KlickTTSProvider.resolve(AppBundleConfiguration.ttsProviderRaw())
    }

    private var usesCloudEndpoint: Bool {
        selectedTTSProvider == .cloud
            || selectedTTSProvider == .localEndpoint
            || selectedTTSProvider == .mainModel
    }

    private var resolvedMainCloudEndpoint: OpenAIEndpointResolver.ResolvedEndpoint {
        let selectedModelID = UserDefaults.standard.string(forKey: "selectedVoiceResponseModel")
            ?? UserDefaults.standard.string(forKey: "selectedClaudeModel")
            ?? KlickModelCatalog.defaultVoiceResponseModelID
        return OpenAIEndpointResolver.resolve(modelID: selectedModelID)
    }

    private var isMainModelCloudEndpoint: Bool {
        !CompanionManager.isMainModelLocal()
    }

    private var cloudBaseURLString: String {
        if selectedTTSProvider == .localEndpoint {
            return AppBundleConfiguration.localEndpointTTSBaseURL() ?? "http://127.0.0.1:11434/v1"
        }
        if selectedTTSProvider == .mainModel {
            if isMainModelCloudEndpoint {
                return resolvedMainCloudEndpoint.baseURL.absoluteString
            }
            return AppBundleConfiguration.localEndpointTTSBaseURL() ?? "http://127.0.0.1:11434/v1"
        }
        return (selectedTTSProvider == .cloud ? AppBundleConfiguration.cloudTTSBaseURL() : nil)
            ?? resolvedMainCloudEndpoint.baseURL.absoluteString
    }

    private var cloudModelID: String {
        if selectedTTSProvider == .localEndpoint {
            return AppBundleConfiguration.localEndpointTTSModelID() ?? "tts-1"
        }
        if selectedTTSProvider == .mainModel {
            if isMainModelCloudEndpoint {
                return resolvedMainCloudEndpoint.modelID
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return AppBundleConfiguration.localEndpointTTSModelID() ?? "tts-1"
        }
        if selectedTTSProvider == .cloud {
            return (AppBundleConfiguration.cloudTTSModelID() ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return resolvedMainCloudEndpoint.modelID
    }

    private var cloudAPIKey: String? {
        if selectedTTSProvider == .localEndpoint {
            return AppBundleConfiguration.localEndpointTTSAPIKey()
        }
        if selectedTTSProvider == .mainModel {
            if isMainModelCloudEndpoint {
                return AppBundleConfiguration.openAIAPIKey()
            }
            return AppBundleConfiguration.localEndpointTTSAPIKey()
        }
        return (selectedTTSProvider == .cloud ? AppBundleConfiguration.cloudTTSAPIKey() : nil)
            ?? AppBundleConfiguration.openAIAPIKey()
    }

    private var cloudAPIKeyForRequest: String? {
        usesCloudEndpoint ? cloudAPIKey : nil
    }

    var baseURLString: String {
        usesCloudEndpoint ? cloudBaseURLString : AppBundleConfiguration.localAudioBaseURL()
    }

    var modelID: String {
        usesCloudEndpoint ? cloudModelID : AppBundleConfiguration.localAudioTTSModelID()
    }

    var optionalVoice: String? {
        if selectedTTSProvider == .cloud {
            guard let trimmed = AppBundleConfiguration.cloudTTSVoice()?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }
        if selectedTTSProvider == .localEndpoint {
            guard let trimmed = AppBundleConfiguration.localEndpointTTSVoice()?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }
        if selectedTTSProvider == .mainModel && isMainModelCloudEndpoint {
            return nil
        }
        return usesCloudEndpoint ? nil : AppBundleConfiguration.localAudioTTSVoice()
    }

    var voiceID: String {
        let voice = optionalVoice ?? ""
        return voice.isEmpty ? modelID : "\(modelID)|\(voice)"
    }

    var isPlaying: Bool {
        if let activeAudioPlayer, activeAudioPlayer.isPlaying {
            return true
        }
        if isPlaybackActive {
            return true
        }
        if let playerNode, playerNode.engine != nil, playerNode.isPlaying {
            return true
        }
        if KlickWakeWordManager.shared?.isWakePlaybackActive == true {
            return true
        }
        return false
    }

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 180
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)
        self.playerDelegate.owner = self
    }

    func updateConfiguration(apiKey: String?, voiceID: String) {
        // Local mlx-audio reads live settings from AppBundleConfiguration and needs no API key.
    }

    func warmUpConnection() {
        // Intentionally a no-op: never eagerly hit the local server or load models at startup.
    }

    func stopPlayback() {
        playbackGeneration &+= 1
        activeStreamingSession?.cancel()
        activeStreamingSession = nil
        activeRequestTask?.cancel()
        activeRequestTask = nil

        if let activeAudioPlayer {
            activeAudioPlayer.delegate = nil
            if activeAudioPlayer.isPlaying {
                activeAudioPlayer.stop()
            }
        }
        activeAudioPlayer = nil
        activePlayerID = nil
        isPlaybackActive = false

        if let continuation = playbackContinuation {
            playbackContinuation = nil
            continuation.resume(throwing: CancellationError())
        }

        if let playerNode {
            TTSStreamingPlaybackEngine.stopPlayerIfAttached(playerNode)
        }
        playerNode = nil
        audioEngine?.stop()
        audioEngine = nil
    }

    func speakText(
        _ text: String,
        waitUntilFinished: Bool = true,
        onPlaybackStarted: (() -> Void)? = nil
    ) async throws {
        _ = try await speakTextWithDiagnostics(
            text,
            waitUntilFinished: waitUntilFinished,
            onPlaybackStarted: onPlaybackStarted
        )
    }

    @discardableResult
    func speakTextWithDiagnostics(
        _ text: String,
        waitUntilFinished: Bool = true,
        onPlaybackStarted: (() -> Void)? = nil
    ) async throws -> (endpointURL: URL, modelID: String, statusCode: Int) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            let fallbackURL = LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString)
                .map(LocalMLXAudioEndpoint.speechURL(baseURL:))
                ?? URL(string: "http://127.0.0.1:8010/v1/audio/speech")!
            return (fallbackURL, modelID, 200)
        }

        stopPlayback()
        let generation = playbackGeneration
        let resolvedModelID = modelID
        let resolvedVoice = optionalVoice
        let resolvedVoiceLanguage = selectedTTSProvider == .cloud ? AppBundleConfiguration.cloudTTSLanguage() : nil
        let resolvedBaseURL = baseURLString
        let resolvedAPIKey = cloudAPIKeyForRequest
        let resolvedUsesCloud = usesCloudEndpoint
        let resolvedPreferredLanguageCode = Self.responseLanguageCode

        if selectedTTSProvider == .mainModel && !KlickModelCatalog.isSpeechModelID(resolvedModelID) {
            throw LocalMLXAudioTTSError(
                code: -1,
                message: "This model has no speech (TTS). Pick a speech model as the Main model, or choose the Mac voice."
            )
        }

        if (selectedTTSProvider == .mainModel || selectedTTSProvider == .cloud) && resolvedUsesCloud && resolvedModelID.isEmpty {
            throw LocalMLXAudioTTSError(
                code: -1,
                message: "No speech model set. Pick a speech model in Settings -> Models -> Cloud TTS endpoint."
            )
        }

        let fetchTask = Task<(Data, Int, URL), Error> { [session] in
            try await Self.requestCloudOrLocalSpeechWAV(
                text: trimmedText,
                baseURLString: resolvedBaseURL,
                modelID: resolvedModelID,
                configuredVoice: resolvedVoice,
                configuredVoiceLanguageCode: resolvedVoiceLanguage,
                session: session,
                apiKey: resolvedAPIKey,
                usesCloud: resolvedUsesCloud,
                preferredLanguageCode: resolvedPreferredLanguageCode,
                voiceLock: nil
            )
        }
        activeRequestTask = fetchTask

        let wavData: Data
        let statusCode: Int
        let endpointURL: URL
        do {
            (wavData, statusCode, endpointURL) = try await withTaskCancellationHandler {
                try await fetchTask.value
            } onCancel: {
                fetchTask.cancel()
            }
        } catch {
            if activeRequestTask != nil, playbackGeneration == generation {
                activeRequestTask = nil
            }
            if Task.isCancelled || Self.isCancellationError(error) {
                throw CancellationError()
            }
            throw error
        }

        guard playbackGeneration == generation, !Task.isCancelled else {
            throw CancellationError()
        }
        activeRequestTask = nil

        try await playVoiceSampleData(
            wavData,
            waitUntilFinished: waitUntilFinished,
            onPlaybackStarted: onPlaybackStarted
        )

        return (endpointURL, resolvedModelID, statusCode)
    }

    // MARK: - Saved voice sample

    /// Plays the WAV sample saved for this model + voice. No server, no model load.
    @discardableResult
    func playSavedVoiceSample(_ sample: TTSVoiceSample) async throws -> Double {
        try await playVoiceSampleData(sample.data)
    }

    /// Synthesises the fixed sample sentence once and stores it next to the app.
    /// The caller makes sure the server is up; afterwards every replay is local playback.
    func createVoiceSample() async throws -> TTSVoiceSample {
        let resolvedBaseURL = baseURLString
        let resolvedModelID = modelID
        let resolvedVoice = optionalVoice
        let resolvedAPIKey = cloudAPIKeyForRequest
        let resolvedUsesCloud = usesCloudEndpoint
        let resolvedPreferredLanguageCode = Self.responseLanguageCode
        let (wavData, _, _) = try await Self.requestCloudOrLocalSpeechWAV(
            text: TTSVoiceSampleStore.sentence,
            baseURLString: resolvedBaseURL,
            modelID: resolvedModelID,
            configuredVoice: resolvedVoice,
            configuredVoiceLanguageCode: selectedTTSProvider == .cloud ? AppBundleConfiguration.cloudTTSLanguage() : nil,
            session: session,
            apiKey: resolvedAPIKey,
            usesCloud: resolvedUsesCloud,
            preferredLanguageCode: resolvedPreferredLanguageCode,
            voiceLock: nil
        )
        let savedURL = TTSVoiceSampleStore.save(wavData, modelID: resolvedModelID, voice: resolvedVoice)
        try await playVoiceSampleData(wavData)
        return TTSVoiceSample(
            fileURL: savedURL ?? TTSVoiceSampleStore.fileURL(modelID: resolvedModelID, voice: resolvedVoice),
            data: wavData,
            recordedAt: Date(),
            seconds: TTSVoiceSampleStore.wavDurationSeconds(wavData)
        )
    }

    /// Plays WAV bytes and returns the length in seconds.
    /// One playback path for synthesised answers and for the saved voice sample.
    @discardableResult
    func playVoiceSampleData(
        _ wavData: Data,
        waitUntilFinished: Bool = true,
        onPlaybackStarted: (() -> Void)? = nil
    ) async throws -> Double {
        stopPlayback()
        let generation = playbackGeneration

        if let wakeManager = KlickWakeWordManager.shared, wakeManager.isWakePlaybackAvailable {
            isPlaybackActive = true
            defer {
                if self.playbackGeneration == generation {
                    self.isPlaybackActive = false
                }
            }
            do {
                let seconds = try await wakeManager.playWAVData(
                    wavData,
                    volume: Float(AppBundleConfiguration.voicePlaybackVolume()),
                    waitUntilFinished: waitUntilFinished,
                    onPlaybackStarted: onPlaybackStarted
                )
                return seconds
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                isPlaybackActive = false
                // fall through to the AVAudioPlayer path
            }
        }

        let player: AVAudioPlayer
        do {
            player = try AVAudioPlayer(data: wavData)
        } catch {
            throw LocalMLXAudioTTSError(
                code: -106,
                message: "TTS returned audio that could not be played: \(error.localizedDescription)"
            )
        }

        player.delegate = playerDelegate
        player.volume = Float(AppBundleConfiguration.voicePlaybackVolume())
        _ = player.prepareToPlay()
        guard player.play() else {
            throw LocalMLXAudioTTSError(
                code: -107,
                message: "AVAudioPlayer could not start playback for local mlx-audio WAV."
            )
        }

        let seconds = player.duration
        activeAudioPlayer = player
        activePlayerID = ObjectIdentifier(player)
        isPlaybackActive = true
        onPlaybackStarted?()

        if !waitUntilFinished {
            return seconds
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard self.playbackGeneration == generation,
                      !Task.isCancelled,
                      self.activePlayerID == ObjectIdentifier(player) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.playbackContinuation = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.playbackGeneration == generation else { return }
                self.stopPlayback()
            }
        }

        return seconds
    }

    fileprivate func handleAudioPlayerDidFinish(
        playerID: ObjectIdentifier,
        successfully: Bool,
        decodeError: Error?
    ) {
        guard activePlayerID == playerID else { return }
        activeAudioPlayer?.delegate = nil
        activeAudioPlayer = nil
        activePlayerID = nil
        isPlaybackActive = false

        guard let continuation = playbackContinuation else { return }
        playbackContinuation = nil

        if let decodeError {
            continuation.resume(throwing: LocalMLXAudioTTSError(
                code: -108,
                message: "WAV playback decode error: \(decodeError.localizedDescription)"
            ))
        } else if !successfully {
            continuation.resume(throwing: LocalMLXAudioTTSError(
                code: -109,
                message: "WAV playback did not finish cleanly."
            ))
        } else {
            continuation.resume()
        }
    }

    // MARK: - KlickTTSClient streaming conformance

    func beginStreamingResponse(onPlaybackStarted: @escaping @MainActor () -> Void) -> StreamingTTSSession {
        stopPlayback()
        let voiceLock = ResponseVoiceLock()
        let pinnedLanguage = Self.responseLanguageCode
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        guard let streamFormat = TTSStreamingPlaybackEngine.makeStreamFormat(sampleRate: Self.streamSampleRate) else {
            return StreamingTTSSession(
                fetchSamples: { [weak self] text in
                    guard let self else { throw CancellationError() }
                    return try await self.fetchSentenceSamples(
                        text,
                        preferredLanguageCode: pinnedLanguage,
                        voiceLock: voiceLock
                    )
                },
                playerNode: nil,
                format: nil,
                sampleRate: Self.streamSampleRate,
                onPlaybackStarted: onPlaybackStarted
            )
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: streamFormat)
        do {
            try engine.start()
        } catch {
            return StreamingTTSSession(
                fetchSamples: { [weak self] text in
                    guard let self else { throw CancellationError() }
                    return try await self.fetchSentenceSamples(
                        text,
                        preferredLanguageCode: pinnedLanguage,
                        voiceLock: voiceLock
                    )
                },
                playerNode: nil,
                format: nil,
                sampleRate: Self.streamSampleRate,
                onPlaybackStarted: onPlaybackStarted
            )
        }
        self.audioEngine = engine
        self.playerNode = player
        let streaming = StreamingTTSSession(
            fetchSamples: { [weak self] text in
                guard let self else { throw CancellationError() }
                return try await self.fetchSentenceSamples(
                    text,
                    preferredLanguageCode: pinnedLanguage,
                    voiceLock: voiceLock
                )
            },
            playerNode: player,
            format: streamFormat,
            sampleRate: Self.streamSampleRate,
            onPlaybackStarted: onPlaybackStarted
        )
        self.activeStreamingSession = streaming
        return streaming
    }

    func fetchSentenceSamples(_ text: String) async throws -> [Int16] {
        try await fetchSentenceSamples(
            text,
            preferredLanguageCode: Self.responseLanguageCode,
            voiceLock: nil
        )
    }

    private func fetchSentenceSamples(
        _ text: String,
        preferredLanguageCode: String?,
        voiceLock: ResponseVoiceLock?
    ) async throws -> [Int16] {
        let resolvedBaseURL = baseURLString
        let resolvedModelID = modelID
        let resolvedVoice = optionalVoice
        let resolvedAPIKey = cloudAPIKeyForRequest
        let resolvedUsesCloud = usesCloudEndpoint
        let (wavData, _, _) = try await Self.requestCloudOrLocalSpeechWAV(
            text: text,
            baseURLString: resolvedBaseURL,
            modelID: resolvedModelID,
            configuredVoice: resolvedVoice,
            configuredVoiceLanguageCode: selectedTTSProvider == .cloud ? AppBundleConfiguration.cloudTTSLanguage() : nil,
            session: session,
            apiKey: resolvedAPIKey,
            usesCloud: resolvedUsesCloud,
            preferredLanguageCode: preferredLanguageCode,
            voiceLock: voiceLock
        )
        return try Self.decodeWAVToPCM16Samples(wavData, targetSampleRate: Self.streamSampleRate)
    }

    // MARK: - HTTP & WAV helpers

    nonisolated static func resolvedPiperExecutableURL(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        allowDevelopmentOverrides: Bool = AppBundleConfiguration.defaultAllowDevelopmentOverrides
    ) -> URL? {
        var bundleCandidates: [URL] = []
        if let runtime = bundle.url(forResource: "PiperRuntime", withExtension: nil) {
            bundleCandidates.append(runtime.appendingPathComponent("bin/piper", isDirectory: false))
            bundleCandidates.append(runtime.appendingPathComponent("piper", isDirectory: false))
        }
        if let resourceURL = bundle.resourceURL {
            bundleCandidates.append(resourceURL.appendingPathComponent("PiperRuntime/bin/piper", isDirectory: false))
            bundleCandidates.append(resourceURL.appendingPathComponent("PiperRuntime/piper", isDirectory: false))
            bundleCandidates.append(resourceURL.appendingPathComponent("LocalAudioRuntime/bin/piper", isDirectory: false))
        }
        if let direct = bundle.url(forResource: "piper", withExtension: nil) {
            bundleCandidates.append(direct)
        }

        for candidate in bundleCandidates {
            if let validated = AppBundleConfiguration.validatedBundledFileURL(
                at: candidate,
                in: bundle,
                requireExecutable: true,
                fileManager: fileManager
            ) {
                return validated
            }
        }

        #if DEBUG
        if allowDevelopmentOverrides {
            let home = fileManager.homeDirectoryForCurrentUser
            let devCandidates = [
                home.appendingPathComponent("piper/.venv/bin/piper").path,
                "/opt/homebrew/bin/piper",
                "/usr/local/bin/piper"
            ]
            if let found = devCandidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) {
                return URL(fileURLWithPath: found, isDirectory: false)
            }
        }
        #endif

        return nil
    }

    /// Synthesises `text` with the locally installed Piper and returns WAV data, or nil when Piper or a
    /// voice is not installed (the caller then keeps the mlx-audio path).
    nonisolated private static func resolvePiperVoiceName(
        for text: String,
        preferredLanguageCode: String?,
        configuredVoice: String?,
        voicesDir: URL,
        fileManager: FileManager
    ) -> String {
        let precomposed = text.precomposedStringWithCanonicalMapping
        let scriptLanguage: String?
        if precomposed.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil {
            if precomposed.range(
                of: "[\u{0456}\u{0457}\u{0454}\u{0491}\u{0406}\u{0407}\u{0404}\u{0490}]",
                options: .regularExpression
            ) != nil {
                scriptLanguage = "uk"
            } else {
                scriptLanguage = "ru"
            }
        } else if precomposed.range(of: "[äöüÄÖÜß\u{1E9E}]", options: .regularExpression) != nil {
            scriptLanguage = "de"
        } else {
            scriptLanguage = nil
        }

        let language = preferredLanguageCode.flatMap(normalizeSupportedLanguageCode)
            ?? detectSupportedLanguageCode(for: text)
            ?? scriptLanguage

        func existingPiperStem(for candidate: String?) -> String? {
            guard let candidate else { return nil }
            var stem = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if stem.lowercased().hasSuffix(".onnx") {
                stem = String(stem.dropLast(5))
            }
            guard !stem.isEmpty,
                  stem != ".",
                  stem != "..",
                  !stem.contains("/"),
                  !stem.contains("\\") else {
                return nil
            }
            let path = voicesDir.appendingPathComponent("\(stem).onnx", isDirectory: false).path
            return fileManager.fileExists(atPath: path) ? stem : nil
        }

        // 1. Explicit/pinned voice when it names an existing Piper .onnx file.
        if let explicitStem = existingPiperStem(for: configuredVoice) {
            return explicitStem
        }
        if let language,
           let pinnedStem = existingPiperStem(for: AppBundleConfiguration.cloudTTSVoice(forLanguageCode: language)) {
            return pinnedStem
        }

        // 2. Language-matched Piper voice from ~/piper/voices.
        if let language {
            let prefixOrder = language == "uk" ? ["uk", "ru"] : [language]
            let preferredNames: [String: String] = [
                "de": "de_DE-thorsten-high",
                "ru": "ru_RU-irina-medium"
            ]
            let fileURLs = (try? fileManager.contentsOfDirectory(
                at: voicesDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            let rawStems: [String] = fileURLs.compactMap { url in
                guard url.pathExtension.lowercased() == "onnx" else { return nil }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
                guard values?.isRegularFile != false else { return nil }
                return url.deletingPathExtension().lastPathComponent
            }
            let sortedStems = normalizedSortedVoices(rawStems)
            for langCode in prefixOrder {
                if let knownName = preferredNames[langCode],
                   existingPiperStem(for: knownName) != nil {
                    return knownName
                }
                let prefix = "\(langCode)_"
                if let matched = sortedStems.first(where: { $0.lowercased().hasPrefix(prefix) }) {
                    return matched
                }
            }
        }

        // 3. Legacy script-based defaults.
        if precomposed.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil {
            return "ru_RU-irina-medium"
        }
        return "de_DE-thorsten-high"
    }

    nonisolated private static func requestSpeechWAVWithPiper(
        text: String,
        preferredLanguageCode: String? = nil,
        configuredVoice: String? = nil
    ) async throws -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        guard let piperURL = resolvedPiperExecutableURL(fileManager: fileManager) else {
            return nil
        }

        let voicesDir = home.appendingPathComponent("piper/voices", isDirectory: true)
        let voiceName = resolvePiperVoiceName(
            for: trimmed,
            preferredLanguageCode: preferredLanguageCode,
            configuredVoice: configuredVoice,
            voicesDir: voicesDir,
            fileManager: fileManager
        )
        let voicePath = voicesDir.appendingPathComponent("\(voiceName).onnx", isDirectory: false).path
        guard fileManager.fileExists(atPath: voicePath) else {
            logTTSEvent(event: "voice.piper.voice_missing", endpointURL: piperURL, modelID: voiceName, statusCode: 0, errorMessage: voicePath)
            return nil
        }

        let startedAt = Date()
        let wav: Data? = await Task.detached(priority: .userInitiated) {
            let detachedFileManager = FileManager.default
            let outURL = detachedFileManager.temporaryDirectory
                .appendingPathComponent("piper-\(UUID().uuidString).wav", isDirectory: false)
            defer { try? detachedFileManager.removeItem(at: outURL) }

            let process = Process()
            process.executableURL = piperURL
            process.environment = CodexProcessManager.filteredBaseEnvironment()
            process.arguments = ["--model", voicePath, "--output_file", outURL.path]
            let stdinPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardError = stderrPipe
            do {
                try process.run()
            } catch {
                return nil
            }
            if let payload = trimmed.data(using: .utf8) {
                stdinPipe.fileHandleForWriting.write(payload)
            }
            try? stdinPipe.fileHandleForWriting.close()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return try? Data(contentsOf: outURL)
        }.value

        guard let wav, !wav.isEmpty else {
            logTTSEvent(event: "voice.piper.tts_failed", endpointURL: piperURL, modelID: voiceName, statusCode: 0, errorMessage: "piper produced no audio")
            return nil
        }
        let durationMs = Int(Date().timeIntervalSince(startedAt) * 1000)
        print("[LocalMLXAudio TTS] Piper model=\(voiceName) bytes=\(wav.count) durationMs=\(durationMs)")
        logTTSEvent(
            event: "voice.piper.tts_response",
            endpointURL: piperURL,
            modelID: voiceName,
            statusCode: 200,
            errorMessage: nil
        )
        return wav
    }

    nonisolated static func cachedCloudTTSVoices(
        baseURLString: String,
        modelID: String
    ) -> [String]? {
        guard let key = normalizedCatalogKey(baseURLString: baseURLString, modelID: modelID),
              let cached = speechModelCatalogCache.value(forKey: key),
              !cached.voices.isEmpty else {
            return nil
        }
        return cached.voices
    }

    nonisolated static func discoverCloudTTSVoices(
        baseURLString: String,
        modelID: String,
        apiKey: String?,
        forceRefresh: Bool = false
    ) async -> CloudTTSVoiceCatalogResult {
        let outcome = await discoverSpeechModelCatalog(
            baseURLString: baseURLString,
            modelID: modelID,
            session: catalogDiscoverySession,
            apiKey: apiKey,
            forceRefresh: forceRefresh
        )
        return CloudTTSVoiceCatalogResult(
            voices: outcome.entry.voices,
            reachedEndpoint: outcome.reachedEndpoint
        )
    }

    nonisolated private static func catalogCacheKey(baseURL: URL, modelID: String) -> String {
        "\(baseURL.absoluteString.lowercased())|\(modelID.lowercased())"
    }

    nonisolated private static func normalizedCatalogKey(
        baseURLString: String,
        modelID: String
    ) -> String? {
        guard let baseURL = LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) else {
            return nil
        }
        let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModelID.isEmpty else {
            return nil
        }
        return catalogCacheKey(baseURL: baseURL, modelID: trimmedModelID)
    }

    nonisolated private static func fetchSpeechCatalog(
        from url: URL,
        modelID: String,
        session: URLSession,
        apiKey: String?
    ) async -> SpeechCatalogFetchAttempt {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let trimmedAPIKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedAPIKey.isEmpty {
            request.setValue("Bearer \(trimmedAPIKey)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return .transportError
            }
            guard (200...299).contains(httpResponse.statusCode) else {
                return .httpError(httpResponse.statusCode)
            }
            let parsed = parseSpeechModelCatalogEntry(from: data, modelID: modelID)
            return .success(parsed)
        } catch {
            if Task.isCancelled || isCancellationError(error) {
                return .cancelled
            }
            return .transportError
        }
    }

    nonisolated private static func discoverSpeechModelCatalog(
        baseURLString: String,
        modelID: String,
        session: URLSession,
        apiKey: String?,
        forceRefresh: Bool = false
    ) async -> (entry: SpeechModelCatalogEntry, reachedEndpoint: Bool) {
        guard let baseURL = LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) else {
            return (.empty, false)
        }
        let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModelID.isEmpty else {
            return (.empty, false)
        }

        let cacheKey = catalogCacheKey(baseURL: baseURL, modelID: trimmedModelID)
        if forceRefresh {
            speechModelCatalogCache.removeValue(forKey: cacheKey)
            languageVoiceSelectionCache.removeValues(withKeyPrefix: "\(cacheKey)|")
        } else if let cached = speechModelCatalogCache.value(forKey: cacheKey) {
            return (cached, true)
        }

        let speechModelsURL = LocalMLXAudioEndpoint.speechModelsURL(baseURL: baseURL)
        let primaryAttempt = await fetchSpeechCatalog(
            from: speechModelsURL,
            modelID: trimmedModelID,
            session: session,
            apiKey: apiKey
        )

        switch primaryAttempt {
        case .cancelled:
            return (.empty, false)
        case .transportError:
            return (.empty, false)
        case .success(let parsed) where !parsed.voices.isEmpty || !parsed.responseFormats.isEmpty:
            speechModelCatalogCache.setValue(parsed, forKey: cacheKey)
            return (parsed, true)
        case .success:
            let fallbackAttempt = await fetchSpeechCatalog(
                from: LocalMLXAudioEndpoint.modelsURL(baseURL: baseURL),
                modelID: trimmedModelID,
                session: session,
                apiKey: apiKey
            )
            switch fallbackAttempt {
            case .cancelled:
                return (.empty, false)
            case .success(let fallbackParsed) where !fallbackParsed.voices.isEmpty || !fallbackParsed.responseFormats.isEmpty:
                speechModelCatalogCache.setValue(fallbackParsed, forKey: cacheKey)
                return (fallbackParsed, true)
            default:
                speechModelCatalogCache.setValue(.empty, forKey: cacheKey)
                return (.empty, true)
            }
        case .httpError(let statusCode):
            if statusCode == 401 || statusCode == 403 {
                return (.empty, false)
            }
            let fallbackAttempt = await fetchSpeechCatalog(
                from: LocalMLXAudioEndpoint.modelsURL(baseURL: baseURL),
                modelID: trimmedModelID,
                session: session,
                apiKey: apiKey
            )
            switch fallbackAttempt {
            case .success(let fallbackParsed):
                speechModelCatalogCache.setValue(fallbackParsed, forKey: cacheKey)
                return (fallbackParsed, true)
            default:
                return (.empty, false)
            }
        }
    }

    nonisolated private static func extractStringValues(from raw: Any?) -> [String] {
        if let array = raw as? [Any] {
            return array.compactMap { item in
                if let str = item as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                }
                if let dict = item as? [String: Any] {
                    let candidate = (dict["id"] as? String) ?? (dict["name"] as? String)
                    if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !trimmed.isEmpty {
                        return trimmed
                    }
                }
                return nil
            }
        }
        if let dict = raw as? [String: Any] {
            return extractStringValues(from: dict["values"])
        }
        return []
    }

    nonisolated private static func normalizedSortedVoices(_ rawVoices: [String]) -> [String] {
        var seen = Set<String>()
        var unique: [String] = []
        for raw in rawVoices {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                unique.append(trimmed)
            }
        }
        return unique.sorted { lhs, rhs in
            let comparison = lhs.localizedCaseInsensitiveCompare(rhs)
            if comparison != .orderedSame {
                return comparison == .orderedAscending
            }
            return lhs < rhs
        }
    }

    nonisolated private static func parseSpeechModelCatalogEntry(
        from data: Data,
        modelID: String
    ) -> SpeechModelCatalogEntry {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return .empty
        }

        let models: [[String: Any]]
        if let dict = json as? [String: Any], let dataArray = dict["data"] as? [[String: Any]] {
            models = dataArray
        } else if let dict = json as? [String: Any], let modelsArray = dict["models"] as? [[String: Any]] {
            models = modelsArray
        } else if let array = json as? [[String: Any]] {
            models = array
        } else {
            return .empty
        }

        let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let modelEntry = models.first(where: { ($0["id"] as? String) == trimmedModelID })
            ?? models.first(where: { item in
                guard let id = item["id"] as? String else { return false }
                return id.caseInsensitiveCompare(trimmedModelID) == .orderedSame
            }) else {
            return .empty
        }

        var parameterContainers: [[String: Any]] = []
        if let modalities = modelEntry["output_modalities"] as? [[String: Any]] {
            for modality in modalities {
                if let supportedParameters = modality["supported_parameters"] as? [String: Any] {
                    parameterContainers.append(supportedParameters)
                }
            }
        }
        if let supportedParameters = modelEntry["supported_parameters"] as? [String: Any] {
            parameterContainers.append(supportedParameters)
        }

        var responseFormats: [String] = []
        var voices: [String] = []
        for supportedParameters in parameterContainers {
            responseFormats.append(contentsOf: extractStringValues(from: supportedParameters["response_format"]))
            voices.append(contentsOf: extractStringValues(from: supportedParameters["voice"]))
            voices.append(contentsOf: extractStringValues(from: supportedParameters["voices"]))
        }
        if voices.isEmpty {
            voices.append(contentsOf: extractStringValues(from: modelEntry["voices"]))
        }

        var seenFormats = Set<String>()
        let uniqueFormats = responseFormats.filter { seenFormats.insert($0.lowercased()).inserted }
        let sortedVoices = normalizedSortedVoices(voices)
        return SpeechModelCatalogEntry(responseFormats: uniqueFormats, voices: sortedVoices)
    }

    nonisolated private static func playableResponseFormats(from discovered: [String]) -> [String] {
        let lowercased = Set(
            discovered.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        var result: [String] = []
        if lowercased.contains("wav") {
            result.append("wav")
        }
        if lowercased.contains("mp3") {
            result.append("mp3")
        }
        return result
    }

    nonisolated private static func resolveCloudSpeechParameters(
        text: String,
        baseURLString: String,
        modelID: String,
        configuredVoice: String?,
        configuredVoiceLanguageCode: String?,
        session: URLSession,
        apiKey: String?,
        preferredLanguageCode: String?,
        voiceLock: ResponseVoiceLock?
    ) async -> ResolvedCloudSpeechParameters {
        let outcome = await discoverSpeechModelCatalog(
            baseURLString: baseURLString,
            modelID: modelID,
            session: session,
            apiKey: apiKey
        )
        let catalog = outcome.entry
        let playable = playableResponseFormats(from: catalog.responseFormats)
        let responseFormats = playable.isEmpty ? ["wav", "mp3"] : playable

        let catalogKey = normalizedCatalogKey(baseURLString: baseURLString, modelID: modelID)
        let deterministicLanguageVoice = autoSelectVoice(
            for: text,
            catalogKey: catalogKey,
            availableVoices: catalog.voices,
            preferredLanguageCode: preferredLanguageCode
        )
        let automaticVoice: String?
        if let voiceLock {
            automaticVoice = voiceLock.resolve(deterministicLanguageVoice)
        } else {
            automaticVoice = deterministicLanguageVoice
        }

        let normalizedConfiguredLanguage = configuredVoiceLanguageCode.flatMap(normalizeSupportedLanguageCode)
        let answerLanguage = preferredLanguageCode.flatMap(normalizeSupportedLanguageCode)
            ?? detectSupportedLanguageCode(for: text)
            ?? normalizedConfiguredLanguage

        let trimmedConfiguredVoice = configuredVoice?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedConfiguredVoice,
           !trimmedConfiguredVoice.isEmpty,
           normalizedConfiguredLanguage == nil || normalizedConfiguredLanguage == answerLanguage {
            return ResolvedCloudSpeechParameters(
                responseFormats: responseFormats,
                voice: trimmedConfiguredVoice,
                fallbackVoice: automaticVoice,
                isExplicitVoice: true
            )
        }

        if let answerLanguage,
           let pinnedVoice = AppBundleConfiguration.cloudTTSVoice(forLanguageCode: answerLanguage),
           catalog.voices.isEmpty || catalog.voices.contains(pinnedVoice) {
            return ResolvedCloudSpeechParameters(
                responseFormats: responseFormats,
                voice: pinnedVoice,
                fallbackVoice: automaticVoice,
                isExplicitVoice: true
            )
        }

        return ResolvedCloudSpeechParameters(
            responseFormats: responseFormats,
            voice: automaticVoice,
            fallbackVoice: nil,
            isExplicitVoice: false
        )
    }

    nonisolated static func cloudTTSVoiceLanguageCode(for voice: String) -> String? {
        parseSupportedCloudTTSVoice(voice)?.languageCode
    }

    nonisolated static func cloudTTSVoices(
        _ voices: [String],
        matchingLanguageCode code: String
    ) -> [String] {
        voices.filter { cloudTTSVoiceLanguageCode(for: $0) == code }
    }

    nonisolated private static func parseSupportedCloudTTSVoice(
        _ voice: String
    ) -> ParsedCloudTTSVoice? {
        let trimmed = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 3 else {
            return nil
        }
        let lowered = trimmed.lowercased()
        for code in supportedCloudTTSLanguageCodes {
            if lowered.hasSuffix("_\(code)") || lowered.hasSuffix("-\(code)") {
                let personEndIndex = trimmed.index(trimmed.endIndex, offsetBy: -(code.count + 1))
                let person = String(trimmed[..<personEndIndex])
                guard !person.isEmpty else {
                    return nil
                }
                return ParsedCloudTTSVoice(person: person, languageCode: code)
            }
        }
        return nil
    }

    nonisolated private static func selectMultilingualVoicePerson(
        from sortedVoices: [String]
    ) -> CloudVoicePerson? {
        var variantsByPersonKey: [String: [String: String]] = [:]
        for voice in sortedVoices {
            guard let parsed = parseSupportedCloudTTSVoice(voice) else {
                continue
            }
            let personKey = parsed.person.lowercased()
            if variantsByPersonKey[personKey]?[parsed.languageCode] == nil {
                variantsByPersonKey[personKey, default: [:]][parsed.languageCode] = voice
            }
        }

        let qualifyingEntries = variantsByPersonKey.compactMap { personKey, variants -> (personKey: String, variants: [String: String])? in
            guard variants.count >= minimumMultilingualVoiceVariantCount else {
                return nil
            }
            return (personKey: personKey, variants: variants)
        }.sorted { lhs, rhs in
            if lhs.variants.count != rhs.variants.count {
                return lhs.variants.count > rhs.variants.count
            }
            let comparison = lhs.personKey.localizedCaseInsensitiveCompare(rhs.personKey)
            if comparison != .orderedSame {
                return comparison == .orderedAscending
            }
            return lhs.personKey < rhs.personKey
        }

        guard let selected = qualifyingEntries.first,
              let defaultVoice = selected.variants["de"]
                ?? normalizedSortedVoices(Array(selected.variants.values)).first else {
            return nil
        }

        return CloudVoicePerson(variants: selected.variants, defaultVoice: defaultVoice)
    }

    nonisolated private static func normalizeSupportedLanguageCode(_ rawCode: String) -> String? {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed != "und" else {
            return nil
        }
        let baseCode: String
        if let separatorIndex = trimmed.firstIndex(where: { $0 == "-" || $0 == "_" }) {
            let prefix = String(trimmed[..<separatorIndex])
            baseCode = prefix.isEmpty ? trimmed : prefix
        } else {
            baseCode = trimmed
        }
        return supportedCloudTTSLanguageCodes.contains(baseCode) ? baseCode : nil
    }

    nonisolated static func detectSupportedLanguageCode(for text: String) -> String? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmedText)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
            .sorted { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value > rhs.value
                }
                return lhs.key.rawValue < rhs.key.rawValue
            }
        for (language, probability) in hypotheses where probability > 0 && language != .undetermined {
            if let normalizedCode = normalizeSupportedLanguageCode(language.rawValue) {
                return normalizedCode
            }
        }
        if let dominantLanguage = NLLanguageRecognizer.dominantLanguage(for: trimmedText),
           dominantLanguage != .undetermined,
           let normalizedCode = normalizeSupportedLanguageCode(dominantLanguage.rawValue) {
            return normalizedCode
        }
        let precomposed = trimmedText.precomposedStringWithCanonicalMapping
        if precomposed.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil {
            // Ukrainian-specific Cyrillic letters: і, ї, є, ґ (lowercase & uppercase).
            if precomposed.range(
                of: "[\u{0456}\u{0457}\u{0454}\u{0491}\u{0406}\u{0407}\u{0404}\u{0490}]",
                options: .regularExpression
            ) != nil {
                return "uk"
            }
            return "ru"
        }
        if precomposed.range(of: "[äöüÄÖÜß\u{1E9E}]", options: .regularExpression) != nil {
            return "de"
        }
        return nil
    }

    nonisolated private static func autoSelectVoice(
        for text: String,
        catalogKey: String?,
        availableVoices: [String],
        preferredLanguageCode: String? = nil
    ) -> String? {
        let sortedVoices = normalizedSortedVoices(availableVoices)
        guard let fixedFallbackVoice = sortedVoices.first else {
            return nil
        }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPreferredLanguageCode = preferredLanguageCode?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyPreferredLanguageCode = (trimmedPreferredLanguageCode?.isEmpty == false)
            ? trimmedPreferredLanguageCode
            : nil

        if let voicePerson = selectMultilingualVoicePerson(from: sortedVoices) {
            let language: String?
            if let nonEmptyPreferredLanguageCode {
                language = normalizeSupportedLanguageCode(nonEmptyPreferredLanguageCode)
            } else {
                language = detectSupportedLanguageCode(for: trimmedText)
            }
            return voicePerson.voice(forLanguageCode: language)
        }

        let rawCode: String
        if let nonEmptyPreferredLanguageCode {
            rawCode = nonEmptyPreferredLanguageCode.lowercased()
        } else {
            guard !trimmedText.isEmpty,
                  let dominantLanguage = NLLanguageRecognizer.dominantLanguage(for: trimmedText),
                  dominantLanguage != .undetermined else {
                return fixedFallbackVoice
            }
            rawCode = dominantLanguage.rawValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }
        guard !rawCode.isEmpty, rawCode != "und" else {
            return fixedFallbackVoice
        }

        let langCacheKey = catalogKey.map { "\($0)|\(rawCode)" }
        if let langCacheKey,
           let cachedVoice = languageVoiceSelectionCache.value(forKey: langCacheKey),
           sortedVoices.contains(cachedVoice) {
            return cachedVoice
        }

        var languageCodes: [String]
        let baseCode: String
        if let separatorIndex = rawCode.firstIndex(where: { $0 == "-" || $0 == "_" }) {
            let prefix = String(rawCode[..<separatorIndex])
            baseCode = prefix.isEmpty ? rawCode : prefix
            languageCodes = prefix.isEmpty ? [rawCode] : [rawCode, prefix]
        } else {
            baseCode = rawCode
            languageCodes = [rawCode]
        }
        if baseCode == "uk" && !languageCodes.contains("ru") {
            languageCodes.append("ru")
        }

        for code in languageCodes {
            let underscoreSuffix = "_\(code)"
            let hyphenSuffix = "-\(code)"
            if let matched = sortedVoices.first(where: { voice in
                let lowered = voice.lowercased()
                return lowered.hasSuffix(underscoreSuffix) || lowered.hasSuffix(hyphenSuffix)
            }) {
                if let langCacheKey {
                    languageVoiceSelectionCache.setValue(matched, forKey: langCacheKey)
                }
                return matched
            }
        }

        if let langCacheKey {
            languageVoiceSelectionCache.setValue(fixedFallbackVoice, forKey: langCacheKey)
        }
        return fixedFallbackVoice
    }

    nonisolated private static func isVoiceRejectionError(_ error: Error) -> Bool {
        guard let ttsError = error as? LocalMLXAudioTTSError else {
            return false
        }
        let loweredMessage = ttsError.message.lowercased()
        if loweredMessage.contains("voice") {
            return (400...499).contains(ttsError.code)
                || ttsError.code == LocalMLXAudioTTSError.httpFailureCode
        }
        return (400...499).contains(ttsError.code)
            && ttsError.code != 401
            && ttsError.code != 403
            && ttsError.code != 429
    }

    nonisolated private static func requestCloudOrLocalSpeechWAV(
        text: String,
        baseURLString: String,
        modelID: String,
        configuredVoice: String?,
        configuredVoiceLanguageCode: String? = nil,
        session: URLSession,
        apiKey: String?,
        usesCloud: Bool,
        preferredLanguageCode: String?,
        voiceLock: ResponseVoiceLock? = nil
    ) async throws -> (Data, Int, URL) {
        guard usesCloud else {
            return try await requestSpeechWAV(
                text: text,
                baseURLString: baseURLString,
                modelID: modelID,
                voice: configuredVoice,
                session: session,
                apiKey: apiKey,
                usesPiper: true,
                responseFormats: ["wav"],
                preferredLanguageCode: preferredLanguageCode
            )
        }

        let params = await resolveCloudSpeechParameters(
            text: text,
            baseURLString: baseURLString,
            modelID: modelID,
            configuredVoice: configuredVoice,
            configuredVoiceLanguageCode: configuredVoiceLanguageCode,
            session: session,
            apiKey: apiKey,
            preferredLanguageCode: preferredLanguageCode,
            voiceLock: voiceLock
        )

        do {
            return try await requestSpeechWAV(
                text: text,
                baseURLString: baseURLString,
                modelID: modelID,
                voice: params.voice,
                session: session,
                apiKey: apiKey,
                usesPiper: false,
                responseFormats: params.responseFormats
            )
        } catch {
            guard !Task.isCancelled,
                  !isCancellationError(error),
                  params.isExplicitVoice,
                  let primaryVoice = params.voice,
                  let fallbackVoice = params.fallbackVoice,
                  fallbackVoice.caseInsensitiveCompare(primaryVoice) != .orderedSame,
                  isVoiceRejectionError(error) else {
                throw error
            }

            print("[LocalMLXAudio TTS] Voice '\(primaryVoice)' rejected (\(error.localizedDescription)); retrying once with deterministic language voice '\(fallbackVoice)'.")
            if let baseURL = LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) {
                logTTSEvent(
                    event: "voice.local_mlx_audio.tts_voice_fallback",
                    endpointURL: LocalMLXAudioEndpoint.speechURL(baseURL: baseURL),
                    modelID: modelID.trimmingCharacters(in: .whitespacesAndNewlines),
                    statusCode: (error as? LocalMLXAudioTTSError)?.code,
                    errorMessage: "voice '\(primaryVoice)' -> '\(fallbackVoice)': \(error.localizedDescription)"
                )
            }

            return try await requestSpeechWAV(
                text: text,
                baseURLString: baseURLString,
                modelID: modelID,
                voice: fallbackVoice,
                session: session,
                apiKey: apiKey,
                usesPiper: false,
                responseFormats: params.responseFormats
            )
        }
    }

    nonisolated private static func requestSpeechWAV(
        text: String,
        baseURLString: String,
        modelID: String,
        voice: String?,
        session: URLSession,
        apiKey: String? = nil,
        usesPiper: Bool = true,
        responseFormats: [String] = ["wav"],
        preferredLanguageCode: String? = nil
    ) async throws -> (Data, Int, URL) {
        // Piper renders speech locally from a ~60 MB voice model. When it is installed the
        // mlx-audio server is no longer asked for speech at all, which keeps the 0.6B Qwen3-TTS
        // model (≈1.2 GB) out of memory. Falls back to the HTTP path below when Piper is missing.
        if usesPiper, let piperWAV = try await requestSpeechWAVWithPiper(
            text: text,
            preferredLanguageCode: preferredLanguageCode,
            configuredVoice: voice
        ) {
            return (piperWAV, 200, URL(fileURLWithPath: "/piper"))
        }

        guard let baseURL = LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) else {
            throw LocalMLXAudioTTSError(
                code: -100,
                message: "Invalid local audio base URL: \(baseURLString)"
            )
        }
        let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModelID.isEmpty else {
            throw LocalMLXAudioTTSError(
                code: -101,
                message: "Local TTS model ID is empty."
            )
        }

        let endpointURL = LocalMLXAudioEndpoint.speechURL(baseURL: baseURL)
        let trimmedAPIKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let formats = responseFormats.isEmpty ? ["wav"] : responseFormats
        var lastHTTPFailure: (statusCode: Int, message: String)?

        for format in formats {
            var payload: [String: Any] = [
                "model": trimmedModelID,
                "input": text,
                "speed": 1.0,
                "response_format": format
            ]
            if let trimmedVoice = voice?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmedVoice.isEmpty {
                payload["voice"] = trimmedVoice
            }

            let requestBody = try JSONSerialization.data(withJSONObject: payload)
            let acceptHeader = format.lowercased() == "mp3" ? "audio/mpeg" : "audio/wav"
            let makeRequest: () -> URLRequest = {
                var request = URLRequest(url: endpointURL)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(acceptHeader, forHTTPHeaderField: "Accept")
                if let trimmedAPIKey, !trimmedAPIKey.isEmpty {
                    request.setValue("Bearer \(trimmedAPIKey)", forHTTPHeaderField: "Authorization")
                }
                request.httpBody = requestBody
                return request
            }

            let responsePair: (Data, URLResponse)
            do {
                responsePair = try await session.data(for: makeRequest())
            } catch {
                if Task.isCancelled || isCancellationError(error) {
                    throw CancellationError()
                }
                if let retryCode = retryableClosedConnectionErrorCode(for: error) {
                    print("[LocalMLXAudio TTS] POST \(endpointURL.absoluteString) model=\(trimmedModelID) failed with error \(retryCode) (\(error.localizedDescription)); retrying once after 1s.")
                    logTTSEvent(
                        event: "voice.local_mlx_audio.tts_retry",
                        endpointURL: endpointURL,
                        modelID: trimmedModelID,
                        statusCode: nil,
                        errorMessage: "error \(retryCode): \(error.localizedDescription)"
                    )
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled {
                        throw CancellationError()
                    }
                    do {
                        responsePair = try await session.data(for: makeRequest())
                    } catch let retryError {
                        if Task.isCancelled || isCancellationError(retryError) {
                            throw CancellationError()
                        }
                        if let secondClosedCode = retryableClosedConnectionErrorCode(for: retryError) {
                            let message = "Local mlx-audio TTS request failed (\(endpointURL.absoluteString)): the server accepted the connection but closed it without a valid HTTP answer (error \(secondClosedCode))."
                            print("[LocalMLXAudio TTS] POST \(endpointURL.absoluteString) model=\(trimmedModelID) failed: \(message)")
                            logTTSEvent(
                                event: "voice.local_mlx_audio.tts_failed",
                                endpointURL: endpointURL,
                                modelID: trimmedModelID,
                                statusCode: nil,
                                errorMessage: message
                            )
                            throw LocalMLXAudioTTSError(
                                code: LocalMLXAudioTTSError.httpFailureCode,
                                message: message
                            )
                        }
                        print("[LocalMLXAudio TTS] POST \(endpointURL.absoluteString) model=\(trimmedModelID) failed: \(retryError.localizedDescription)")
                        logTTSEvent(
                            event: "voice.local_mlx_audio.tts_failed",
                            endpointURL: endpointURL,
                            modelID: trimmedModelID,
                            statusCode: nil,
                            errorMessage: retryError.localizedDescription
                        )
                        throw LocalMLXAudioTTSError(
                            code: LocalMLXAudioTTSError.httpFailureCode,
                            message: "Local mlx-audio TTS request failed (\(endpointURL.absoluteString)): \(retryError.localizedDescription)"
                        )
                    }
                } else {
                    print("[LocalMLXAudio TTS] POST \(endpointURL.absoluteString) model=\(trimmedModelID) failed: \(error.localizedDescription)")
                    logTTSEvent(
                        event: "voice.local_mlx_audio.tts_failed",
                        endpointURL: endpointURL,
                        modelID: trimmedModelID,
                        statusCode: nil,
                        errorMessage: error.localizedDescription
                    )
                    throw LocalMLXAudioTTSError(
                        code: LocalMLXAudioTTSError.httpFailureCode,
                        message: "Local mlx-audio TTS request failed (\(endpointURL.absoluteString)): \(error.localizedDescription)"
                    )
                }
            }
            let (data, response) = responsePair

            guard let httpResponse = response as? HTTPURLResponse else {
                throw LocalMLXAudioTTSError(
                    code: -103,
                    message: "Local mlx-audio TTS returned an invalid HTTP response."
                )
            }

            let isSuccess = (200...299).contains(httpResponse.statusCode)
            let serverErrorMessage = isSuccess
                ? nil
                : LocalMLXAudioEndpoint.extractServerErrorMessage(from: data, statusCode: httpResponse.statusCode)

            print("[LocalMLXAudio TTS] POST \(endpointURL.absoluteString) model=\(trimmedModelID) format=\(format) status=\(httpResponse.statusCode) bytes=\(data.count)")
            logTTSEvent(
                event: isSuccess
                    ? "voice.local_mlx_audio.tts_response"
                    : "voice.local_mlx_audio.tts_http_error",
                endpointURL: endpointURL,
                modelID: trimmedModelID,
                statusCode: httpResponse.statusCode,
                errorMessage: serverErrorMessage
            )

            if isSuccess {
                guard !data.isEmpty else {
                    throw LocalMLXAudioTTSError(
                        code: -104,
                        message: "Local mlx-audio TTS returned empty WAV audio."
                    )
                }
                return (data, httpResponse.statusCode, endpointURL)
            }

            let errorMessage = serverErrorMessage
                ?? LocalMLXAudioEndpoint.extractServerErrorMessage(from: data, statusCode: httpResponse.statusCode)
            if httpResponse.statusCode == 400 || httpResponse.statusCode == 422 {
                lastHTTPFailure = (httpResponse.statusCode, errorMessage)
                continue
            }

            throw LocalMLXAudioTTSError(
                code: httpResponse.statusCode,
                message: errorMessage
            )
        }

        if let lastHTTPFailure {
            throw LocalMLXAudioTTSError(
                code: lastHTTPFailure.statusCode,
                message: lastHTTPFailure.message
            )
        }

        throw LocalMLXAudioTTSError(
            code: LocalMLXAudioTTSError.httpFailureCode,
            message: "TTS request failed with no response formats."
        )
    }

    nonisolated private static func logTTSEvent(
        event: String,
        endpointURL: URL,
        modelID: String,
        statusCode: Int?,
        errorMessage: String?
    ) {
        let urlString = endpointURL.absoluteString
        Task { @MainActor in
            var fields: [String: Any] = [
                "url": urlString,
                "model": modelID
            ]
            if let statusCode {
                fields["httpStatus"] = statusCode
            }
            if let errorMessage {
                fields["error"] = errorMessage
            }
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "outgoing",
                event: event,
                fields: fields
            )
        }
    }

    nonisolated private static func decodeWAVToPCM16Samples(
        _ wavData: Data,
        targetSampleRate: Double
    ) throws -> [Int16] {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openclicky-tts-\(UUID().uuidString).wav")
        try wavData.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let audioFile = try AVAudioFile(forReading: tempURL)
        let inputFormat = audioFile.processingFormat
        let frameCount = AVAudioFrameCount(audioFile.length)
        guard frameCount > 0,
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frameCount) else {
            return []
        }
        try audioFile.read(into: inputBuffer)

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw LocalMLXAudioTTSError(code: -105, message: "Could not initialize WAV PCM converter.")
        }

        let ratio = targetSampleRate / inputFormat.sampleRate
        let outputCapacity = AVAudioFrameCount((Double(inputBuffer.frameLength) * ratio).rounded(.up) + 64)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            return []
        }

        var providedInput = false
        var conversionError: NSError?
        converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if providedInput {
                outStatus.pointee = .endOfStream
                return nil
            }
            providedInput = true
            outStatus.pointee = .haveData
            return inputBuffer
        }
        if let conversionError {
            throw conversionError
        }

        let sampleCount = Int(outputBuffer.frameLength)
        guard sampleCount > 0, let channelPointer = outputBuffer.int16ChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channelPointer, count: sampleCount))
    }

    nonisolated private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    nonisolated private static func retryableClosedConnectionErrorCode(for error: Error) -> Int? {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return nil }
        if nsError.code == NSURLErrorCannotParseResponse || nsError.code == NSURLErrorNetworkConnectionLost {
            return nsError.code
        }
        return nil
    }
}
