//
//  OpenClickyLocalVoiceAvailability.swift
//  cursor-buddy
//
//  Probes whether a configured local speech server (loopback only) is reachable
//  and serves the configured TTS/STT model, so Klick can fall back to the Mac voice
//  whenever no local speech model is connected.
//

import Combine
import Foundation

/// Thread-safe snapshot of the last local voice probe; readable from any isolation domain.
nonisolated enum OpenClickyLocalVoiceAvailabilityStore {
    private static let lock = NSLock()
    private static var _ttsReady = false
    private static var _sttReady = false

    static var ttsReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _ttsReady
    }

    static var sttReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _sttReady
    }

    static func update(ttsReady: Bool, sttReady: Bool) {
        lock.lock()
        _ttsReady = ttsReady
        _sttReady = sttReady
        lock.unlock()
    }
}

@MainActor
final class OpenClickyLocalVoiceAvailability: ObservableObject {
    static let shared = OpenClickyLocalVoiceAvailability()

    @Published private(set) var ttsReady = false
    @Published private(set) var sttReady = false

    private static let defaultLocalBaseURL = "http://127.0.0.1:11434/v1"
    private static let defaultLocalTTSModel = "tts-1"
    private static let monitorInterval: TimeInterval = 10
    private static let staleInterval: TimeInterval = 5

    private var monitorTimer: Timer?
    private var probeTask: Task<Void, Never>?
    private var lastProbeDate: Date?

    private init() {}

    func startMonitoring() {
        refresh()
        guard monitorTimer == nil else { return }
        let timer = Timer(timeInterval: Self.monitorInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        monitorTimer = timer
    }

    func refreshIfStale() {
        if let lastProbeDate, Date().timeIntervalSince(lastProbeDate) <= Self.staleInterval {
            return
        }
        refresh()
    }

    func refresh() {
        probeTask?.cancel()
        lastProbeDate = Date()

        let ttsConfig = Self.currentTTSProbeConfig()
        let sttConfig = Self.currentSTTProbeConfig()

        probeTask = Task { [weak self] in
            async let tts = Self.probe(baseURLString: ttsConfig.baseURL, modelID: ttsConfig.modelID)
            async let stt = Self.probe(baseURLString: sttConfig.baseURL, modelID: sttConfig.modelID)
            let (ttsResult, sttResult) = await (tts, stt)
            guard !Task.isCancelled else { return }
            OpenClickyLocalVoiceAvailabilityStore.update(ttsReady: ttsResult, sttReady: sttResult)
            guard let self else { return }
            let changed = self.ttsReady != ttsResult || self.sttReady != sttResult
            self.ttsReady = ttsResult
            self.sttReady = sttResult
            if changed {
                NotificationCenter.default.post(name: .openClickyLocalVoiceAvailabilityDidChange, object: nil)
            }
        }
    }

    private static func currentTTSProbeConfig() -> (baseURL: String, modelID: String) {
        if OpenClickyTTSProvider.resolve(AppBundleConfiguration.ttsProviderRaw()) == .localMLXAudio {
            return (
                AppBundleConfiguration.localAudioBaseURL(),
                AppBundleConfiguration.localAudioTTSModelID()
            )
        }
        return (
            AppBundleConfiguration.localEndpointTTSBaseURL() ?? defaultLocalBaseURL,
            AppBundleConfiguration.localEndpointTTSModelID() ?? defaultLocalTTSModel
        )
    }

    private static func currentSTTProbeConfig() -> (baseURL: String, modelID: String) {
        if BuddyTranscriptionProviderFactory.selectedProviderID() == .localMLXAudio {
            return (
                AppBundleConfiguration.localAudioBaseURL(),
                AppBundleConfiguration.localAudioSTTModelID()
            )
        }
        return (
            AppBundleConfiguration.localEndpointSTTBaseURL() ?? defaultLocalBaseURL,
            AppBundleConfiguration.localEndpointSTTModelID() ?? ""
        )
    }

    private nonisolated static func probe(baseURLString: String, modelID: String) async -> Bool {
        let trimmedBase = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty, !trimmedModel.isEmpty else {
            return false
        }

        guard let normalizedBase = LocalMLXAudioEndpoint.normalizedBaseURL(from: trimmedBase),
              let scheme = normalizedBase.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = normalizedBase.host?.lowercased(),
              isLoopbackHost(host) else {
            return false
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 4
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil

        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: LocalMLXAudioEndpoint.modelsURL(baseURL: normalizedBase))
        request.httpMethod = "GET"
        request.timeoutInterval = 2

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                return false
            }
            return responseMatchesModel(data: data, modelID: trimmedModel)
        } catch {
            return false
        }
    }

    private nonisolated static func isLoopbackHost(_ host: String) -> Bool {
        host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    private nonisolated static func responseMatchesModel(data: Data, modelID: String) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else {
            return true
        }

        let loweredModel = modelID.lowercased()
        let lastComponent = modelID.split(separator: "/").last.map { String($0).lowercased() } ?? loweredModel

        for item in items {
            guard let id = item["id"] as? String else { continue }
            let loweredID = id.lowercased()
            if loweredID == loweredModel
                || loweredID == lastComponent
                || (modelID.contains("/") && id == modelID) {
                return true
            }
        }
        return false
    }
}

extension Notification.Name {
    static let openClickyLocalVoiceAvailabilityDidChange = Notification.Name("openClickyLocalVoiceAvailabilityDidChange")
}
