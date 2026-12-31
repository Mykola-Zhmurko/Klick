//
//  KlickUpdateChecker.swift
//  cursor-buddy
//
//  Lightweight GitHub Releases update checker for Klick. Queries the public
//  latest-release endpoint with no authentication and never auto-installs.
//

import Combine
import Foundation

nonisolated struct KlickUpdateRelease: Equatable, Sendable {
    let version: String
    let tagName: String
    let name: String
    let htmlURL: URL
    let body: String
    let publishedAt: String?
    let downloadAssetName: String?
    let downloadURL: URL?
}

nonisolated enum KlickUpdateCheckError: Error, Equatable, Sendable {
    case offline
    case timedOut
    case rateLimited
    case noReleaseFound
    case httpStatus(Int)
    case invalidResponse
    case network(String)

    func localizedMessage(isGerman: Bool) -> String {
        switch self {
        case .offline:
            return isGerman
                ? "Keine Internetverbindung. Bitte Verbindung prüfen und erneut versuchen."
                : "No internet connection. Please check your connection and try again."
        case .timedOut:
            return isGerman
                ? "Zeitüberschreitung beim Suchen nach Updates."
                : "Update check timed out."
        case .rateLimited:
            return isGerman
                ? "GitHub-Anfragelimit erreicht. Bitte später erneut versuchen."
                : "GitHub rate limit reached. Please try again later."
        case .noReleaseFound:
            return isGerman
                ? "Noch kein Release auf GitHub veröffentlicht."
                : "No release has been published on GitHub yet."
        case .httpStatus(let code):
            return isGerman
                ? "Update-Prüfung fehlgeschlagen (HTTP \(code))."
                : "Update check failed (HTTP \(code))."
        case .invalidResponse:
            return isGerman
                ? "Ungültige Antwort von GitHub erhalten."
                : "Received an invalid response from GitHub."
        case .network(let detail):
            return isGerman
                ? "Update-Prüfung fehlgeschlagen: \(detail)"
                : "Update check failed: \(detail)"
        }
    }
}

nonisolated enum KlickUpdateCheckState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String, latestVersion: String)
    case updateAvailable(KlickUpdateRelease)
    case failed(KlickUpdateCheckError)
}

private nonisolated struct GitHubLatestReleasePayload: Decodable, Sendable {
    let tagName: String
    let name: String?
    let htmlURL: String
    let body: String?
    let publishedAt: String?
    let assets: [GitHubReleaseAssetPayload]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case body
        case publishedAt = "published_at"
        case assets
    }
}

private nonisolated struct GitHubReleaseAssetPayload: Decodable, Sendable {
    let name: String
    let browserDownloadURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

@MainActor
final class KlickUpdateChecker: ObservableObject {
    static let shared = KlickUpdateChecker()

    nonisolated static let latestReleaseURL = URL(string: "https://api.github.com/repos/Mykola-Zhmurko/Klick/releases/latest")!
    nonisolated static let automaticCheckDefaultsKey = "klickAutomaticUpdateCheckEnabled"
    nonisolated static let automaticCheckInterval: TimeInterval = 24 * 60 * 60
    nonisolated static let requestTimeoutInterval: TimeInterval = 10

    nonisolated static var prefersGermanUI: Bool {
        if let preferred = Locale.preferredLanguages.first?.lowercased() {
            if preferred == "de" || preferred.hasPrefix("de-") || preferred.hasPrefix("de_") {
                return true
            }
            return false
        }
        return Locale.autoupdatingCurrent.language.languageCode?.identifier.lowercased() == "de"
    }

    @Published private(set) var state: KlickUpdateCheckState = .idle
    @Published private(set) var lastCheckedAt: Date?
    @Published var automaticChecksEnabled: Bool {
        didSet {
            userDefaults.set(automaticChecksEnabled, forKey: Self.automaticCheckDefaultsKey)
            reschedulePeriodicTimerIfStarted()
        }
    }

    let currentVersion: String

    var isChecking: Bool {
        state == .checking
    }

    private let userDefaults: UserDefaults
    private let session: URLSession
    private let ownsSession: Bool
    private var hasStartedAutomaticChecks = false
    private var scheduledTimerTask: Task<Void, Never>?
    private var activeCheckTask: Task<Void, Never>?

    init(
        bundle: Bundle = .main,
        userDefaults: UserDefaults = .standard,
        session: URLSession? = nil
    ) {
        self.userDefaults = userDefaults
        let rawVersion = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.currentVersion = rawVersion.isEmpty ? "0.0.0" : Self.normalizedVersion(rawVersion)
        self.automaticChecksEnabled = userDefaults.object(forKey: Self.automaticCheckDefaultsKey) as? Bool ?? true

        if let session {
            self.session = session
            self.ownsSession = false
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = Self.requestTimeoutInterval
            configuration.timeoutIntervalForResource = Self.requestTimeoutInterval
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
            self.ownsSession = true
        }
    }

    deinit {
        scheduledTimerTask?.cancel()
        activeCheckTask?.cancel()
        if ownsSession {
            session.invalidateAndCancel()
        }
    }

    func startAutomaticChecks() {
        guard !hasStartedAutomaticChecks else { return }
        hasStartedAutomaticChecks = true
        if automaticChecksEnabled {
            schedulePeriodicTimer()
            startCheckTask(userInitiated: false)
        }
    }

    func checkForUpdatesNow() {
        startCheckTask(userInitiated: true)
    }

    private func startCheckTask(userInitiated: Bool) {
        guard activeCheckTask == nil else { return }
        activeCheckTask = Task { [weak self] in
            guard let self else { return }
            await self.performCheck(userInitiated: userInitiated)
            self.activeCheckTask = nil
        }
    }

    private func reschedulePeriodicTimerIfStarted() {
        guard hasStartedAutomaticChecks else { return }
        if automaticChecksEnabled {
            schedulePeriodicTimer()
        } else {
            cancelScheduledTimer()
        }
    }

    private func schedulePeriodicTimer() {
        cancelScheduledTimer()
        scheduledTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(Self.automaticCheckInterval))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.automaticChecksEnabled else {
                    return
                }
                await self.performCheck(userInitiated: false)
            }
        }
    }

    private func cancelScheduledTimer() {
        scheduledTimerTask?.cancel()
        scheduledTimerTask = nil
    }

    func performCheck(userInitiated: Bool) async {
        let previousState = state
        let hadUpdateAvailable: Bool
        if case .updateAvailable = previousState {
            hadUpdateAvailable = true
        } else {
            hadUpdateAvailable = false
        }

        if userInitiated || !hadUpdateAvailable {
            state = .checking
        }

        do {
            var request = URLRequest(url: Self.latestReleaseURL)
            request.httpMethod = "GET"
            request.timeoutInterval = Self.requestTimeoutInterval
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("Klick", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled else {
                if state == .checking {
                    state = previousState
                }
                return
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                throw KlickUpdateCheckError.invalidResponse
            }

            switch httpResponse.statusCode {
            case 200...299:
                let release = try Self.parseRelease(from: data)
                lastCheckedAt = Date()
                if Self.isNewerVersion(release.version, than: currentVersion) {
                    state = .updateAvailable(release)
                } else {
                    state = .upToDate(currentVersion: currentVersion, latestVersion: release.version)
                }
            case 403, 429:
                throw KlickUpdateCheckError.rateLimited
            case 404:
                throw KlickUpdateCheckError.noReleaseFound
            default:
                throw KlickUpdateCheckError.httpStatus(httpResponse.statusCode)
            }
        } catch is CancellationError {
            if state == .checking {
                state = previousState
            }
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                if state == .checking {
                    state = previousState
                }
                return
            }
            let mapped = Self.mapURLError(urlError)
            applyFailure(mapped, userInitiated: userInitiated, previousState: previousState, hadUpdateAvailable: hadUpdateAvailable)
        } catch let checkError as KlickUpdateCheckError {
            applyFailure(checkError, userInitiated: userInitiated, previousState: previousState, hadUpdateAvailable: hadUpdateAvailable)
        } catch is DecodingError {
            applyFailure(.invalidResponse, userInitiated: userInitiated, previousState: previousState, hadUpdateAvailable: hadUpdateAvailable)
        } catch {
            applyFailure(.network(error.localizedDescription), userInitiated: userInitiated, previousState: previousState, hadUpdateAvailable: hadUpdateAvailable)
        }
    }

    private func applyFailure(
        _ error: KlickUpdateCheckError,
        userInitiated: Bool,
        previousState: KlickUpdateCheckState,
        hadUpdateAvailable: Bool
    ) {
        if !userInitiated && hadUpdateAvailable {
            state = previousState
        } else {
            state = .failed(error)
        }
    }

    private nonisolated static func mapURLError(_ error: URLError) -> KlickUpdateCheckError {
        switch error.code {
        case .notConnectedToInternet,
             .networkConnectionLost,
             .cannotFindHost,
             .cannotConnectToHost,
             .dnsLookupFailed,
             .dataNotAllowed:
            return .offline
        case .timedOut:
            return .timedOut
        default:
            return .network(error.localizedDescription)
        }
    }

    nonisolated static func parseRelease(from data: Data) throws -> KlickUpdateRelease {
        let payload = try JSONDecoder().decode(GitHubLatestReleasePayload.self, from: data)
        guard let htmlURL = validatedWebURL(from: payload.htmlURL) else {
            throw KlickUpdateCheckError.invalidResponse
        }

        let tagName = payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = normalizedVersion(tagName)
        guard !version.isEmpty else {
            throw KlickUpdateCheckError.invalidResponse
        }

        let matchedAsset = (payload.assets ?? []).first { asset in
            let lowerName = asset.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard lowerName.hasSuffix(".dmg") || lowerName.hasSuffix(".zip") else {
                return false
            }
            return validatedWebURL(from: asset.browserDownloadURL) != nil
        }

        let downloadURL = matchedAsset.flatMap { validatedWebURL(from: $0.browserDownloadURL) }
        let downloadAssetName = downloadURL != nil ? matchedAsset?.name : nil

        return KlickUpdateRelease(
            version: version,
            tagName: tagName,
            name: (payload.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            htmlURL: htmlURL,
            body: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            publishedAt: payload.publishedAt,
            downloadAssetName: downloadAssetName,
            downloadURL: downloadURL
        )
    }

    private nonisolated static func validatedWebURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    nonisolated static func normalizedVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        compareVersions(candidate, current) == .orderedDescending
    }

    nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = splitVersion(lhs)
        let right = splitVersion(rhs)
        let count = max(left.core.count, right.core.count)

        for index in 0..<count {
            let l = index < left.core.count ? left.core[index] : 0
            let r = index < right.core.count ? right.core[index] : 0
            if l != r {
                return l < r ? .orderedAscending : .orderedDescending
            }
        }

        switch (left.prerelease, right.prerelease) {
        case (nil, nil):
            return .orderedSame
        case (nil, .some):
            return .orderedDescending
        case (.some, nil):
            return .orderedAscending
        case (.some(let lPre), .some(let rPre)):
            return lPre.localizedStandardCompare(rPre)
        }
    }

    private nonisolated static func splitVersion(_ raw: String) -> (core: [Int], prerelease: String?) {
        let normalized = normalizedVersion(raw)
        let withoutBuild = normalized.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? normalized
        let parts = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let corePart = parts.first.map(String.init) ?? ""
        let prereleasePart: String? = parts.count > 1 ? String(parts[1]) : nil

        let numericSegments = corePart
            .split(separator: ".")
            .map { segment -> Int in
                let digits = segment.prefix { $0.isNumber }
                return Int(digits) ?? 0
            }

        return (core: numericSegments.isEmpty ? [0] : numericSegments, prerelease: prereleasePart)
    }
}
