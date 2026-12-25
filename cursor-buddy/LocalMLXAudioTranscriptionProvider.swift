//
//  LocalMLXAudioTranscriptionProvider.swift
//  cursor-buddy
//
//  Local mlx-audio OpenAI-compatible speech-to-text provider.
//  Writes captured microphone audio as 16 kHz mono WAV to a temp file and POSTs
//  multipart/form-data to `<base>/v1/audio/transcriptions`.
//

import AVFoundation
import Foundation
import OCAudioCore

private nonisolated struct LocalMLXAudioTranscriptionResponse: Decodable {
    let text: String
}

nonisolated struct LocalMLXAudioTranscriptionProviderError: LocalizedError, CustomNSError {
    static var errorDomain: String { "LocalMLXAudioSTT" }

    let code: Int
    let message: String

    init(code: Int = -1, message: String) {
        self.code = code
        self.message = message
    }

    var errorCode: Int { code }

    var errorDescription: String? { message }

    var errorUserInfo: [String: Any] {
        [NSLocalizedDescriptionKey: message]
    }
}

final class LocalMLXAudioTranscriptionProvider: BuddyTranscriptionProvider {
    let displayName: String
    let requiresSpeechRecognitionPermission = false
    let shouldStartAudioCaptureBeforeProviderReady = true

    private let baseURLStringOverride: String?
    private let modelIDOverride: String?
    private let apiKey: String?
    private let requiresLocalServer: Bool
    private let transcribeViaResponsesAudioInput: Bool

    init(
        displayName: String = "Local",
        baseURLString: String? = nil,
        modelID: String? = nil,
        apiKey: String? = nil,
        requiresLocalServer: Bool = true,
        transcribeViaResponsesAudioInput: Bool = false
    ) {
        self.displayName = displayName
        self.baseURLStringOverride = baseURLString
        self.modelIDOverride = modelID
        self.apiKey = apiKey
        self.requiresLocalServer = requiresLocalServer
        self.transcribeViaResponsesAudioInput = transcribeViaResponsesAudioInput
    }

    private var baseURLString: String {
        baseURLStringOverride ?? AppBundleConfiguration.localAudioBaseURL()
    }

    private var modelID: String {
        modelIDOverride ?? AppBundleConfiguration.localAudioSTTModelID()
    }

    var isConfigured: Bool {
        LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) != nil
            && !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var unavailableExplanation: String? {
        if LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) == nil {
            return "Invalid local mlx-audio base URL: \(baseURLString)"
        }
        if modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Local STT model ID is empty. Configure it in Settings."
        }
        return nil
    }

    func startStreamingSession(
        keyterms: [String],
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) async throws -> any BuddyStreamingTranscriptionSession {
        guard let baseURL = LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) else {
            throw LocalMLXAudioTranscriptionProviderError(
                code: -200,
                message: "Invalid local mlx-audio base URL: \(baseURLString)"
            )
        }
        let resolvedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedModelID.isEmpty else {
            throw LocalMLXAudioTranscriptionProviderError(
                code: -201,
                message: "Local STT model ID is empty. Configure it in Settings."
            )
        }

        if requiresLocalServer {
            // Start the local server early so it can come up while the user speaks.
            await MainActor.run {
                LocalMLXAudioServerController.shared.ensureStarted()
            }
        }

        return LocalMLXAudioTranscriptionSession(
            baseURL: baseURL,
            modelID: resolvedModelID,
            apiKey: apiKey,
            requiresLocalServer: requiresLocalServer,
            transcribeViaResponsesAudioInput: transcribeViaResponsesAudioInput,
            onTranscriptUpdate: onTranscriptUpdate,
            onFinalTranscriptReady: onFinalTranscriptReady,
            onError: onError
        )
    }

    /// Tests the local mlx-audio STT endpoint by writing a short 16 kHz mono WAV
    /// temp file and POSTing it to `/v1/audio/transcriptions` with the configured model.
    static func testConnection() async -> Result<String, Error> {
        let baseURLString = AppBundleConfiguration.localAudioBaseURL()
        guard let baseURL = LocalMLXAudioEndpoint.normalizedBaseURL(from: baseURLString) else {
            return .failure(LocalMLXAudioTranscriptionProviderError(
                code: -200,
                message: "Invalid local mlx-audio base URL: \(baseURLString)"
            ))
        }
        let resolvedModelID = AppBundleConfiguration.localAudioSTTModelID()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedModelID.isEmpty else {
            return .failure(LocalMLXAudioTranscriptionProviderError(
                code: -201,
                message: "Local STT model ID is empty."
            ))
        }

        if case .failure(let serverError) = await LocalMLXAudioServerController.shared.awaitReadyForRequest(timeout: 45) {
            let message = "Local mlx-audio server not ready: \(serverError.message)"
            logSTTEvent(
                event: "voice.local_mlx_audio.server_not_ready",
                endpointURL: LocalMLXAudioEndpoint.transcriptionsURL(baseURL: baseURL),
                modelID: resolvedModelID,
                statusCode: nil,
                errorMessage: message
            )
            return .failure(LocalMLXAudioTranscriptionProviderError(
                code: -208,
                message: message
            ))
        }

        // 0.5 seconds of 16 kHz mono 16-bit PCM silence (8,000 samples = 16,000 bytes).
        let silentPCM = Data(count: 16_000)
        let wavData = BuddyWAVFileBuilder.buildWAVData(
            fromPCM16MonoAudio: silentPCM,
            sampleRate: 16_000
        )
        let tempFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openclicky-stt-test-\(UUID().uuidString).wav")

        do {
            try wavData.write(to: tempFileURL, options: .atomic)
        } catch {
            return .failure(LocalMLXAudioTranscriptionProviderError(
                code: -202,
                message: "Could not write test WAV file: \(error.localizedDescription)"
            ))
        }
        defer { try? FileManager.default.removeItem(at: tempFileURL) }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let result = try await transcribeWAVFile(
                at: tempFileURL,
                baseURL: baseURL,
                modelID: resolvedModelID,
                urlSession: session
            )
            let transcriptSummary = result.text.isEmpty ? "(empty silence transcript)" : "\"\(result.text)\""
            return .success("OK (HTTP \(result.statusCode)) — \(result.endpointURL.absoluteString) [\(resolvedModelID)] \(transcriptSummary)")
        } catch {
            return .failure(error)
        }
    }

    nonisolated static func transcribeWAVFile(
        at wavFileURL: URL,
        baseURL: URL,
        modelID: String,
        urlSession: URLSession,
        apiKey: String? = nil
    ) async throws -> (text: String, statusCode: Int, endpointURL: URL) {
        let wavAudioData = try Data(contentsOf: wavFileURL)
        let endpointURL = LocalMLXAudioEndpoint.transcriptionsURL(baseURL: baseURL)
        let boundary = "Boundary-\(UUID().uuidString)"

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let trimmedAPIKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedAPIKey.isEmpty {
            request.setValue("Bearer \(trimmedAPIKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = makeMultipartRequestBody(
            boundary: boundary,
            modelID: modelID,
            wavAudioData: wavAudioData,
            filename: wavFileURL.lastPathComponent
        )

        let responseData: Data
        let response: URLResponse
        do {
            (responseData, response) = try await urlSession.data(for: request)
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            print("[LocalMLXAudio STT] POST \(endpointURL.absoluteString) model=\(modelID) failed: \(error.localizedDescription)")
            logSTTEvent(
                event: "voice.local_mlx_audio.stt_failed",
                endpointURL: endpointURL,
                modelID: modelID,
                statusCode: nil,
                errorMessage: error.localizedDescription
            )
            throw LocalMLXAudioTranscriptionProviderError(
                code: -203,
                message: "Local mlx-audio STT request failed (\(endpointURL.absoluteString)): \(error.localizedDescription)"
            )
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LocalMLXAudioTranscriptionProviderError(
                code: -204,
                message: "Local mlx-audio STT returned an invalid HTTP response."
            )
        }

        print("[LocalMLXAudio STT] POST \(endpointURL.absoluteString) model=\(modelID) status=\(httpResponse.statusCode) bytes=\(wavAudioData.count)")
        logSTTEvent(
            event: (200...299).contains(httpResponse.statusCode)
                ? "voice.local_mlx_audio.stt_response"
                : "voice.local_mlx_audio.stt_http_error",
            endpointURL: endpointURL,
            modelID: modelID,
            statusCode: httpResponse.statusCode,
            errorMessage: (200...299).contains(httpResponse.statusCode)
                ? nil
                : LocalMLXAudioEndpoint.extractServerErrorMessage(from: responseData, statusCode: httpResponse.statusCode),
            language: (200...299).contains(httpResponse.statusCode)
                ? AppBundleConfiguration.localAudioSTTLanguage()
                : nil
        )

        guard (200...299).contains(httpResponse.statusCode) else {
            throw LocalMLXAudioTranscriptionProviderError(
                code: httpResponse.statusCode,
                message: LocalMLXAudioEndpoint.extractServerErrorMessage(from: responseData, statusCode: httpResponse.statusCode)
            )
        }

        if let decoded = try? JSONDecoder().decode(LocalMLXAudioTranscriptionResponse.self, from: responseData) {
            return (
                decoded.text.trimmingCharacters(in: .whitespacesAndNewlines),
                httpResponse.statusCode,
                endpointURL
            )
        }

        let fallbackText = String(data: responseData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if let errorPayloadMessage = extractErrorPayloadMessage(from: responseData, fallbackText: fallbackText) {
            var fullMessage = "Local mlx-audio STT returned an error payload: \(errorPayloadMessage)"
            if errorPayloadMessage.localizedCaseInsensitiveContains("Processor not found") {
                fullMessage += " The selected local STT model cannot be loaded by the mlx-audio server. Switch the local speech model in Settings to mlx-community/parakeet-tdt-0.6b-v3."
            }
            logSTTEvent(
                event: "voice.local_mlx_audio.stt_error_payload",
                endpointURL: endpointURL,
                modelID: modelID,
                statusCode: httpResponse.statusCode,
                errorMessage: fullMessage
            )
            throw LocalMLXAudioTranscriptionProviderError(
                code: -206,
                message: fullMessage
            )
        }

        return (fallbackText, httpResponse.statusCode, endpointURL)
    }

    nonisolated private static func extractErrorPayloadMessage(
        from responseData: Data,
        fallbackText: String
    ) -> String? {
        do {
            let parsed = try JSONSerialization.jsonObject(with: responseData, options: [])
            if let jsonObject = parsed as? [String: Any],
               let errorValue = jsonObject["error"] {
                if let errorString = errorValue as? String {
                    let trimmed = errorString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return trimmed
                    }
                } else if let errorObject = errorValue as? [String: Any], !errorObject.isEmpty {
                    if let message = errorObject["message"] as? String {
                        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            return trimmed
                        }
                    }
                    return fallbackText.isEmpty ? "Unknown error" : fallbackText
                }
            }
            return nil
        } catch {
            if fallbackText.hasPrefix("{") && fallbackText.contains("\"error\"") {
                return fallbackText
            }
            return nil
        }
    }

    nonisolated private static func makeMultipartRequestBody(
        boundary: String,
        modelID: String,
        wavAudioData: Data,
        filename: String
    ) -> Data {
        var body = Data()
        body.appendMLXString("--\(boundary)\r\n")
        body.appendMLXString("Content-Disposition: form-data; name=\"model\"\r\n\r\n")
        body.appendMLXString("\(modelID)\r\n")

        body.appendMLXString("--\(boundary)\r\n")
        body.appendMLXString("Content-Disposition: form-data; name=\"language\"\r\n\r\n")
        body.appendMLXString("\(AppBundleConfiguration.localAudioSTTLanguage())\r\n")

        body.appendMLXString("--\(boundary)\r\n")
        body.appendMLXString("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n")
        body.appendMLXString("Content-Type: audio/wav\r\n\r\n")
        body.append(wavAudioData)
        body.appendMLXString("\r\n")
        body.appendMLXString("--\(boundary)--\r\n")
        return body
    }

    nonisolated fileprivate static func logSTTEvent(
        event: String,
        endpointURL: URL,
        modelID: String,
        statusCode: Int?,
        errorMessage: String?,
        language: String? = nil
    ) {
        let urlString = endpointURL.absoluteString
        Task { @MainActor in
            var fields: [String: Any] = [
                "url": urlString,
                "model": modelID
            ]
            if let language {
                fields["language"] = language
            }
            if let statusCode {
                fields["httpStatus"] = statusCode
            }
            if let errorMessage {
                fields["error"] = errorMessage
            }
            OpenClickyMessageLogStore.shared.append(
                lane: "voice",
                direction: "outgoing",
                event: event,
                fields: fields
            )
        }
    }
}

private final class LocalMLXAudioTranscriptionSession: BuddyStreamingTranscriptionSession {
    let finalTranscriptFallbackDelaySeconds: TimeInterval

    private static let targetSampleRate = 16_000

    private let baseURL: URL
    private let modelID: String
    private let apiKey: String?
    private let requiresLocalServer: Bool
    private let transcribeViaResponsesAudioInput: Bool
    private let onTranscriptUpdate: (String) -> Void
    private let onFinalTranscriptReady: (String) -> Void
    private let onError: (Error) -> Void

    private let stateQueue = DispatchQueue(label: "com.openclicky.localmlxaudio.transcription")
    private let audioPCM16Converter = BuddyPCM16AudioConverter(
        targetSampleRate: Double(targetSampleRate)
    )
    private let urlSession: URLSession

    private var bufferedPCM16AudioData = Data()
    private var hasRequestedFinalTranscript = false
    private var hasDeliveredFinalTranscript = false
    private var isCancelled = false
    private var transcriptionUploadTask: Task<Void, Never>?

    init(
        baseURL: URL,
        modelID: String,
        apiKey: String?,
        requiresLocalServer: Bool,
        transcribeViaResponsesAudioInput: Bool,
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.baseURL = baseURL
        self.modelID = modelID
        self.apiKey = apiKey
        self.requiresLocalServer = requiresLocalServer
        self.transcribeViaResponsesAudioInput = transcribeViaResponsesAudioInput
        self.onTranscriptUpdate = onTranscriptUpdate
        self.onFinalTranscriptReady = onFinalTranscriptReady
        self.onError = onError
        // A cloud model over /v1/responses needs 6–20 s; 20 s cut real answers off.
        self.finalTranscriptFallbackDelaySeconds = transcribeViaResponsesAudioInput ? 45.0 : 20.0

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        self.urlSession = URLSession(configuration: configuration)
    }

    func appendAudioBuffer(_ audioBuffer: AVAudioPCMBuffer) {
        guard let pcm16Data = audioPCM16Converter.convertToPCM16Data(from: audioBuffer),
              !pcm16Data.isEmpty else {
            return
        }

        stateQueue.async {
            guard !self.hasRequestedFinalTranscript, !self.isCancelled else { return }
            self.bufferedPCM16AudioData.append(pcm16Data)
        }
    }

    func requestFinalTranscript() {
        stateQueue.async {
            guard !self.hasRequestedFinalTranscript, !self.isCancelled else { return }
            self.hasRequestedFinalTranscript = true

            let capturedPCM16Data = self.bufferedPCM16AudioData
            self.transcriptionUploadTask = Task { [weak self = self] in
                await self?.transcribeBufferedAudio(capturedPCM16Data)
            }
        }
    }

    func cancel() {
        stateQueue.async {
            self.isCancelled = true
            self.bufferedPCM16AudioData.removeAll(keepingCapacity: false)
        }

        transcriptionUploadTask?.cancel()
        urlSession.invalidateAndCancel()
    }

    private func transcribeBufferedAudio(_ bufferedPCM16AudioData: Data) async {
        guard !Task.isCancelled else { return }

        let shouldSkip = stateQueue.sync {
            isCancelled || bufferedPCM16AudioData.isEmpty
        }
        if shouldSkip {
            deliverFinalTranscript("")
            return
        }

        let wavAudioData = BuddyWAVFileBuilder.buildWAVData(
            fromPCM16MonoAudio: bufferedPCM16AudioData,
            sampleRate: Self.targetSampleRate
        )
        let tempFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openclicky-stt-\(UUID().uuidString).wav")

        do {
            try wavAudioData.write(to: tempFileURL, options: .atomic)
        } catch {
            guard !stateQueue.sync(execute: { isCancelled }) else { return }
            onError(LocalMLXAudioTranscriptionProviderError(
                code: -205,
                message: "Could not write temporary WAV recording: \(error.localizedDescription)"
            ))
            return
        }
        defer { try? FileManager.default.removeItem(at: tempFileURL) }

        guard !stateQueue.sync(execute: { isCancelled }) else { return }

        if requiresLocalServer {
            if case .failure(let serverError) = await LocalMLXAudioServerController.shared.awaitReadyForRequest(timeout: 25) {
                guard !stateQueue.sync(execute: { isCancelled }) else { return }
                let message = "Local mlx-audio server not ready: \(serverError.message)"
                LocalMLXAudioTranscriptionProvider.logSTTEvent(
                    event: "voice.local_mlx_audio.server_not_ready",
                    endpointURL: LocalMLXAudioEndpoint.transcriptionsURL(baseURL: baseURL),
                    modelID: modelID,
                    statusCode: nil,
                    errorMessage: message
                )
                onError(LocalMLXAudioTranscriptionProviderError(
                    code: -207,
                    message: message
                ))
                return
            }
            guard !stateQueue.sync(execute: { isCancelled }) else { return }
        }

        do {
            let result: (text: String, statusCode: Int, endpointURL: URL)
            if transcribeViaResponsesAudioInput {
                result = try await transcribeWAVDataViaResponses(wavAudioData)
            } else if requiresLocalServer {
                do {
                    result = try await uploadWAVFile(at: tempFileURL)
                } catch let firstError where Self.isTransportError(firstError) {
                    guard !Task.isCancelled, !stateQueue.sync(execute: { isCancelled }) else { return }
                    // Retry once after waiting for server readiness in case the server restarted or dropped the connection.
                    _ = await LocalMLXAudioServerController.shared.awaitReadyForRequest(timeout: 15)
                    guard !Task.isCancelled, !stateQueue.sync(execute: { isCancelled }) else { return }
                    result = try await uploadWAVFile(at: tempFileURL)
                }
            } else {
                result = try await uploadWAVFile(at: tempFileURL)
            }
            guard !stateQueue.sync(execute: { isCancelled }) else { return }

            if !result.text.isEmpty {
                onTranscriptUpdate(result.text)
            }
            deliverFinalTranscript(result.text)
        } catch {
            guard !(error is CancellationError),
                  !Task.isCancelled,
                  !stateQueue.sync(execute: { isCancelled }) else { return }
            if requiresLocalServer {
                onError(await errorWithServerDiagnostics(error))
            } else {
                onError(error)
            }
        }
    }

    private func uploadWAVFile(at tempFileURL: URL) async throws -> (text: String, statusCode: Int, endpointURL: URL) {
        try await LocalMLXAudioTranscriptionProvider.transcribeWAVFile(
            at: tempFileURL,
            baseURL: baseURL,
            modelID: modelID,
            urlSession: urlSession,
            apiKey: apiKey
        )
    }

    private func transcribeWAVDataViaResponses(
        _ wavAudioData: Data
    ) async throws -> (text: String, statusCode: Int, endpointURL: URL) {
        try await Self.transcribeWAVDataViaResponses(
            wavAudioData: wavAudioData,
            baseURL: baseURL,
            modelID: modelID,
            urlSession: urlSession,
            apiKey: apiKey
        )
    }

    /// Language from the Mac's own settings (System Settings → General →
    /// Language & Region) — handed to the cloud model as the transcription hint.
    nonisolated private static func macSystemLanguageDescription() -> String {
        let code = Locale.autoupdatingCurrent.language.languageCode?.identifier ?? "en"
        let englishName = Locale(identifier: "en_US").localizedString(forLanguageCode: code) ?? code
        return "\(englishName) (\(code))"
    }

    nonisolated private static func responsesURL(baseURL: URL) -> URL {
        var trimmed = baseURL.absoluteString
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.lowercased().hasSuffix("/v1"),
           let v1URL = URL(string: trimmed) {
            return v1URL.appendingPathComponent("responses", isDirectory: false)
        }
        return (URL(string: trimmed) ?? baseURL)
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("responses", isDirectory: false)
    }

    nonisolated private static func chatCompletionsURL(baseURL: URL) -> URL {
        var trimmed = baseURL.absoluteString
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.lowercased().hasSuffix("/v1"),
           let v1URL = URL(string: trimmed) {
            return v1URL
                .appendingPathComponent("chat", isDirectory: true)
                .appendingPathComponent("completions", isDirectory: false)
        }
        return (URL(string: trimmed) ?? baseURL)
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("chat", isDirectory: true)
            .appendingPathComponent("completions", isDirectory: false)
    }

    nonisolated private static func transcribeWAVDataViaResponses(
        wavAudioData: Data,
        baseURL: URL,
        modelID: String,
        urlSession: URLSession,
        apiKey: String?
    ) async throws -> (text: String, statusCode: Int, endpointURL: URL) {
        let endpointURL = responsesURL(baseURL: baseURL)

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let trimmedAPIKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedAPIKey.isEmpty {
            request.setValue("Bearer \(trimmedAPIKey)", forHTTPHeaderField: "Authorization")
        }

        let inputTextPart: [String: Any] = [
            "type": "input_text",
            "text": "Transcribe this audio recording verbatim in the spoken language. The Mac system language is \(macSystemLanguageDescription()). The speaker may use German, Russian, Ukrainian, or English; UI command words like \"klicke\", \"Reiter\", and \"Einstellungen\" are common. Reply with only the transcript text."
        ]
        let inputAudioPart: [String: Any] = [
            "type": "input_audio",
            "input_audio": [
                "data": wavAudioData.base64EncodedString(),
                "format": "wav"
            ]
        ]
        let userMessage: [String: Any] = [
            "role": "user",
            "content": [inputTextPart, inputAudioPart]
        ]
        let body: [String: Any] = [
            "model": modelID,
            "input": [userMessage]
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        } catch {
            throw LocalMLXAudioTranscriptionProviderError(
                code: -203,
                message: "Could not encode Responses audio STT request: \(error.localizedDescription)"
            )
        }

        let responseData: Data
        let response: URLResponse
        do {
            (responseData, response) = try await urlSession.data(for: request)
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            print("[LocalMLXAudio STT] POST \(endpointURL.absoluteString) model=\(modelID) failed: \(error.localizedDescription)")
            LocalMLXAudioTranscriptionProvider.logSTTEvent(
                event: "voice.local_mlx_audio.stt_failed",
                endpointURL: endpointURL,
                modelID: modelID,
                statusCode: nil,
                errorMessage: error.localizedDescription
            )
            throw LocalMLXAudioTranscriptionProviderError(
                code: -203,
                message: "Responses audio STT request failed (\(endpointURL.absoluteString)): \(error.localizedDescription)"
            )
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LocalMLXAudioTranscriptionProviderError(
                code: -204,
                message: "Responses audio STT returned an invalid HTTP response."
            )
        }

        let isSuccess = (200...299).contains(httpResponse.statusCode)
        let httpErrorMessage: String?
        if isSuccess {
            httpErrorMessage = nil
        } else {
            let trimmedBody = String(data: responseData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = trimmedBody.isEmpty
                ? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
                : String(trimmedBody.prefix(400))
            httpErrorMessage = "HTTP \(httpResponse.statusCode): \(detail)"
        }

        print("[LocalMLXAudio STT] POST \(endpointURL.absoluteString) model=\(modelID) status=\(httpResponse.statusCode) bytes=\(wavAudioData.count)")
        LocalMLXAudioTranscriptionProvider.logSTTEvent(
            event: isSuccess
                ? "voice.local_mlx_audio.stt_response"
                : "voice.local_mlx_audio.stt_http_error",
            endpointURL: endpointURL,
            modelID: modelID,
            statusCode: httpResponse.statusCode,
            errorMessage: httpErrorMessage
        )

        guard isSuccess else {
            throw LocalMLXAudioTranscriptionProviderError(
                code: httpResponse.statusCode,
                message: httpErrorMessage ?? "HTTP \(httpResponse.statusCode)"
            )
        }

        let parsedRoot = (try? JSONSerialization.jsonObject(with: responseData, options: [])) as? [String: Any]
        if let root = parsedRoot,
           let errorValue = root["error"],
           !(errorValue is NSNull) {
            let errorDetail: String?
            if let errorString = errorValue as? String {
                let trimmed = errorString.trimmingCharacters(in: .whitespacesAndNewlines)
                errorDetail = trimmed.isEmpty ? nil : String(trimmed.prefix(400))
            } else if let errorObject = errorValue as? [String: Any], !errorObject.isEmpty {
                let message = (errorObject["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let message, !message.isEmpty {
                    errorDetail = String(message.prefix(400))
                } else {
                    let raw = String(data: responseData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    errorDetail = raw.isEmpty ? "Unknown error" : String(raw.prefix(400))
                }
            } else {
                errorDetail = nil
            }
            if let errorDetail {
                let fullMessage = "Responses audio STT returned an error payload: \(errorDetail)"
                LocalMLXAudioTranscriptionProvider.logSTTEvent(
                    event: "voice.local_mlx_audio.stt_error_payload",
                    endpointURL: endpointURL,
                    modelID: modelID,
                    statusCode: httpResponse.statusCode,
                    errorMessage: fullMessage
                )
                throw LocalMLXAudioTranscriptionProviderError(
                    code: -206,
                    message: fullMessage
                )
            }
        }

        let transcript = extractResponsesTranscript(from: parsedRoot)
        if transcript.isEmpty,
           !Task.isCancelled,
           let retryResult = await transcribeWAVDataViaChatCompletions(
               wavAudioData: wavAudioData,
               baseURL: baseURL,
               modelID: modelID,
               urlSession: urlSession,
               apiKey: apiKey
           ),
           !retryResult.text.isEmpty {
            return retryResult
        }
        return (transcript, httpResponse.statusCode, endpointURL)
    }

    nonisolated private static func transcribeWAVDataViaChatCompletions(
        wavAudioData: Data,
        baseURL: URL,
        modelID: String,
        urlSession: URLSession,
        apiKey: String?
    ) async -> (text: String, statusCode: Int, endpointURL: URL)? {
        let endpointURL = chatCompletionsURL(baseURL: baseURL)

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let trimmedAPIKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedAPIKey.isEmpty {
            request.setValue("Bearer \(trimmedAPIKey)", forHTTPHeaderField: "Authorization")
        }

        let textPart: [String: Any] = [
            "type": "text",
            "text": "Transcribe this audio recording verbatim. The Mac system language is \(macSystemLanguageDescription()). Reply with only the transcript text."
        ]
        let inputAudioPart: [String: Any] = [
            "type": "input_audio",
            "input_audio": [
                "data": wavAudioData.base64EncodedString(),
                "format": "wav"
            ]
        ]
        let userMessage: [String: Any] = [
            "role": "user",
            "content": [textPart, inputAudioPart]
        ]
        let body: [String: Any] = [
            "model": modelID,
            "messages": [userMessage]
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        } catch {
            return nil
        }

        let responseData: Data
        let response: URLResponse
        do {
            (responseData, response) = try await urlSession.data(for: request)
        } catch {
            if !Task.isCancelled {
                print("[LocalMLXAudio STT] POST \(endpointURL.absoluteString) model=\(modelID) failed: \(error.localizedDescription)")
                LocalMLXAudioTranscriptionProvider.logSTTEvent(
                    event: "voice.local_mlx_audio.stt_failed",
                    endpointURL: endpointURL,
                    modelID: modelID,
                    statusCode: nil,
                    errorMessage: error.localizedDescription
                )
            }
            return nil
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            return nil
        }

        let isSuccess = (200...299).contains(httpResponse.statusCode)
        let httpErrorMessage: String? = isSuccess
            ? nil
            : "HTTP \(httpResponse.statusCode): \(HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode))"

        print("[LocalMLXAudio STT] POST \(endpointURL.absoluteString) model=\(modelID) status=\(httpResponse.statusCode) bytes=\(wavAudioData.count)")
        LocalMLXAudioTranscriptionProvider.logSTTEvent(
            event: isSuccess
                ? "voice.local_mlx_audio.stt_response"
                : "voice.local_mlx_audio.stt_http_error",
            endpointURL: endpointURL,
            modelID: modelID,
            statusCode: httpResponse.statusCode,
            errorMessage: httpErrorMessage
        )

        guard isSuccess else {
            return nil
        }

        let parsedRoot = (try? JSONSerialization.jsonObject(with: responseData, options: [])) as? [String: Any]
        let transcript = extractChatCompletionsTranscript(from: parsedRoot)
        guard !transcript.isEmpty else {
            return nil
        }
        return (transcript, httpResponse.statusCode, endpointURL)
    }

    nonisolated private static func extractResponsesTranscript(from root: [String: Any]?) -> String {
        guard let outputItems = root?["output"] as? [Any] else {
            return ""
        }

        var textParts: [String] = []
        for case let item as [String: Any] in outputItems {
            guard (item["type"] as? String) == "message",
                  let contentItems = item["content"] as? [Any] else {
                continue
            }
            for case let contentItem as [String: Any] in contentItems {
                guard (contentItem["type"] as? String) == "output_text",
                      let text = contentItem["text"] as? String else {
                    continue
                }
                textParts.append(text)
            }
        }
        return textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func extractChatCompletionsTranscript(from root: [String: Any]?) -> String {
        guard let choices = root?["choices"] as? [Any],
              let firstChoice = choices.first as? [String: Any],
              let message = firstChoice["message"] as? [String: Any] else {
            return ""
        }

        let rawText: String
        if let contentString = message["content"] as? String {
            rawText = contentString
        } else if let contentParts = message["content"] as? [Any] {
            var textParts: [String] = []
            for case let part as [String: Any] in contentParts {
                guard let partType = part["type"] as? String,
                      partType == "text" || partType == "output_text",
                      let text = part["text"] as? String else {
                    continue
                }
                textParts.append(text)
            }
            rawText = textParts.joined(separator: "\n")
        } else {
            return ""
        }

        return stripWrappingQuotes(rawText)
    }

    nonisolated private static func stripWrappingQuotes(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotePairs: [(Character, Character)] = [
            ("\"", "\""),
            ("'", "'"),
            ("\u{201C}", "\u{201D}"),
            ("\u{2018}", "\u{2019}")
        ]
        while result.count >= 2,
              let first = result.first,
              let last = result.last,
              quotePairs.contains(where: { $0.0 == first && $0.1 == last }) {
            result = String(result.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func isTransportError(_ error: Error) -> Bool {
        (error as? LocalMLXAudioTranscriptionProviderError)?.code == -203
    }

    private func errorWithServerDiagnostics(_ error: Error) async -> Error {
        let diagnostics = await MainActor.run {
            LocalMLXAudioServerController.shared.diagnosticsSummary
        }
        guard !diagnostics.isEmpty else { return error }
        let baseMessage = (error as? LocalMLXAudioTranscriptionProviderError)?.message ?? error.localizedDescription
        let code = (error as? LocalMLXAudioTranscriptionProviderError)?.code ?? -203
        return LocalMLXAudioTranscriptionProviderError(
            code: code,
            message: "\(baseMessage)\n\nServer: \(diagnostics)"
        )
    }

    private func deliverFinalTranscript(_ transcriptText: String) {
        guard !hasDeliveredFinalTranscript else { return }
        hasDeliveredFinalTranscript = true
        onFinalTranscriptReady(transcriptText)
    }

    deinit {
        transcriptionUploadTask?.cancel()
        urlSession.invalidateAndCancel()
    }
}

private extension Data {
    nonisolated mutating func appendMLXString(_ string: String) {
        append(Data(string.utf8))
    }
}
