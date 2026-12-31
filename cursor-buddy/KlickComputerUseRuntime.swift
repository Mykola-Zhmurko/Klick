import AppKit
import OCComputerUseCore
import ApplicationServices
import Carbon
import Combine
import CoreGraphics
import Darwin
import Foundation
import ObjectiveC
import ScreenCaptureKit
import Vision
import ImageIO

/// Native CUA-style computer use embedded in OpenClicky.
///
/// CUA source reference: /Users/jkneen/Documents/GitHub/cua/libs/cua-driver
/// License: MIT, Copyright (c) 2025 Cua AI, Inc.
///
/// OpenClicky intentionally embeds the narrow, app-owned subset needed for
/// product runtime: app/window discovery, target-window capture, permission
/// readiness, and pid-directed keyboard input. Full MCP/trajectory/daemon
/// features stay out of the app bundle for now.
@MainActor
final class KlickNativeComputerUseController: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var status: KlickComputerUseStatus
    @Published private(set) var lastWindowCapture: KlickComputerUseWindowCapture?

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        let initialEnabled = userDefaults.bool(forKey: AppBundleConfiguration.userNativeComputerUseDefaultsKey)
        let initialStatus = KlickNativeComputerUseController.makeStatus(
            enabled: initialEnabled,
            lastErrorMessage: nil
        )

        self.userDefaults = userDefaults
        self.isEnabled = initialEnabled
        self.status = initialStatus
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        userDefaults.set(enabled, forKey: AppBundleConfiguration.userNativeComputerUseDefaultsKey)
        refreshStatus()
    }

    func refreshStatus() {
        status = Self.makeStatus(enabled: isEnabled, lastErrorMessage: nil)
    }

    @discardableResult
    func refreshFocusedTarget() -> KlickComputerUseWindowInfo? {
        let focusedWindow = KlickComputerUseWindowEnumerator.frontmostTargetWindow()
        status = Self.makeStatus(
            enabled: isEnabled,
            focusedWindow: focusedWindow,
            lastErrorMessage: focusedWindow == nil ? KlickComputerUseError.noTargetWindow.localizedDescription : nil
        )
        return focusedWindow
    }

    func runningApps() -> [KlickComputerUseAppInfo] {
        KlickComputerUseAppEnumerator.apps()
    }

    func visibleWindows() -> [KlickComputerUseWindowInfo] {
        KlickComputerUseWindowEnumerator.visibleWindows()
    }

    func allWindows() -> [KlickComputerUseWindowInfo] {
        KlickComputerUseWindowEnumerator.allWindows()
    }

    func captureFocusedWindowAsJPEG() async throws -> KlickComputerUseWindowCapture {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        guard let targetWindow = refreshFocusedTarget() else { throw KlickComputerUseError.noTargetWindow }

        do {
            let capture = try await KlickComputerUseWindowCaptureUtility.capture(window: targetWindow)
            lastWindowCapture = capture
            status = Self.makeStatus(enabled: true, focusedWindow: targetWindow, lastErrorMessage: nil)
            return capture
        } catch let error as KlickComputerUseError {
            status = Self.makeStatus(enabled: true, focusedWindow: targetWindow, lastErrorMessage: error.localizedDescription)
            throw error
        } catch {
            status = Self.makeStatus(enabled: true, focusedWindow: targetWindow, lastErrorMessage: error.localizedDescription)
            throw error
        }
    }

    func pressKey(_ key: String, modifiers: [String] = [], toPid pid: pid_t? = nil) throws {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_key_press")
        try KlickComputerUseKeyboardInput.press(key, modifiers: modifiers, toPid: pid)
    }

    func typeText(_ text: String, delayMilliseconds: Int = 30, toPid pid: pid_t? = nil) throws {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_text_input")
        try KlickComputerUseKeyboardInput.typeCharacters(text, delayMilliseconds: delayMilliseconds, toPid: pid)
    }

    func click(at point: CGPoint) throws {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_click")
        try KlickComputerUseMouseInput.leftClick(at: point)
    }

    func doubleClick(at point: CGPoint) throws {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_click")
        try KlickComputerUseMouseInput.doubleClick(at: point)
    }

    func rightClick(at point: CGPoint) throws {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_click")
        try KlickComputerUseMouseInput.rightClick(at: point)
    }

    func scroll(at point: CGPoint, deltaY: Int32, deltaX: Int32 = 0) throws {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_scroll")
        try KlickComputerUseMouseInput.scroll(at: point, deltaY: deltaY, deltaX: deltaX)
    }

    func drag(from start: CGPoint, to end: CGPoint, durationMilliseconds: Int = 300) throws {
        guard isEnabled else { throw KlickComputerUseError.disabled }
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_drag")
        try KlickComputerUseMouseInput.drag(from: start, to: end, durationMilliseconds: durationMilliseconds)
    }

    private static func makeStatus(
        enabled: Bool,
        focusedWindow: KlickComputerUseWindowInfo? = nil,
        lastErrorMessage: String? = nil
    ) -> KlickComputerUseStatus {
        let apps = KlickComputerUseAppEnumerator.apps()
        let windows = KlickComputerUseWindowEnumerator.visibleWindows()
        let resolvedFocusedWindow = focusedWindow ?? KlickComputerUseWindowEnumerator.frontmostTargetWindow(from: windows)

        return KlickComputerUseStatus(
            enabled: enabled,
            permissions: KlickComputerUsePermissionProbe.status(),
            runningAppCount: apps.filter(\.running).count,
            visibleWindowCount: windows.count,
            focusedWindow: resolvedFocusedWindow,
            lastErrorMessage: lastErrorMessage
        )
    }
}

@MainActor
final class KlickBackgroundComputerUseController: ObservableObject {
    @Published private(set) var status: KlickBackgroundComputerUseStatus

    private let fileManager: FileManager
    private let sourceRootURL: URL
    private let installedAppURL: URL
    private let manifestURL: URL

    /// The bundled helper exposes privileged Accessibility actions over an
    /// unauthenticated localhost server. Its source is not included in this
    /// checkout, so the Swift client cannot make that server safe by adding a
    /// request header. Do not launch or use it until the helper is rebuilt with
    /// server-side authentication (or a peer-authenticated Unix socket).
    nonisolated private static let unsafeRuntimeMessage = "Background Computer Use is disabled because the bundled helper does not authenticate its privileged local control server. Install a rebuilt authenticated helper before enabling this backend."

    nonisolated private static var developmentSourceRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/GitHub/background-computer-use", isDirectory: true)
    }

    nonisolated private static func bundledRuntimeRootURL() -> URL? {
        Bundle.main.resourceURL?
            .appendingPathComponent("BackgroundComputerUseRuntime", isDirectory: true)
    }

    nonisolated private static func bundledAppURL(in runtimeRootURL: URL) -> URL {
        runtimeRootURL.appendingPathComponent("BackgroundComputerUse.app", isDirectory: true)
    }

    nonisolated private static func installedAppURL(fileManager: FileManager) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("BackgroundComputerUse.app", isDirectory: true)
    }

    init(
        sourceRootURL requestedSourceRootURL: URL = KlickBackgroundComputerUseController.developmentSourceRootURL,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager

        let bundledRuntimeRootURL = Self.bundledRuntimeRootURL()
        let bundledAppURL = bundledRuntimeRootURL.map(Self.bundledAppURL(in:))
        let shouldUseBundledRuntime = bundledAppURL.map { fileManager.fileExists(atPath: $0.path) } ?? false
        let resolvedSourceRootURL = shouldUseBundledRuntime
            ? bundledRuntimeRootURL ?? requestedSourceRootURL
            : requestedSourceRootURL

        self.sourceRootURL = resolvedSourceRootURL
        self.installedAppURL = shouldUseBundledRuntime
            ? bundledAppURL ?? Self.installedAppURL(fileManager: fileManager)
            : Self.installedAppURL(fileManager: fileManager)
        self.manifestURL = fileManager.temporaryDirectory
            .appendingPathComponent("background-computer-use", isDirectory: true)
            .appendingPathComponent("runtime-manifest.json", isDirectory: false)
        self.status = Self.makeStatus(
            sourceRootURL: sourceRootURL,
            installedAppURL: installedAppURL,
            manifestURL: manifestURL,
            fileManager: fileManager,
            isStarting: false,
            lastErrorMessage: nil
        )
    }

    func refreshStatus() {
        status = Self.makeStatus(
            sourceRootURL: sourceRootURL,
            installedAppURL: installedAppURL,
            manifestURL: manifestURL,
            fileManager: fileManager,
            isStarting: status.isStarting,
            lastErrorMessage: nil
        )
    }

    /// M11: tear down the spawned Background Computer Use helper. Previously
    /// nothing stopped it — startRuntime spawns via /usr/bin/open and forgets the
    /// PID, so this terminates any running instance of the bundled app by bundle
    /// id. Best-effort; logs failures. Also flips the status to not-ready.
    func stopRuntime() {
        let bundleID = "xyz.dubdub.backgroundcomputeruse"
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        for app in apps {
            app.terminate()
        }
        // Clear the legacy discoverable manifest as part of shutting down an
        // older helper. It is not trusted as an authority for future launches.
        try? fileManager.removeItem(at: manifestURL)
        status = Self.makeStatus(
            sourceRootURL: sourceRootURL,
            installedAppURL: installedAppURL,
            manifestURL: manifestURL,
            fileManager: fileManager,
            isStarting: false,
            lastErrorMessage: nil
        )
    }

    func startRuntime() {
        // A client-side bearer token is not a security boundary when the
        // server ignores it. Explicitly stop any legacy process instead of
        // spawning a new unauthenticated Accessibility service.
        stopRuntime()
    }

    func ensureRuntimeReady(timeoutSeconds: TimeInterval = 10) async throws {
        _ = timeoutSeconds // Preserves the public signature while disabled.
        refreshStatus()
        throw KlickBackgroundComputerUseError.runtimeUnavailable(Self.unsafeRuntimeMessage)
    }

    func captureFrontmostWindowAsJPEG() async throws -> KlickBackgroundComputerUseWindowCapture {
        try await ensureRuntimeReady()
        let target = try await resolveTargetWindow(appName: nil)
        let state = try await requestWindowState(windowID: target.windowID, imageMode: "path")

        guard let image = state.screenshot.image else {
            throw KlickBackgroundComputerUseError.screenshotUnavailable(state.screenshot.captureError ?? "No screenshot image returned.")
        }

        let imageData: Data
        if let imageBase64 = image.imageBase64,
           let decoded = Data(base64Encoded: imageBase64) {
            imageData = decoded
        } else if let imagePath = image.imagePath {
            imageData = try Data(contentsOf: URL(fileURLWithPath: imagePath))
        } else {
            throw KlickBackgroundComputerUseError.screenshotUnavailable("No screenshot path or base64 image returned.")
        }

        return KlickBackgroundComputerUseWindowCapture(
            imageData: imageData,
            windowID: state.window.windowID,
            title: state.window.title,
            bundleID: state.window.bundleID,
            pid: state.window.pid,
            baseURL: try await runtimeBaseURL().absoluteString,
            stateToken: state.stateToken,
            imagePath: image.imagePath,
            screenshotWidthInPixels: image.pixelWidth,
            screenshotHeightInPixels: image.pixelHeight
        )
    }

    func pressKey(_ key: String, modifiers: [String] = [], targetAppName: String? = nil, stateToken: String? = nil) async throws -> KlickBackgroundComputerUseActionResult {
        try await ensureRuntimeReady()
        let target = try await resolveTargetWindow(appName: targetAppName)
        KlickApplicationUsageLogStore.shared.recordApplication(
            name: targetAppName,
            bundleIdentifier: target.bundleID,
            source: "background_computer_use_key_press"
        )
        let normalizedKey = Self.backgroundPressKeyToken(for: key)
        let chord = (modifiers + [normalizedKey]).filter { !$0.isEmpty }.joined(separator: "+")
        let request = KlickBackgroundComputerUsePressKeyRequest(
            window: target.windowID,
            key: chord,
            cursor: KlickBackgroundComputerUseCursorRequest(
                id: "openclicky-main",
                name: "Klick",
                color: "#38BDF8"
            ),
            imageMode: "omit",
            debug: false,
            stateToken: stateToken
        )
        let response: KlickBackgroundComputerUseActionResponse = try await postJSON(
            path: "/v1/press_key",
            payload: request
        )
        try ensureActionSucceeded(response, route: "press_key")
        return KlickBackgroundComputerUseActionResult(
            windowID: target.windowID,
            summary: response.summary,
            ok: response.ok
        )
    }

    private static func backgroundPressKeyToken(for key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "enter":
            return "return"
        default:
            return trimmed
        }
    }

    func typeText(_ text: String, targetAppName: String? = nil, stateToken: String? = nil) async throws -> KlickBackgroundComputerUseActionResult {
        try await ensureRuntimeReady()
        let target = try await resolveTargetWindow(appName: targetAppName)
        KlickApplicationUsageLogStore.shared.recordApplication(
            name: targetAppName,
            bundleIdentifier: target.bundleID,
            source: "background_computer_use_text_input"
        )
        let request = KlickBackgroundComputerUseTypeTextRequest(
            window: target.windowID,
            text: text,
            focusAssistMode: "focus_and_caret_end",
            cursor: KlickBackgroundComputerUseCursorRequest(
                id: "openclicky-main",
                name: "Klick",
                color: "#38BDF8"
            ),
            imageMode: "omit",
            debug: false,
            stateToken: stateToken
        )
        let response: KlickBackgroundComputerUseActionResponse = try await postJSON(
            path: "/v1/type_text",
            payload: request
        )
        try ensureActionSucceeded(response, route: "type_text")
        return KlickBackgroundComputerUseActionResult(
            windowID: target.windowID,
            summary: response.summary,
            ok: response.ok
        )
    }

    /// Clicks at a window-screenshot pixel coordinate via the background
    /// runtime. BCU's /v1/click "x,y" form is in the same screenshot space
    /// returned by get_window_state / captureFrontmostWindowAsJPEG — NOT
    /// global display points — so callers must point against the BCU window
    /// screenshot and pass the raw screenshot coordinate here.
    func click(at point: CGPoint, window: String, targetAppName: String? = nil, stateToken: String? = nil) async throws -> KlickBackgroundComputerUseActionResult {
        try await ensureRuntimeReady()
        KlickApplicationUsageLogStore.shared.recordApplication(
            name: targetAppName,
            bundleIdentifier: nil,
            source: "background_computer_use_click"
        )
        let request = KlickBackgroundComputerUseClickRequest(
            window: window,
            x: Double(point.x),
            y: Double(point.y),
            clickCount: 1,
            cursor: KlickBackgroundComputerUseCursorRequest(
                id: "openclicky-main",
                name: "Klick",
                color: "#38BDF8"
            ),
            imageMode: "omit",
            debug: false,
            stateToken: stateToken
        )
        let response: KlickBackgroundComputerUseActionResponse = try await postJSON(
            path: "/v1/click",
            payload: request
        )
        try ensureActionSucceeded(response, route: "click")
        return KlickBackgroundComputerUseActionResult(
            windowID: window,
            summary: response.summary,
            ok: response.ok
        )
    }

    private func ensureActionSucceeded(_ response: KlickBackgroundComputerUseActionResponse, route: String) throws {
        guard response.ok else {
            throw KlickBackgroundComputerUseError.actionFailed(route: route, summary: response.summary)
        }
    }

    private func resolveTargetWindow(appName: String?) async throws -> KlickBackgroundComputerUseWindow {
        let resolvedAppName: String
        if let appName, !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedAppName = appName
        } else if let nativeTarget = KlickComputerUseWindowEnumerator.frontmostTargetWindow(),
                  !nativeTarget.owner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedAppName = nativeTarget.owner
        } else {
            let response: KlickBackgroundComputerUseListAppsResponse = try await postJSON(
                path: "/v1/list_apps",
                payload: KlickBackgroundComputerUseEmptyRequest()
            )
            guard let frontmost = response.frontmostApp else {
                throw KlickBackgroundComputerUseError.noFrontmostApp
            }
            resolvedAppName = frontmost.name
        }

        let windowsResponse: KlickBackgroundComputerUseListWindowsResponse = try await postJSON(
            path: "/v1/list_windows",
            payload: KlickBackgroundComputerUseListWindowsRequest(app: resolvedAppName)
        )
        guard let window = windowsResponse.windows.first(where: { $0.isFocused && !$0.isMinimized && $0.isOnScreen })
            ?? windowsResponse.windows.first(where: { $0.isMain && !$0.isMinimized && $0.isOnScreen })
            ?? windowsResponse.windows.first(where: { !$0.isMinimized && $0.isOnScreen })
            ?? windowsResponse.windows.first else {
            throw KlickBackgroundComputerUseError.noWindow(appName: resolvedAppName)
        }

        return window
    }

    private func requestWindowState(windowID: String, imageMode: String) async throws -> KlickBackgroundComputerUseWindowStateResponse {
        try await postJSON(
            path: "/v1/get_window_state",
            payload: KlickBackgroundComputerUseWindowStateRequest(
                window: windowID,
                maxNodes: 6500,
                imageMode: imageMode,
                includeRawScreenshot: false,
                debug: false
            )
        )
    }

    private func runtimeBaseURL() async throws -> URL {
        try await ensureRuntimeReady()
        guard let baseURLString = status.baseURL,
              let baseURL = URL(string: baseURLString) else {
            throw KlickBackgroundComputerUseError.runtimeUnavailable(status.summary)
        }

        return baseURL
    }


    private func postJSON<Request: Encodable, Response: Decodable>(
        path: String,
        payload: Request
    ) async throws -> Response {
        let baseURL = try await runtimeBaseURL()
        let relativePath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: relativePath, relativeTo: baseURL)?.absoluteURL else {
            throw KlickBackgroundComputerUseError.runtimeUnavailable("Invalid runtime path \(path)")
        }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let httpResponse = response as? HTTPURLResponse,
               !(200..<300).contains(httpResponse.statusCode) {
                let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
                throw KlickBackgroundComputerUseError.httpError(statusCode: httpResponse.statusCode, message: message)
            }
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            status = Self.makeStatus(
                sourceRootURL: sourceRootURL,
                installedAppURL: installedAppURL,
                manifestURL: manifestURL,
                fileManager: fileManager,
                isStarting: false,
                lastErrorMessage: error.localizedDescription
            )
            throw error
        }
    }

    private static func makeStatus(
        sourceRootURL: URL,
        installedAppURL: URL,
        manifestURL: URL,
        fileManager: FileManager,
        isStarting: Bool,
        lastErrorMessage: String?
    ) -> KlickBackgroundComputerUseStatus {
        let sourceAvailable = fileManager.fileExists(atPath: sourceRootURL.path)
        let startScriptURL = sourceRootURL
            .appendingPathComponent("script", isDirectory: true)
            .appendingPathComponent("start.sh", isDirectory: false)
        let bundledAppURL = Self.bundledAppURL(in: sourceRootURL)
        let startScriptAvailable = fileManager.fileExists(atPath: startScriptURL.path)
            || fileManager.fileExists(atPath: bundledAppURL.path)
        let installedAppAvailable = fileManager.fileExists(atPath: installedAppURL.path)
            || fileManager.fileExists(atPath: bundledAppURL.path)
        let manifestExists = fileManager.fileExists(atPath: manifestURL.path)
        let manifest = manifestExists
            ? try? JSONDecoder().decode(
                KlickBackgroundComputerUseRuntimeManifest.self,
                from: Data(contentsOf: manifestURL)
            )
            : nil

        let effectiveErrorMessage = lastErrorMessage ?? Self.unsafeRuntimeMessage
        return KlickBackgroundComputerUseStatus(
            sourceRootPath: sourceRootURL.path,
            sourceAvailable: sourceAvailable,
            startScriptAvailable: startScriptAvailable,
            installedAppAvailable: installedAppAvailable,
            manifestPath: manifestURL.path,
            manifestExists: manifestExists,
            baseURL: manifest?.baseURL,
            startedAt: manifest?.startedAt,
            accessibilityGranted: manifest?.permissions.accessibility.granted,
            screenRecordingGranted: manifest?.permissions.screenRecording.granted,
            instructionsReady: manifest?.instructions.ready,
            instructionsSummary: manifest?.instructions.summary,
            isStarting: isStarting,
            lastErrorMessage: effectiveErrorMessage
        )
    }
}

nonisolated struct KlickBackgroundComputerUseActionResult: Sendable, Hashable {
    let windowID: String
    let summary: String
    let ok: Bool
}

nonisolated enum KlickBackgroundComputerUseError: Error, LocalizedError, Equatable {
    case runtimeUnavailable(String)
    case noFrontmostApp
    case noWindow(appName: String)
    case screenshotUnavailable(String)
    case actionFailed(route: String, summary: String)
    case httpError(statusCode: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .runtimeUnavailable(let status):
            return "Background Computer Use runtime is unavailable: \(status)"
        case .noFrontmostApp:
            return "Background Computer Use could not resolve the frontmost app."
        case .noWindow(let appName):
            return "Background Computer Use could not resolve a target window for \(appName)."
        case .screenshotUnavailable(let reason):
            return "Background Computer Use screenshot unavailable: \(reason)"
        case .actionFailed(let route, let summary):
            return "Background Computer Use \(route) failed: \(summary)"
        case .httpError(let statusCode, let message):
            return "Background Computer Use HTTP \(statusCode): \(message)"
        }
    }
}

private nonisolated struct KlickBackgroundComputerUseRuntimeManifest: Decodable {
    let baseURL: String
    let startedAt: String?
    let permissions: KlickBackgroundComputerUseRuntimePermissions
    let instructions: KlickBackgroundComputerUseRuntimeInstructions
}

private nonisolated struct KlickBackgroundComputerUseRuntimePermissions: Decodable {
    let accessibility: KlickBackgroundComputerUsePermission
    let screenRecording: KlickBackgroundComputerUsePermission
}

private nonisolated struct KlickBackgroundComputerUsePermission: Decodable {
    let granted: Bool
}

private nonisolated struct KlickBackgroundComputerUseRuntimeInstructions: Decodable {
    let ready: Bool
    let summary: String
}

private nonisolated struct KlickBackgroundComputerUseEmptyRequest: Encodable {}

private nonisolated struct KlickBackgroundComputerUseListAppsResponse: Decodable {
    let frontmostApp: KlickBackgroundComputerUseRunningApp?
    let runningApps: [KlickBackgroundComputerUseRunningApp]
}

private nonisolated struct KlickBackgroundComputerUseRunningApp: Decodable {
    let name: String
    let bundleID: String
    let pid: Int32
    let isFrontmost: Bool
    let onscreenWindowCount: Int
}

private nonisolated struct KlickBackgroundComputerUseListWindowsRequest: Encodable {
    let app: String
}

private nonisolated struct KlickBackgroundComputerUseListWindowsResponse: Decodable {
    let windows: [KlickBackgroundComputerUseWindow]
}

private nonisolated struct KlickBackgroundComputerUseWindow: Decodable, Sendable, Hashable {
    let windowID: String
    let title: String
    let bundleID: String
    let pid: Int32
    let isFocused: Bool
    let isMain: Bool
    let isMinimized: Bool
    let isOnScreen: Bool
}

private nonisolated struct KlickBackgroundComputerUseWindowStateRequest: Encodable {
    let window: String
    let maxNodes: Int
    let imageMode: String
    let includeRawScreenshot: Bool
    let debug: Bool
}

private nonisolated struct KlickBackgroundComputerUseWindowStateResponse: Decodable {
    let stateToken: String
    let window: KlickBackgroundComputerUseResolvedWindow
    let screenshot: KlickBackgroundComputerUseScreenshot
}

private nonisolated struct KlickBackgroundComputerUseResolvedWindow: Decodable, Sendable, Hashable {
    let windowID: String
    let title: String
    let bundleID: String
    let pid: Int32
}

private nonisolated struct KlickBackgroundComputerUseScreenshot: Decodable {
    let status: String
    let image: KlickBackgroundComputerUseScreenshotImage?
    let captureError: String?
}

private nonisolated struct KlickBackgroundComputerUseScreenshotImage: Decodable {
    let imagePath: String?
    let imageBase64: String?
    let pixelWidth: Int
    let pixelHeight: Int
}

private nonisolated struct KlickBackgroundComputerUseCursorRequest: Encodable {
    let id: String
    let name: String
    let color: String
}

private nonisolated struct KlickBackgroundComputerUsePressKeyRequest: Encodable {
    let window: String
    let key: String
    let cursor: KlickBackgroundComputerUseCursorRequest
    let imageMode: String
    let debug: Bool
    // BCU stale-coordinate guard token (H4): obtained from /v1/get_window_state
    // and echoed back so BCU can reject clicks/keys against a stale AX tree.
    let stateToken: String?
}

private nonisolated struct KlickBackgroundComputerUseTypeTextRequest: Encodable {
    let window: String
    let text: String
    let focusAssistMode: String
    let cursor: KlickBackgroundComputerUseCursorRequest
    let imageMode: String
    let debug: Bool
    let stateToken: String?

    enum CodingKeys: String, CodingKey {
        case window
        case text
        case focusAssistMode
        case cursor
        case imageMode
        case debug
        case stateToken
    }
}

private nonisolated struct KlickBackgroundComputerUseClickRequest: Encodable {
    let window: String
    let x: Double
    let y: Double
    let clickCount: Int
    let cursor: KlickBackgroundComputerUseCursorRequest
    let imageMode: String
    let debug: Bool
    let stateToken: String?
}

private nonisolated struct KlickBackgroundComputerUseActionResponse: Decodable {
    let ok: Bool
    let summary: String
}

@MainActor
enum KlickComputerUsePermissionProbe {
    static func status() -> KlickComputerUsePermissionStatus {
        KlickComputerUsePermissionStatus(
            accessibilityGranted: AXIsProcessTrusted(),
            screenRecordingGranted: WindowPositionManager.shouldTreatScreenRecordingPermissionAsGrantedForSessionLaunch(),
            skyLightKeyboardPathAvailable: KlickSkyLightEventPost.isAvailable,
            fullDiskAccessLikelyGranted: KlickMacPrivacyPermissionProbe.hasLikelyFullDiskAccess()
        )
    }
}

enum KlickPostEventAccessProbe {
    /// macOS 27.3 split Accessibility from "System & App Protection Override":
    /// AXIsProcessTrusted() can be true while posted events are dropped.
    /// CGPreflightPostEventAccess() proves the full grant ("Override System Protections").
    /// Under "Choose Apps" it stays false even for the allowed apps, and its value
    /// is fixed at launch (a grant made while Klick runs shows after a relaunch).
    static var isGranted: Bool { CGPreflightPostEventAccess() }

    static var isMacOS27_3OrLater: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3)
    }

    static func request() {
        _ = CGRequestPostEventAccess()
    }

    static var overrideSettingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    }

    enum ControlAccess: Equatable {
        case allowed
        case denied
        case unknown
    }

    /// Under "Choose Apps" macOS reports AX trust true but CGPreflightPostEventAccess()
    /// false even for the allowed apps. The target app's Accessibility element answers
    /// .apiDisabled when Klick may not control it; for an app set to Ask First the same
    /// query brings up the system alert, so only call this when Klick really wants to act.
    static func controlAccess(forPid pid: pid_t) -> ControlAccess {
        guard isMacOS27_3OrLater else { return .allowed }
        if isGranted { return .allowed }
        guard pid > 0, pid != getpid() else { return .unknown }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        var focusedElement: AnyObject?
        let error = AXUIElementCopyAttributeValue(
            element,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElement
        )
        if error == .apiDisabled { return .denied }
        if error == .success {
            if let application = NSRunningApplication(processIdentifier: pid),
               let name = application.localizedName {
                noteAllowedApp(name: name)
            }
            return .allowed
        }
        return .unknown
    }

    private static let allowedAppNamesDefaultsKey = "openClickyControlAllowedAppNames"

    /// Chosen apps Klick was allowed to control (recorded by controlAccess). Shown in Settings.
    static func allowedAppNames() -> [String] {
        UserDefaults.standard.stringArray(forKey: allowedAppNamesDefaultsKey) ?? []
    }

    private static func noteAllowedApp(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var names = allowedAppNames()
        guard !names.contains(trimmed) else { return }
        names.append(trimmed)
        if names.count > 30 { names.removeFirst(names.count - 30) }
        UserDefaults.standard.set(names, forKey: allowedAppNamesDefaultsKey)
    }
}

enum KlickMacPrivacyPermissionProbe {
    static let fullDiskAccessSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    static let automationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
    static let systemEventsBundleIdentifier = "com.apple.systemevents"

    static func hasSystemEventsAutomationPermission(prompt: Bool = false) -> Bool {
        hasAppleEventsAutomationPermission(
            targetBundleIdentifier: systemEventsBundleIdentifier,
            prompt: prompt
        )
    }

    static func hasAppleEventsAutomationPermission(targetBundleIdentifier: String, prompt: Bool = false) -> Bool {
        // Avoid noisy non-prompt probes for targets that are not running. On
        // macOS, even System Events can emit repeated AEDeterminePermission...
        // procNotFound diagnostics when probed from the refresh timer before it
        // is launched. Explicit request flows still pass prompt: true below.
        if !prompt,
           NSRunningApplication.runningApplications(withBundleIdentifier: targetBundleIdentifier).isEmpty {
            return false
        }

        let target = NSAppleEventDescriptor(bundleIdentifier: targetBundleIdentifier)
        guard let targetDescriptor = target.aeDesc else { return false }
        let status = AEDeterminePermissionToAutomateTarget(
            targetDescriptor,
            typeWildCard,
            typeWildCard,
            prompt
        )
        return status == noErr
    }

    static func hasLikelyFullDiskAccess(fileManager: FileManager = .default) -> Bool {
        let home = fileManager.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("Library/Messages/chat.db"),
            home.appendingPathComponent("Library/Safari/History.db"),
            home.appendingPathComponent("Library/Mail", isDirectory: true)
        ]

        for candidate in candidates where fileManager.fileExists(atPath: candidate.path) {
            if canReadProtectedItem(candidate, fileManager: fileManager) {
                return true
            }
        }

        return false
    }

    private static func canReadProtectedItem(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return false
        }

        if isDirectory.boolValue {
            return (try? fileManager.contentsOfDirectory(atPath: url.path)) != nil
        }

        guard let handle = FileHandle(forReadingAtPath: url.path) else {
            return false
        }
        try? handle.close()
        return true
    }
}

enum KlickComputerUseAppEnumerator {
    static func apps() -> [KlickComputerUseAppInfo] {
        var byBundleId: [String: KlickComputerUseAppInfo] = [:]
        var entries: [KlickComputerUseAppInfo] = []

        func record(_ info: KlickComputerUseAppInfo) {
            if let bundleId = info.bundleId, !bundleId.isEmpty {
                if byBundleId[bundleId] != nil { return }
                byBundleId[bundleId] = info
            }
            entries.append(info)
        }

        var seenPids = Set<Int32>()
        if let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] {
            for window in windows {
                guard let rawPid = window[kCGWindowOwnerPID as String] as? Int,
                      let pid = Int32(exactly: rawPid),
                      !seenPids.contains(pid),
                      let app = NSRunningApplication(processIdentifier: pid),
                      app.activationPolicy == .regular else {
                    continue
                }
                seenPids.insert(pid)
                record(runningInfo(app))
            }
        }

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let pid = app.processIdentifier
            guard !seenPids.contains(pid) else { continue }
            seenPids.insert(pid)
            record(runningInfo(app))
        }

        for installed in installedApps() {
            if let bundleId = installed.bundleId, byBundleId[bundleId] != nil {
                continue
            }
            record(installed)
        }

        return entries
    }

    private static func runningInfo(_ app: NSRunningApplication) -> KlickComputerUseAppInfo {
        KlickComputerUseAppInfo(
            pid: app.processIdentifier,
            bundleId: app.bundleIdentifier,
            name: app.localizedName ?? "",
            running: true,
            active: app.isActive
        )
    }

    private static func installedApps() -> [KlickComputerUseAppInfo] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        let roots = [
            "/Applications",
            "/Applications/Utilities",
            "\(home)/Applications",
            "\(home)/Applications/Chrome Apps.localized",
            "/System/Applications",
            "/System/Applications/Utilities"
        ]

        return roots.flatMap { root -> [KlickComputerUseAppInfo] in
            guard let children = try? fileManager.contentsOfDirectory(atPath: root) else { return [] }
            return children.compactMap { child in
                guard child.hasSuffix(".app") else { return nil }
                return infoFromBundle(at: "\(root)/\(child)")
            }
        }
    }

    private static func infoFromBundle(at path: String) -> KlickComputerUseAppInfo? {
        guard let bundle = Bundle(path: path), let bundleId = bundle.bundleIdentifier else { return nil }
        let name = (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle.infoDictionary?["CFBundleName"] as? String)
            ?? bundle.bundleURL.deletingPathExtension().lastPathComponent

        return KlickComputerUseAppInfo(
            pid: 0,
            bundleId: bundleId,
            name: name,
            running: false,
            active: false
        )
    }
}

enum KlickComputerUseWindowEnumerator {
    static func visibleWindows() -> [KlickComputerUseWindowInfo] {
        enumerate(options: [.optionOnScreenOnly, .excludeDesktopElements])
    }

    static func allWindows() -> [KlickComputerUseWindowInfo] {
        enumerate(options: [.excludeDesktopElements])
    }

    static func frontmostTargetWindow(from windows: [KlickComputerUseWindowInfo]? = nil) -> KlickComputerUseWindowInfo? {
        let ownBundleIdentifier = Bundle.main.bundleIdentifier
        let frontmostBundleIdentifier = KlickInputFocusReturn.contextApp.bundleIdentifier
        let ownAppIsFrontmost = ownBundleIdentifier != nil && frontmostBundleIdentifier == ownBundleIdentifier
        let candidates = (windows ?? visibleWindows())
            .filter { $0.isOnScreen && $0.layer == 0 && $0.bounds.width > 100 && $0.bounds.height > 80 }
            .filter { window in
                guard let app = NSRunningApplication(processIdentifier: window.pid) else { return true }
                guard app.bundleIdentifier == ownBundleIdentifier else { return true }
                guard ownAppIsFrontmost else { return false }
                if let nsWindow = NSApp.windows.first(where: { $0.windowNumber == Int(window.id) }), nsWindow.ignoresMouseEvents {
                    return false
                }
                return true
            }

        if let frontmostBundleIdentifier {
            let focusedCandidates = candidates.filter { window in
                NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier == frontmostBundleIdentifier
            }
            if let focused = focusedCandidates.max(by: { $0.zIndex < $1.zIndex }) {
                return focused
            }
        }

        return candidates.max(by: { $0.zIndex < $1.zIndex })
    }

    private static func enumerate(options: CGWindowListOption) -> [KlickComputerUseWindowInfo] {
        guard let rawWindows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        let total = rawWindows.count
        return rawWindows.enumerated().compactMap { index, entry in
            parse(entry, zIndex: total - index)
        }
    }

    private static func parse(_ entry: [String: Any], zIndex: Int) -> KlickComputerUseWindowInfo? {
        guard let id = entry[kCGWindowNumber as String] as? Int,
              let pidValue = entry[kCGWindowOwnerPID as String] as? Int,
              let pid = Int32(exactly: pidValue),
              let boundsDictionary = entry[kCGWindowBounds as String] as? [String: Double] else {
            return nil
        }

        let bounds = KlickComputerUseWindowBounds(
            x: boundsDictionary["X"] ?? 0,
            y: boundsDictionary["Y"] ?? 0,
            width: boundsDictionary["Width"] ?? 0,
            height: boundsDictionary["Height"] ?? 0
        )

        return KlickComputerUseWindowInfo(
            id: id,
            pid: pid,
            owner: entry[kCGWindowOwnerName as String] as? String ?? "",
            name: entry[kCGWindowName as String] as? String ?? "",
            bounds: bounds,
            zIndex: zIndex,
            isOnScreen: entry[kCGWindowIsOnscreen as String] as? Bool ?? false,
            layer: entry[kCGWindowLayer as String] as? Int ?? 0
        )
    }
}

enum KlickComputerUseWindowCaptureUtility {
    @MainActor
    static func capture(window targetWindow: KlickComputerUseWindowInfo) async throws -> KlickComputerUseWindowCapture {
        let content = try await CompanionScreenCaptureUtility.currentShareableContent()
        guard let screenCaptureWindow = content.windows.first(where: { Int($0.windowID) == targetWindow.id }) else {
            throw KlickComputerUseError.windowCaptureUnavailable
        }

        let configuration = SCStreamConfiguration()
        let maxDimension = 1280
        let windowWidth = max(1, Int(screenCaptureWindow.frame.width))
        let windowHeight = max(1, Int(screenCaptureWindow.frame.height))
        let aspectRatio = CGFloat(windowWidth) / CGFloat(windowHeight)

        if windowWidth >= windowHeight {
            configuration.width = maxDimension
            configuration.height = max(1, Int(CGFloat(maxDimension) / aspectRatio))
        } else {
            configuration.height = maxDimension
            configuration.width = max(1, Int(CGFloat(maxDimension) * aspectRatio))
        }

        let filter = SCContentFilter(desktopIndependentWindow: screenCaptureWindow)
        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        guard let imageData = NSBitmapImageRep(cgImage: cgImage)
            .representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else {
            throw KlickComputerUseError.imageEncodingFailed
        }

        return KlickComputerUseWindowCapture(
            imageData: imageData,
            window: targetWindow,
            screenshotWidthInPixels: cgImage.width,
            screenshotHeightInPixels: cgImage.height
        )
    }
}

enum KlickComputerUseKeyboardInput {
    static func press(_ key: String, modifiers: [String] = [], toPid pid: pid_t? = nil) throws {
        guard let code = virtualKeyCode(for: key) else {
            throw KlickComputerUseError.unknownKey(key)
        }
        let flags = modifierMask(for: modifiers)
        try sendKey(code: code, down: true, flags: flags, toPid: pid)
        try sendKey(code: code, down: false, flags: flags, toPid: pid)
    }

    static func typeCharacters(_ text: String, delayMilliseconds: Int = 30, toPid pid: pid_t? = nil) throws {
        let clampedDelay = max(0, min(200, delayMilliseconds))
        for character in text {
            try sendUnicodeCharacter(character, toPid: pid)
            if clampedDelay > 0 {
                usleep(UInt32(clampedDelay) * 1_000)
            }
        }
    }

    private static func sendKey(code: Int, down: Bool, flags: CGEventFlags, toPid pid: pid_t?) throws {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down) else {
            throw KlickComputerUseError.eventCreationFailed("code=\(code) down=\(down)")
        }
        event.flags = flags
        try post(event, toPid: pid)
    }

    private static func sendUnicodeCharacter(_ character: Character, toPid pid: pid_t?) throws {
        let utf16 = Array(String(character).utf16)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: keyDown) else {
                throw KlickComputerUseError.eventCreationFailed("unicode character \"\(character)\" down=\(keyDown)")
            }
            utf16.withUnsafeBufferPointer { buffer in
                if let baseAddress = buffer.baseAddress {
                    event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: baseAddress)
                }
            }
            try post(event, toPid: pid)
        }
    }

    private static func post(_ event: CGEvent, toPid pid: pid_t?) throws {
        if let pid {
            if !KlickSkyLightEventPost.postToPid(pid, event: event) {
                event.postToPid(pid)
            }
        } else {
            if KlickPostEventAccessProbe.isMacOS27_3OrLater,
               !KlickPostEventAccessProbe.isGranted,
               let frontmost = NSWorkspace.shared.frontmostApplication,
               frontmost.processIdentifier != getpid(),
               KlickPostEventAccessProbe.controlAccess(forPid: frontmost.processIdentifier) == .denied {
                throw KlickComputerUseError.postEventAccessDenied
            }
            event.post(tap: .cghidEventTap)
        }
    }

    private static func modifierMask(for modifiers: [String]) -> CGEventFlags {
        var mask: CGEventFlags = []
        for modifier in modifiers {
            switch modifier.lowercased() {
            case "cmd", "command": mask.insert(.maskCommand)
            case "shift": mask.insert(.maskShift)
            case "option", "alt": mask.insert(.maskAlternate)
            case "ctrl", "control": mask.insert(.maskControl)
            case "fn": mask.insert(.maskSecondaryFn)
            default: break
            }
        }
        return mask
    }

    private static func virtualKeyCode(for name: String) -> Int? {
        let lowercasedName = name.lowercased()
        if let named = namedKeys[lowercasedName] { return named }
        guard lowercasedName.count == 1, let first = lowercasedName.first else { return nil }
        if let letter = letterKeys[first] { return letter }
        if let digit = digitKeys[first] { return digit }
        return nil
    }

    private static let namedKeys: [String: Int] = [
        "return": 0x24, "enter": 0x24,
        "tab": 0x30,
        "space": 0x31,
        "delete": 0x33, "backspace": 0x33,
        "forwarddelete": 0x75, "del": 0x75,
        "escape": 0x35, "esc": 0x35,
        "left": 0x7B, "leftarrow": 0x7B,
        "right": 0x7C, "rightarrow": 0x7C,
        "down": 0x7D, "downarrow": 0x7D,
        "up": 0x7E, "uparrow": 0x7E,
        "home": 0x73, "end": 0x77,
        "pageup": 0x74, "pagedown": 0x79,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76,
        "f5": 0x60, "f6": 0x61, "f7": 0x62, "f8": 0x64,
        "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F
    ]

    private static let letterKeys: [Character: Int] = [
        "a": 0x00, "b": 0x0B, "c": 0x08, "d": 0x02, "e": 0x0E, "f": 0x03,
        "g": 0x05, "h": 0x04, "i": 0x22, "j": 0x26, "k": 0x28, "l": 0x25,
        "m": 0x2E, "n": 0x2D, "o": 0x1F, "p": 0x23, "q": 0x0C, "r": 0x0F,
        "s": 0x01, "t": 0x11, "u": 0x20, "v": 0x09, "w": 0x0D, "x": 0x07,
        "y": 0x10, "z": 0x06
    ]

    private static let digitKeys: [Character: Int] = [
        "0": 0x1D, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15,
        "5": 0x17, "6": 0x16, "7": 0x1A, "8": 0x1C, "9": 0x19
    ]
}

enum KlickComputerUseMouseInput {
    static func leftClick(at point: CGPoint) throws {
        // M9: clamp an off-screen point to the nearest screen before converting,
        // instead of returning an unconverted AppKit point (wrong-Y) to a CGEvent
        // — which previously landed an intended-but-off-screen click at an
        // unrelated on-screen location. Now we find the nearest screen, clamp
        // into its frame, and convert. If no screen exists at all, we throw.
        let clampedPoint = Self.clampToNearestScreen(point)
        let quartzPoint = try Self.quartzPoint(fromAppKitPoint: clampedPoint)
        try ensureCanPostMouseEvent(atQuartzPoint: quartzPoint)
        activateAppUnderPointIfNeeded(atQuartzPoint: quartzPoint)
        try postMouseEvent(type: .mouseMoved, at: quartzPoint)
        try postMouseEvent(type: .leftMouseDown, at: quartzPoint)
        usleep(35_000)
        try postMouseEvent(type: .leftMouseUp, at: quartzPoint)
    }

    static func rightClick(at point: CGPoint) throws {
        let clampedPoint = Self.clampToNearestScreen(point)
        let quartzPoint = try Self.quartzPoint(fromAppKitPoint: clampedPoint)
        try ensureCanPostMouseEvent(atQuartzPoint: quartzPoint)
        activateAppUnderPointIfNeeded(atQuartzPoint: quartzPoint)
        try postMouseEvent(type: .mouseMoved, at: quartzPoint)
        try postMouseEvent(type: .rightMouseDown, at: quartzPoint, mouseButton: .right)
        usleep(35_000)
        try postMouseEvent(type: .rightMouseUp, at: quartzPoint, mouseButton: .right)
    }

    static func doubleClick(at point: CGPoint) throws {
        let clampedPoint = Self.clampToNearestScreen(point)
        let quartzPoint = try Self.quartzPoint(fromAppKitPoint: clampedPoint)
        try ensureCanPostMouseEvent(atQuartzPoint: quartzPoint)
        activateAppUnderPointIfNeeded(atQuartzPoint: quartzPoint)
        try postMouseEvent(type: .mouseMoved, at: quartzPoint)
        try postMouseEvent(type: .leftMouseDown, at: quartzPoint)
        usleep(20_000)
        try postMouseEvent(type: .leftMouseUp, at: quartzPoint)
        usleep(40_000)
        guard let secondDown = CGEvent(
            mouseEventSource: nil,
            mouseType: .leftMouseDown,
            mouseCursorPosition: quartzPoint,
            mouseButton: .left
        ) else {
            throw KlickComputerUseError.eventCreationFailed("mouse \(CGEventType.leftMouseDown.rawValue) at \(Int(quartzPoint.x)),\(Int(quartzPoint.y))")
        }
        secondDown.setIntegerValueField(.mouseEventClickState, value: 2)
        secondDown.post(tap: .cghidEventTap)
        usleep(20_000)
        guard let secondUp = CGEvent(
            mouseEventSource: nil,
            mouseType: .leftMouseUp,
            mouseCursorPosition: quartzPoint,
            mouseButton: .left
        ) else {
            throw KlickComputerUseError.eventCreationFailed("mouse \(CGEventType.leftMouseUp.rawValue) at \(Int(quartzPoint.x)),\(Int(quartzPoint.y))")
        }
        secondUp.setIntegerValueField(.mouseEventClickState, value: 2)
        secondUp.post(tap: .cghidEventTap)
    }

    static func drag(from start: CGPoint, to end: CGPoint, durationMilliseconds: Int = 300) throws {
        let clampedStart = Self.clampToNearestScreen(start)
        let clampedEnd = Self.clampToNearestScreen(end)
        let quartzStart = try Self.quartzPoint(fromAppKitPoint: clampedStart)
        let quartzEnd = try Self.quartzPoint(fromAppKitPoint: clampedEnd)
        try ensureCanPostMouseEvent(atQuartzPoint: quartzStart)
        activateAppUnderPointIfNeeded(atQuartzPoint: quartzStart)
        try postMouseEvent(type: .mouseMoved, at: quartzStart)
        try postMouseEvent(type: .leftMouseDown, at: quartzStart)

        let steps = 12
        let clampedDuration = max(80, min(2000, durationMilliseconds))
        let stepDelayMs = max(5, clampedDuration / steps)
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            let interpolated = CGPoint(
                x: quartzStart.x + (quartzEnd.x - quartzStart.x) * progress,
                y: quartzStart.y + (quartzEnd.y - quartzStart.y) * progress
            )
            usleep(UInt32(stepDelayMs) * 1_000)
            try postMouseEvent(type: .leftMouseDragged, at: interpolated)
        }

        try postMouseEvent(type: .leftMouseUp, at: quartzEnd)
    }

    static func scroll(at point: CGPoint, deltaY: Int32, deltaX: Int32 = 0) throws {
        let clampedPoint = Self.clampToNearestScreen(point)
        let quartzPoint = try Self.quartzPoint(fromAppKitPoint: clampedPoint)
        try ensureCanPostMouseEvent(atQuartzPoint: quartzPoint)
        try postMouseEvent(type: .mouseMoved, at: quartzPoint)

        let clampedDeltaY = max(-2000, min(2000, deltaY))
        let clampedDeltaX = max(-2000, min(2000, deltaX))
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: clampedDeltaY,
            wheel2: clampedDeltaX,
            wheel3: 0
        ) else {
            throw KlickComputerUseError.eventCreationFailed("scroll at \(Int(quartzPoint.x)),\(Int(quartzPoint.y))")
        }
        event.location = quartzPoint
        event.post(tap: .cghidEventTap)
    }

    private static func ensureCanPostMouseEvent(atQuartzPoint point: CGPoint) throws {
        if KlickPostEventAccessProbe.isMacOS27_3OrLater,
           !KlickPostEventAccessProbe.isGranted,
           let ownerPid = windowOwnerPid(atQuartzPoint: point),
           ownerPid != getpid(),
           KlickPostEventAccessProbe.controlAccess(forPid: ownerPid) == .denied {
            throw KlickComputerUseError.postEventAccessDenied
        }
    }

    private static func activateAppUnderPointIfNeeded(atQuartzPoint point: CGPoint) {
        guard let ownerPid = windowOwnerPid(atQuartzPoint: point),
              ownerPid != getpid(),
              ownerPid != NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let app = NSRunningApplication(processIdentifier: ownerPid) else {
            return
        }
        _ = app.activate(options: [.activateIgnoringOtherApps])
        usleep(120_000)
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "internal",
            event: "native_cua.click_activation",
            fields: [
                "app": app.localizedName ?? "",
                "pid": Int(ownerPid)
            ]
        )
    }

    /// Owning app of the frontmost window under a Quartz point (top-left origin).
    private static func windowOwnerPid(atQuartzPoint point: CGPoint) -> pid_t? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        let ownPid = getpid()
        for window in windows {
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0,
                  let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid != ownPid,
                  let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary),
                  bounds.contains(point) else {
                continue
            }
            return pid
        }
        return nil
    }

    /// Clamp a point to the nearest screen's frame (used when a model-derived
    /// coordinate lands in a gap between displays or outside the desktop union).
    private static func clampToNearestScreen(_ point: CGPoint) -> CGPoint {
        if NSScreen.screens.contains(where: { $0.frame.contains(point) }) {
            return point
        }
        let nearest = NSScreen.screens.min(by: { lhs, rhs in
            Self.distance(from: point, to: lhs.frame) < Self.distance(from: point, to: rhs.frame)
        })
        guard let frame = nearest?.frame else { return point }
        // CGRect.contains is half-open [minX, maxX) x [minY, maxY), so clamp
        // strictly inside maxX/maxY so quartzPoint(fromAppKitPoint:) matches it.
        let maxX = frame.width > 1 ? frame.maxX - 1 : frame.minX
        let maxY = frame.height > 1 ? frame.maxY - 1 : frame.minY
        return CGPoint(
            x: min(max(point.x, frame.minX), maxX),
            y: min(max(point.y, frame.minY), maxY)
        )
    }

    private static func distance(from point: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return (dx * dx) + (dy * dy)
    }

    private static func quartzPoint(fromAppKitPoint point: CGPoint) throws -> CGPoint {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            // After clamping this should not happen unless there are no screens
            // at all (headless / display sleep). Throw rather than hand an
            // unconverted AppKit point (wrong Y axis) to CGEvent.
            throw KlickComputerUseError.eventCreationFailed("click target is off-screen and no display is available")
        }

        let appKitFrame = screen.frame
        let quartzFrame = CGDisplayBounds(displayID)
        let localX = point.x - appKitFrame.origin.x
        let localYFromTop = appKitFrame.maxY - point.y
        return CGPoint(
            x: quartzFrame.origin.x + localX,
            y: quartzFrame.origin.y + localYFromTop
        )
    }

    private static func postMouseEvent(type: CGEventType, at point: CGPoint, mouseButton: CGMouseButton = .left) throws {
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: mouseButton
        ) else {
            throw KlickComputerUseError.eventCreationFailed("mouse \(type.rawValue) at \(Int(point.x)),\(Int(point.y))")
        }
        event.post(tap: .cghidEventTap)
    }
}

enum KlickSkyLightEventPost {
    private typealias PostToPidFn = @convention(c) (pid_t, CGEvent) -> Void
    private typealias SetAuthMessageFn = @convention(c) (CGEvent, AnyObject) -> Void
    private typealias FactoryMsgSendFn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer, Int32, UInt32) -> AnyObject?

    private struct Resolved {
        let postToPid: PostToPidFn
        let setAuthMessage: SetAuthMessageFn
        let msgSendFactory: FactoryMsgSendFn
        let messageClass: AnyClass
        let factorySelector: Selector
    }

    private static let resolved: Resolved? = {
        _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

        func resolve<T>(_ name: String, as _: T.Type) -> T? {
            guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }

        guard let postToPid = resolve("SLEventPostToPid", as: PostToPidFn.self),
              let setAuthMessage = resolve("SLEventSetAuthenticationMessage", as: SetAuthMessageFn.self),
              let msgSendFactory = resolve("objc_msgSend", as: FactoryMsgSendFn.self),
              let messageClass = NSClassFromString("SLSEventAuthenticationMessage") else {
            return nil
        }

        return Resolved(
            postToPid: postToPid,
            setAuthMessage: setAuthMessage,
            msgSendFactory: msgSendFactory,
            messageClass: messageClass,
            factorySelector: NSSelectorFromString("messageWithEventRecord:pid:version:")
        )
    }()

    static var isAvailable: Bool { resolved != nil }

    @discardableResult
    static func postToPid(_ pid: pid_t, event: CGEvent) -> Bool {
        guard let resolved else { return false }

        if let record = extractEventRecord(from: event),
           let message = resolved.msgSendFactory(
            resolved.messageClass as AnyObject,
            resolved.factorySelector,
            record,
            pid,
            0
           ) {
            resolved.setAuthMessage(event, message)
        }

        resolved.postToPid(pid, event)
        return true
    }

    private static func extractEventRecord(from event: CGEvent) -> UnsafeMutableRawPointer? {
        let base = Unmanaged.passUnretained(event).toOpaque()
        for offset in [24, 32, 16] {
            let slot = base.advanced(by: offset).assumingMemoryBound(to: UnsafeMutableRawPointer?.self)
            if let record = slot.pointee { return record }
        }
        return nil
    }
}

@MainActor
enum KlickAccessibilitySnapshot {
    struct Element {
        let ref: String
        let role: String
        let title: String
        let value: String
        let isEnabled: Bool
        let frame: CGRect
        let element: AXUIElement
        let isInWebContent: Bool
        let isTabElement: Bool
    }

    struct Snapshot {
        let elements: [Element]
        let promptText: String
        let contentSignature: String
        let webContentSignature: String
    }

    struct ContentSettleResult {
        let changed: Bool
        let waitedMs: Int
        let polls: Int
    }

    nonisolated static let defaultMaxPromptLines = 200

    private static let chromiumBrowserBundleIdentifiers: Set<String> = [
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.google.chrome.beta",
        "com.google.chrome.dev",
        "org.chromium.chromium",
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.brave.browser.nightly",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.beta",
        "com.microsoft.edgemac.dev",
        "com.microsoft.edgemac.canary",
        "com.vivaldi.vivaldi",
        "com.vivaldi.vivaldi.snapshot",
        "com.operasoftware.opera",
        "com.operasoftware.operagx",
        "com.operasoftware.operabeta"
    ]

    private static func deterministicSignature(for elements: [Element]) -> String {
        guard !elements.isEmpty else { return "" }
        var hash: UInt64 = 14695981039346656037
        let prime: UInt64 = 1099511628211
        for element in elements {
            let line = "\(element.role)|\(element.title)|\(element.value)|\(Int(element.frame.origin.x.rounded())),\(Int(element.frame.origin.y.rounded())),\(Int(element.frame.width.rounded())),\(Int(element.frame.height.rounded()))\n"
            for byte in line.utf8 {
                hash ^= UInt64(byte)
                hash &*= prime
            }
        }
        return String(format: "%016llx", hash)
    }

    static func isChromiumBasedBrowser(pid: pid_t) -> Bool {
        guard pid > 0, let app = NSRunningApplication(processIdentifier: pid) else {
            return false
        }
        if let bundleID = app.bundleIdentifier?.lowercased() {
            if chromiumBrowserBundleIdentifiers.contains(bundleID) {
                return true
            }
            if bundleID.contains("egolite") || bundleID.contains("ego.lite") {
                return true
            }
        }
        if let localizedName = app.localizedName?.lowercased() {
            if localizedName.contains("ego(lite)") || localizedName.contains("ego lite") || localizedName.contains("egolite") {
                return true
            }
        }
        if let bundleURL = app.bundleURL {
            let frameworksURL = bundleURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
            let cefPath = frameworksURL.appendingPathComponent("Chromium Embedded Framework.framework").path
            if FileManager.default.fileExists(atPath: cefPath) {
                return true
            }
            let electronPath = frameworksURL.appendingPathComponent("Electron Framework.framework").path
            if FileManager.default.fileExists(atPath: electronPath) {
                return true
            }
        }
        return false
    }

    static func isTabSwitchShortcut(key: String, modifiers: [String]) -> Bool {
        let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedKey.isEmpty else { return false }
        var hasCommand = false
        var hasControl = false
        var hasShift = false
        var hasOption = false
        for rawModifier in modifiers {
            switch rawModifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "command", "cmd":
                hasCommand = true
            case "control", "ctrl":
                hasControl = true
            case "shift":
                hasShift = true
            case "option", "alt":
                hasOption = true
            default:
                break
            }
        }
        if hasControl && !hasCommand && !hasOption && normalizedKey == "tab" {
            return true
        }
        if hasCommand && !hasControl && !hasOption && !hasShift {
            if normalizedKey == "t" || normalizedKey == "w" {
                return true
            }
            if normalizedKey.count == 1, let first = normalizedKey.first, first >= "1" && first <= "9" {
                return true
            }
        }
        if hasCommand && !hasControl && (hasShift != hasOption) && (normalizedKey == "[" || normalizedKey == "]") {
            return true
        }
        return false
    }

    private struct ContentSettleTracker {
        let compareWeb: Bool
        let baseline: String
        let quietSeconds: Double
        var changed = false
        var latestSignature: String
        var lastChangeTime: CFAbsoluteTime?
        var polls = 0

        init(previousWebSignature: String, previousContentSignature: String, quietMilliseconds: Int) {
            self.compareWeb = !previousWebSignature.isEmpty
            self.baseline = self.compareWeb ? previousWebSignature : previousContentSignature
            self.latestSignature = self.baseline
            self.quietSeconds = Double(max(0, quietMilliseconds)) / 1000.0
        }

        mutating func recordPoll(snapshot: Snapshot?, at now: CFAbsoluteTime) -> Bool {
            polls += 1
            var pollHadSignature = false

            if let snapshot {
                let currentSignature = compareWeb ? snapshot.webContentSignature : snapshot.contentSignature
                if !currentSignature.isEmpty {
                    pollHadSignature = true
                    if !changed {
                        if currentSignature != baseline {
                            changed = true
                            latestSignature = currentSignature
                            lastChangeTime = now
                        }
                    } else if currentSignature != latestSignature {
                        latestSignature = currentSignature
                        lastChangeTime = now
                    }
                }
            }

            if changed, pollHadSignature, let lastChangeTime, (now - lastChangeTime) >= quietSeconds {
                return true
            }
            return false
        }
    }

    static func waitForWebContentToChangeAndSettle(
        forPid pid: pid_t,
        targetWindowFrame: CGRect?,
        previousWebSignature: String,
        previousContentSignature: String,
        maxWaitMilliseconds: Int = 2500,
        quietMilliseconds: Int = 250,
        pollMilliseconds: Int = 80
    ) async -> ContentSettleResult {
        let startTime = CFAbsoluteTimeGetCurrent()
        let maxWaitSeconds = Double(max(0, maxWaitMilliseconds)) / 1000.0
        let pollMs = max(20, pollMilliseconds)
        let deadline = startTime + maxWaitSeconds
        var tracker = ContentSettleTracker(
            previousWebSignature: previousWebSignature,
            previousContentSignature: previousContentSignature,
            quietMilliseconds: quietMilliseconds
        )

        while CFAbsoluteTimeGetCurrent() < deadline {
            try? await Task.sleep(nanoseconds: UInt64(pollMs) * 1_000_000)
            let snapshot = build(forPid: pid, maxElements: 80, targetWindowFrame: targetWindowFrame)
            if tracker.recordPoll(snapshot: snapshot, at: CFAbsoluteTimeGetCurrent()) {
                break
            }
        }

        let waitedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0).rounded())
        return ContentSettleResult(changed: tracker.changed, waitedMs: waitedMs, polls: tracker.polls)
    }

    private static func waitForContentToChangeAndSettleSync(
        forPid pid: pid_t,
        targetWindowFrame: CGRect?,
        previousWebSignature: String,
        previousContentSignature: String,
        maxWaitMilliseconds: Int = 600,
        quietMilliseconds: Int = 150,
        pollMilliseconds: Int = 80
    ) -> ContentSettleResult {
        let startTime = CFAbsoluteTimeGetCurrent()
        let maxWaitSeconds = Double(max(0, maxWaitMilliseconds)) / 1000.0
        let pollMs = max(20, min(1000, pollMilliseconds))
        let deadline = startTime + maxWaitSeconds
        var tracker = ContentSettleTracker(
            previousWebSignature: previousWebSignature,
            previousContentSignature: previousContentSignature,
            quietMilliseconds: quietMilliseconds
        )

        while CFAbsoluteTimeGetCurrent() < deadline {
            usleep(useconds_t(pollMs) * 1_000)
            let snapshot = build(forPid: pid, maxElements: 80, targetWindowFrame: targetWindowFrame)
            if tracker.recordPoll(snapshot: snapshot, at: CFAbsoluteTimeGetCurrent()) {
                break
            }
        }

        let waitedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0).rounded())
        return ContentSettleResult(changed: tracker.changed, waitedMs: waitedMs, polls: tracker.polls)
    }

    static func appKitFrame(from bounds: KlickComputerUseWindowBounds) -> CGRect {
        CGRect(
            x: CGFloat(bounds.x),
            y: globalAppKitY(fromAXY: CGFloat(bounds.y), height: CGFloat(bounds.height)),
            width: CGFloat(bounds.width),
            height: CGFloat(bounds.height)
        )
    }

    private static let toolbarTextEntryRoles: Set<String> = [
        "AXTextField", "AXComboBox", "AXSearchField"
    ]

    private static func isInToolbarArea(_ frame: CGRect, windowFrame: CGRect?) -> Bool {
        guard let windowFrame, windowFrame.height > 0 else { return false }
        let toolbarBandHeight = min(CGFloat(160), windowFrame.height)
        return frame.midY >= windowFrame.maxY - toolbarBandHeight && frame.maxY <= windowFrame.maxY + 4
    }

    static func build(
        forPid pid: pid_t,
        maxDepth: Int = 12,
        maxElements: Int = 200,
        maxPromptLines: Int = KlickAccessibilitySnapshot.defaultMaxPromptLines,
        targetWindowFrame: CGRect? = nil
    ) -> Snapshot? {
        guard AXIsProcessTrusted(), pid > 0, maxDepth >= 0, maxElements > 0, maxPromptLines > 0 else {
            return nil
        }

        let appElement = AXUIElementCreateApplication(pid)
        let allWindows = axWindows(appElement)
        let windows: [AXUIElement]
        if let targetWindowFrame {
            let matchingWindows = allWindows.filter { window in
                guard let frame = axFrameInAppKitCoordinates(window) else { return false }
                return abs(frame.origin.x - targetWindowFrame.origin.x) <= 8
                    && abs(frame.origin.y - targetWindowFrame.origin.y) <= 8
                    && abs(frame.width - targetWindowFrame.width) <= 8
                    && abs(frame.height - targetWindowFrame.height) <= 8
            }
            windows = matchingWindows.isEmpty ? allWindows : matchingWindows
        } else {
            windows = allWindows
        }
        guard !windows.isEmpty else { return nil }

        let elementLimit = min(maxElements, maxPromptLines)
        let maxVisitedNodes = max(elementLimit * 15, 2000)

        var queue: [(element: AXUIElement, depth: Int, inWebContent: Bool, inTabGroup: Bool, inToolbar: Bool, windowFrame: CGRect?)] = windows.map {
            ($0, 0, false, false, false, axFrameInAppKitCoordinates($0) ?? targetWindowFrame)
        }
        var head = 0
        var visited = 0
        var elements: [Element] = []
        elements.reserveCapacity(min(elementLimit, 64))

        while head < queue.count, elements.count < elementLimit, visited < maxVisitedNodes {
            let (current, depth, inheritedInWebContent, inheritedInTabGroup, inheritedInToolbar, windowFrame) = queue[head]
            head += 1
            visited += 1

            let role = axString(current, attribute: kAXRoleAttribute as String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isInWebContent = inheritedInWebContent || role == "AXWebArea"
            let isInTabGroup = inheritedInTabGroup || role == "AXTabGroup"
            let isTabElement = inheritedInTabGroup || role == "AXTab" || role == "AXTabGroup"
            let isInToolbar = inheritedInToolbar || role == "AXToolbar"

            if !role.isEmpty,
               let frame = axFrameInAppKitCoordinates(current) {
                let rawValue = axString(current, attribute: kAXValueAttribute as String) ?? ""
                let title: String?
                if let label = axLabel(current, cachedValue: rawValue) {
                    title = label
                } else if toolbarTextEntryRoles.contains(role),
                          isInToolbar || isInToolbarArea(frame, windowFrame: windowFrame) {
                    let roleDescription = axString(current, attribute: kAXRoleDescriptionAttribute as String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    title = roleDescription.isEmpty ? "address bar" : roleDescription
                } else {
                    title = nil
                }
                if let title {
                    var isEnabled = true
                    var enabledValue: CFTypeRef?
                    if AXUIElementCopyAttributeValue(current, kAXEnabledAttribute as CFString, &enabledValue) == .success,
                       let enabledValue,
                       CFGetTypeID(enabledValue) == CFBooleanGetTypeID() {
                        isEnabled = CFBooleanGetValue(enabledValue as! CFBoolean)
                    }
                    let ref = "r\(elements.count + 1)"
                    elements.append(
                        Element(
                            ref: ref,
                            role: role,
                            title: title,
                            value: rawValue,
                            isEnabled: isEnabled,
                            frame: frame,
                            element: current,
                            isInWebContent: isInWebContent,
                            isTabElement: isTabElement
                        )
                    )
                }
            }

            if depth < maxDepth, elements.count < elementLimit {
                var children = axChildren(current)
                if depth == 0 {
                    var toolbarRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(current, "AXToolbar" as CFString, &toolbarRef) == .success,
                       let toolbarRef,
                       CFGetTypeID(toolbarRef) == AXUIElementGetTypeID() {
                        let toolbarElement = toolbarRef as! AXUIElement
                        if !children.contains(where: { CFEqual($0, toolbarElement) }) {
                            children.append(toolbarElement)
                        }
                    }
                }
                for child in children {
                    queue.append((child, depth + 1, isInWebContent, isInTabGroup, isInToolbar, windowFrame))
                }
            }
        }

        guard !elements.isEmpty else { return nil }

        let promptText = elements
            .prefix(maxPromptLines)
            .map(formatPromptLine(for:))
            .joined(separator: "\n")

        let contentSignature = deterministicSignature(for: elements)
        let webElements = elements.filter { $0.isInWebContent }
        let webContentSignature = webElements.isEmpty ? "" : deterministicSignature(for: webElements)

        return Snapshot(
            elements: elements,
            promptText: promptText,
            contentSignature: contentSignature,
            webContentSignature: webContentSignature
        )
    }

    static func click(ref: String, in snapshot: Snapshot) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let normalizedRef = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = snapshot.elements.first(where: { $0.ref == normalizedRef }) else {
            return nil
        }

        let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
        if target.isInWebContent {
            do {
                try KlickComputerUseMouseInput.leftClick(at: center)
                return "mouseClick"
            } catch {
                return nil
            }
        }
        if AXUIElementPerformAction(target.element, kAXPressAction as CFString) == .success {
            return "axPress"
        }
        do {
            try KlickComputerUseMouseInput.leftClick(at: center)
            return "mouseClick"
        } catch {
            return nil
        }
    }

    static func doubleClick(ref: String, in snapshot: Snapshot) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let normalizedRef = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = snapshot.elements.first(where: { $0.ref == normalizedRef }) else {
            return nil
        }
        let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
        do {
            try KlickComputerUseMouseInput.doubleClick(at: center)
            return "frameDoubleClick"
        } catch {
            return nil
        }
    }

    static func rightClick(ref: String, in snapshot: Snapshot) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let normalizedRef = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = snapshot.elements.first(where: { $0.ref == normalizedRef }) else {
            return nil
        }
        let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
        do {
            try KlickComputerUseMouseInput.rightClick(at: center)
            return "frameRightClick"
        } catch {
            return nil
        }
    }

    static func focusElement(ref: String, in snapshot: Snapshot) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let normalizedRef = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = snapshot.elements.first(where: { $0.ref == normalizedRef }) else {
            return nil
        }
        if AXUIElementSetAttributeValue(target.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success {
            return "axFocus"
        }
        return nil
    }

    @discardableResult
    static func activateApp(pid: pid_t, timeoutMilliseconds: Int = 900) -> Bool {
        guard pid > 0 else { return false }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
            return true
        }
        _ = NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps])
        let deadline = CFAbsoluteTimeGetCurrent() + Double(max(0, timeoutMilliseconds)) / 1000.0
        while CFAbsoluteTimeGetCurrent() < deadline {
            usleep(50_000)
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                return true
            }
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    static let textInputRoles: Set<String> = [
        "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox", "AXSecureTextField"
    ]

    struct TextInputFocusResult {
        let clicked: Bool
        let role: String
        let label: String
        let method: String
        let targetPoint: CGPoint?
    }

    struct TextInsertResult {
        let method: String
        let verified: Bool
        let role: String
        let focusMethod: String
        let targetPoint: CGPoint?
    }

    private static func focusedElement(forPid pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted(), pid > 0 else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var focusedValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedValue)
        guard result == .success,
              let focusedValue,
              CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else { return nil }
        return (focusedValue as! AXUIElement)
    }

    static func focusedElementRole(forPid pid: pid_t) -> String? {
        guard let element = focusedElement(forPid: pid) else { return nil }
        return axString(element, attribute: kAXRoleAttribute as String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func insertText(
        _ text: String,
        forPid pid: pid_t,
        targetWindowFrame: CGRect?,
        hintedText: String?,
        replace: Bool = false
    ) -> TextInsertResult {
        guard pid > 0 else {
            return TextInsertResult(method: "none", verified: false, role: "", focusMethod: "none", targetPoint: nil)
        }

        var element = focusedElement(forPid: pid)
        var role = element.flatMap {
            axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? ""
        var focusMethod = "already_focused"
        var targetPoint: CGPoint?

        if element == nil || !textInputRoles.contains(role) {
            let focusResult = focusTextInputIfNeeded(
                forPid: pid,
                targetWindowFrame: targetWindowFrame,
                hintedText: hintedText
            )
            focusMethod = focusResult?.method ?? "none"
            targetPoint = focusResult?.targetPoint
            element = focusedElement(forPid: pid)
            role = element.flatMap {
                axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? ""
        } else {
            targetPoint = elementCenterInAppKitCoordinates(element)
        }

        if replace {
            return replaceTextInFocusedInput(
                text,
                forPid: pid,
                element: element,
                role: role,
                focusMethod: focusMethod,
                targetPoint: targetPoint
            )
        }

        if verifyInsertedText(text, in: element) {
            return TextInsertResult(
                method: "already_present",
                verified: true,
                role: role,
                focusMethod: focusMethod,
                targetPoint: targetPoint
            )
        }

        if isChromiumBasedBrowser(pid: pid) {
            let freshElement = focusedElement(forPid: pid)
            let freshRole = freshElement.flatMap {
                axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? role
            if verifyInsertedText(text, in: freshElement) {
                return TextInsertResult(
                    method: "already_present",
                    verified: true,
                    role: freshRole,
                    focusMethod: focusMethod,
                    targetPoint: targetPoint
                )
            }
            selectExistingTextIfNeeded(in: freshElement, targetText: text)
            return typeTextWithCGEvent(
                text,
                forPid: pid,
                targetWindowFrame: targetWindowFrame,
                fallbackRole: freshRole,
                focusMethod: focusMethod,
                targetPoint: targetPoint
            )
        }

        var attemptedAXValue = false
        if let focused = element, textInputRoles.contains(role) {
            let selectedTextResult = AXUIElementSetAttributeValue(
                focused,
                kAXSelectedTextAttribute as CFString,
                text as CFString
            )
            if role == "AXSecureTextField" && selectedTextResult == .success {
                return TextInsertResult(
                    method: "ax_selected_text",
                    verified: true,
                    role: role,
                    focusMethod: focusMethod,
                    targetPoint: targetPoint
                )
            }
            let selectedVerification = waitAndVerifyInsertedText(
                text,
                forPid: pid,
                targetWindowFrame: targetWindowFrame,
                maxWaitMilliseconds: 750,
                intervalMilliseconds: 150,
                allowSnapshotFallback: false
            )
            if selectedVerification.verified {
                let verifiedRole = selectedVerification.element.flatMap {
                    axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                } ?? role
                return TextInsertResult(
                    method: "ax_selected_text",
                    verified: true,
                    role: verifiedRole,
                    focusMethod: focusMethod,
                    targetPoint: targetPoint
                )
            }

            let freshForValue = focusedElement(forPid: pid)
            let valueRole = freshForValue.flatMap {
                axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? role
            if verifyInsertedText(text, in: freshForValue) {
                return TextInsertResult(
                    method: "ax_selected_text",
                    verified: true,
                    role: valueRole,
                    focusMethod: focusMethod,
                    targetPoint: targetPoint
                )
            }

            if let valueTarget = freshForValue {
                attemptedAXValue = true
                let existingValue = axString(valueTarget, attribute: kAXValueAttribute as String) ?? ""
                let nsExisting = existingValue as NSString
                var selectedRange = CFRange(location: 0, length: 0)
                var hasValidRange = false
                var rangeRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(valueTarget, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
                   let rangeRef,
                   CFGetTypeID(rangeRef) == AXValueGetTypeID() {
                    let axRangeValue = rangeRef as! AXValue
                    if AXValueGetValue(axRangeValue, .cfRange, &selectedRange),
                       selectedRange.location >= 0,
                       selectedRange.length >= 0,
                       selectedRange.location + selectedRange.length <= nsExisting.length {
                        hasValidRange = true
                    }
                }
                let newValue: String
                if hasValidRange {
                    let prefix = nsExisting.substring(to: selectedRange.location)
                    let suffix = nsExisting.substring(from: selectedRange.location + selectedRange.length)
                    newValue = prefix + text + suffix
                } else {
                    newValue = existingValue + text
                }

                let valueSetResult = AXUIElementSetAttributeValue(
                    valueTarget,
                    kAXValueAttribute as CFString,
                    newValue as CFString
                )
                if valueRole == "AXSecureTextField" && valueSetResult == .success {
                    return TextInsertResult(
                        method: "ax_value",
                        verified: true,
                        role: valueRole,
                        focusMethod: focusMethod,
                        targetPoint: targetPoint
                    )
                }
                let valueVerification = waitAndVerifyInsertedText(
                    text,
                    forPid: pid,
                    targetWindowFrame: targetWindowFrame,
                    maxWaitMilliseconds: 750,
                    intervalMilliseconds: 150,
                    allowSnapshotFallback: false
                )
                if valueVerification.verified {
                    let verifiedRole = valueVerification.element.flatMap {
                        axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    } ?? valueRole
                    return TextInsertResult(
                        method: "ax_value",
                        verified: true,
                        role: verifiedRole,
                        focusMethod: focusMethod,
                        targetPoint: targetPoint
                    )
                }
            }
        }

        let freshBeforeCGEvent = focusedElement(forPid: pid)
        let cgFallbackRole = freshBeforeCGEvent.flatMap {
            axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? role
        if verifyInsertedText(text, in: freshBeforeCGEvent) {
            return TextInsertResult(
                method: attemptedAXValue ? "ax_value" : "already_present",
                verified: true,
                role: cgFallbackRole,
                focusMethod: focusMethod,
                targetPoint: targetPoint
            )
        }
        selectExistingTextIfNeeded(in: freshBeforeCGEvent, targetText: text)
        return typeTextWithCGEvent(
            text,
            forPid: pid,
            targetWindowFrame: targetWindowFrame,
            fallbackRole: cgFallbackRole,
            focusMethod: focusMethod,
            targetPoint: targetPoint
        )
    }

    private static func replaceTextInFocusedInput(
        _ text: String,
        forPid pid: pid_t,
        element: AXUIElement?,
        role: String,
        focusMethod: String,
        targetPoint: CGPoint?
    ) -> TextInsertResult {
        if verifyReplacedText(text, in: element) {
            return TextInsertResult(
                method: "already_present",
                verified: true,
                role: role,
                focusMethod: focusMethod,
                targetPoint: targetPoint
            )
        }

        if !isChromiumBasedBrowser(pid: pid),
           let focused = element,
           textInputRoles.contains(role) {
            let valueSetResult = AXUIElementSetAttributeValue(
                focused,
                kAXValueAttribute as CFString,
                text as CFString
            )
            if role == "AXSecureTextField" && valueSetResult == .success {
                return TextInsertResult(
                    method: "ax_value_replace",
                    verified: true,
                    role: role,
                    focusMethod: focusMethod,
                    targetPoint: targetPoint
                )
            }
            let verification = waitAndVerifyReplacedText(text, forPid: pid)
            if verification.verified {
                let verifiedRole = verification.element.flatMap {
                    axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                } ?? role
                return TextInsertResult(
                    method: "ax_value_replace",
                    verified: true,
                    role: verifiedRole,
                    focusMethod: focusMethod,
                    targetPoint: targetPoint
                )
            }
        }

        guard activateApp(pid: pid) else {
            return TextInsertResult(method: "none", verified: false, role: role, focusMethod: focusMethod, targetPoint: targetPoint)
        }

        let freshElement = focusedElement(forPid: pid)
        let freshRole = freshElement.flatMap {
            axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? role

        if let freshElement,
           let existingValue = axString(freshElement, attribute: kAXValueAttribute as String),
           !existingValue.isEmpty {
            var fullRange = CFRange(location: 0, length: (existingValue as NSString).length)
            if let axRange = AXValueCreate(.cfRange, &fullRange) {
                _ = AXUIElementSetAttributeValue(
                    freshElement,
                    kAXSelectedTextRangeAttribute as CFString,
                    axRange
                )
            }
        }

        _ = try? KlickComputerUseKeyboardInput.press("a", modifiers: ["command"], toPid: nil)
        usleep(80_000)
        _ = try? KlickComputerUseKeyboardInput.press("delete", modifiers: [], toPid: nil)
        usleep(40_000)

        var cgEventPosted = true
        if !text.isEmpty {
            do {
                try KlickComputerUseKeyboardInput.typeCharacters(text, delayMilliseconds: 8, toPid: nil)
            } catch {
                cgEventPosted = false
            }
        }

        if cgEventPosted {
            let verification = waitAndVerifyReplacedText(text, forPid: pid)
            let refreshedRole = verification.element.flatMap {
                axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? freshRole
            return TextInsertResult(
                method: "cg_event_replace",
                verified: verification.verified,
                role: refreshedRole,
                focusMethod: focusMethod,
                targetPoint: targetPoint
            )
        }

        return TextInsertResult(method: "none", verified: false, role: freshRole, focusMethod: focusMethod, targetPoint: targetPoint)
    }

    private static func waitAndVerifyReplacedText(
        _ text: String,
        forPid pid: pid_t,
        attempts: Int = 5,
        intervalMicroseconds: useconds_t = 150_000
    ) -> (element: AXUIElement?, verified: Bool) {
        var lastElement: AXUIElement?
        for _ in 0..<max(1, attempts) {
            usleep(intervalMicroseconds)
            let freshElement = focusedElement(forPid: pid)
            lastElement = freshElement
            if verifyReplacedText(text, in: freshElement) {
                return (freshElement, true)
            }
        }
        return (lastElement, false)
    }

    private static func verifyReplacedText(_ text: String, in element: AXUIElement?) -> Bool {
        guard let element,
              let currentValue = axString(element, attribute: kAXValueAttribute as String) else {
            return false
        }
        let expected = normalizedForTextVerification(text)
        let actual = normalizedForTextVerification(currentValue)
        if expected.isEmpty {
            return actual.isEmpty
        }
        return actual == expected
    }

    private static func waitAndVerifyInsertedText(
        _ text: String,
        forPid pid: pid_t,
        targetWindowFrame: CGRect? = nil,
        previousContentSignature: String = "",
        maxWaitMilliseconds: Int = 1500,
        intervalMilliseconds: Int = 100,
        allowSnapshotFallback: Bool = true
    ) -> (element: AXUIElement?, verified: Bool) {
        let intervalUs = useconds_t(max(20, min(1000, intervalMilliseconds))) * 1_000
        let deadline = CFAbsoluteTimeGetCurrent() + Double(max(0, maxWaitMilliseconds)) / 1000.0
        var lastElement: AXUIElement?
        var polled = false

        while !polled || CFAbsoluteTimeGetCurrent() < deadline {
            usleep(intervalUs)
            polled = true
            let freshElement = focusedElement(forPid: pid)
            lastElement = freshElement
            if verifyInsertedText(text, in: freshElement) {
                return (freshElement, true)
            }
        }

        if isChromiumBasedBrowser(pid: pid) {
            _ = waitForContentToChangeAndSettleSync(
                forPid: pid,
                targetWindowFrame: targetWindowFrame,
                previousWebSignature: "",
                previousContentSignature: previousContentSignature,
                maxWaitMilliseconds: 600,
                quietMilliseconds: 150,
                pollMilliseconds: 80
            )
            let postSettleElement = focusedElement(forPid: pid)
            lastElement = postSettleElement
            if verifyInsertedText(text, in: postSettleElement) {
                return (postSettleElement, true)
            }
        }

        if allowSnapshotFallback,
           let snapshot = build(forPid: pid, targetWindowFrame: targetWindowFrame),
           let matchedElement = verifyInsertedTextInSnapshot(text, in: snapshot) {
            return (matchedElement, true)
        }

        return (lastElement, false)
    }

    private static func verifyInsertedTextInSnapshot(_ text: String, in snapshot: Snapshot) -> AXUIElement? {
        guard !text.isEmpty else { return nil }
        let expected = normalizedForTextVerification(text)
        guard !expected.isEmpty else { return nil }
        return snapshot.elements.first { element in
            textInputRoles.contains(element.role)
                && !element.value.isEmpty
                && normalizedForTextVerification(element.value).contains(expected)
        }?.element
    }

    private static func selectExistingTextIfNeeded(in element: AXUIElement?, targetText: String) {
        guard let element,
              let existingValue = axString(element, attribute: kAXValueAttribute as String),
              !existingValue.isEmpty,
              !verifyInsertedText(targetText, in: element) else {
            return
        }
        var fullRange = CFRange(location: 0, length: (existingValue as NSString).length)
        if let axRange = AXValueCreate(.cfRange, &fullRange) {
            _ = AXUIElementSetAttributeValue(
                element,
                kAXSelectedTextRangeAttribute as CFString,
                axRange
            )
        }
    }

    private static func typeTextWithCGEvent(
        _ text: String,
        forPid pid: pid_t,
        targetWindowFrame: CGRect? = nil,
        fallbackRole: String,
        focusMethod: String,
        targetPoint: CGPoint?
    ) -> TextInsertResult {
        guard activateApp(pid: pid) else {
            return TextInsertResult(method: "none", verified: false, role: fallbackRole, focusMethod: focusMethod, targetPoint: targetPoint)
        }
        let previousContentSignature: String
        if isChromiumBasedBrowser(pid: pid) {
            previousContentSignature = build(forPid: pid, maxElements: 80, targetWindowFrame: targetWindowFrame)?.contentSignature ?? ""
        } else {
            previousContentSignature = ""
        }
        var cgEventPosted = false
        do {
            try KlickComputerUseKeyboardInput.typeCharacters(text, delayMilliseconds: 8, toPid: nil)
            cgEventPosted = true
        } catch {
            cgEventPosted = false
        }

        if cgEventPosted {
            let verification = waitAndVerifyInsertedText(
                text,
                forPid: pid,
                targetWindowFrame: targetWindowFrame,
                previousContentSignature: previousContentSignature
            )
            let refreshedRole = verification.element.flatMap {
                axString($0, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? fallbackRole
            return TextInsertResult(
                method: "cg_event",
                verified: verification.verified,
                role: refreshedRole,
                focusMethod: focusMethod,
                targetPoint: targetPoint
            )
        }

        return TextInsertResult(method: "none", verified: false, role: fallbackRole, focusMethod: focusMethod, targetPoint: targetPoint)
    }

    private static func normalizedForTextVerification(_ value: String) -> String {
        value.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    private static func verifyInsertedText(_ text: String, in element: AXUIElement?) -> Bool {
        guard !text.isEmpty,
              let element,
              let currentValue = axString(element, attribute: kAXValueAttribute as String) else {
            return false
        }
        let expected = normalizedForTextVerification(text)
        if expected.isEmpty {
            return currentValue.contains(text)
        }
        return normalizedForTextVerification(currentValue).contains(expected)
    }

    static func tabCount(forPid pid: pid_t) -> Int? {
        guard AXIsProcessTrusted(), pid > 0 else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        let windows = axWindows(appElement)
        guard !windows.isEmpty else { return nil }

        let maxVisitedNodes = 4000
        var queue: [AXUIElement] = windows
        var head = 0
        var visited = 0
        var maxTabCount: Int?

        while head < queue.count, visited < maxVisitedNodes {
            let current = queue[head]
            head += 1
            visited += 1

            let children = axChildren(current)
            if let role = axString(current, attribute: kAXRoleAttribute as String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               role == "AXTabGroup",
               !children.isEmpty {
                let count = children.count
                if let existing = maxTabCount {
                    if count > existing { maxTabCount = count }
                } else {
                    maxTabCount = count
                }
            }

            for child in children {
                queue.append(child)
            }
        }

        return maxTabCount
    }

    static func focusTextInputIfNeeded(forPid pid: pid_t, targetWindowFrame: CGRect?, hintedText: String?) -> TextInputFocusResult? {
        guard AXIsProcessTrusted(), pid > 0 else { return nil }
        if let focused = focusedElement(forPid: pid),
           let role = axString(focused, attribute: kAXRoleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           textInputRoles.contains(role) {
            return TextInputFocusResult(
                clicked: false,
                role: role,
                label: "",
                method: "already_focused",
                targetPoint: elementCenterInAppKitCoordinates(focused)
            )
        }
        let candidates = textInputCandidates(forPid: pid, targetWindowFrame: targetWindowFrame)
        guard let target = bestTextInputCandidate(from: candidates, hintedText: hintedText) else { return nil }
        let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
        do {
            try KlickComputerUseMouseInput.leftClick(at: center)
            usleep(200_000)
            return TextInputFocusResult(clicked: true, role: target.role, label: target.label, method: "centerClick", targetPoint: center)
        } catch {
            if AXUIElementSetAttributeValue(target.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success {
                usleep(150_000)
                return TextInputFocusResult(clicked: false, role: target.role, label: target.label, method: "axFocus", targetPoint: center)
            }
            return TextInputFocusResult(clicked: false, role: target.role, label: target.label, method: "none", targetPoint: nil)
        }
    }

    private struct TextInputCandidate {
        let element: AXUIElement
        let role: String
        let label: String
        let frame: CGRect
    }

    private static func textInputCandidates(forPid pid: pid_t, targetWindowFrame: CGRect?) -> [TextInputCandidate] {
        let appElement = AXUIElementCreateApplication(pid)
        let allWindows = axWindows(appElement)
        let windows: [AXUIElement]
        if let targetWindowFrame {
            let matchingWindows = allWindows.filter { window in
                guard let frame = axFrameInAppKitCoordinates(window) else { return false }
                return abs(frame.origin.x - targetWindowFrame.origin.x) <= 8
                    && abs(frame.origin.y - targetWindowFrame.origin.y) <= 8
                    && abs(frame.width - targetWindowFrame.width) <= 8
                    && abs(frame.height - targetWindowFrame.height) <= 8
            }
            windows = matchingWindows.isEmpty ? allWindows : matchingWindows
        } else {
            windows = allWindows
        }
        guard !windows.isEmpty else { return [] }

        let maxDepth = 14
        let maxVisitedNodes = 4000
        let maxCandidates = 60

        var queue: [(element: AXUIElement, depth: Int)] = windows.map { ($0, 0) }
        var head = 0
        var visited = 0
        var candidates: [TextInputCandidate] = []
        candidates.reserveCapacity(16)

        while head < queue.count, candidates.count < maxCandidates, visited < maxVisitedNodes {
            let (current, depth) = queue[head]
            head += 1
            visited += 1

            if let role = axString(current, attribute: kAXRoleAttribute as String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               textInputRoles.contains(role),
               let frame = axFrameInAppKitCoordinates(current),
               frame.width >= 40,
               frame.height >= 12 {
                var isEnabled = true
                var enabledValue: CFTypeRef?
                if AXUIElementCopyAttributeValue(current, kAXEnabledAttribute as CFString, &enabledValue) == .success,
                   let enabledValue,
                   CFGetTypeID(enabledValue) == CFBooleanGetTypeID() {
                    isEnabled = CFBooleanGetValue(enabledValue as! CFBoolean)
                }

                if isEnabled {
                    var settable: DarwinBoolean = true
                    let settableResult = AXUIElementIsAttributeSettable(current, kAXValueAttribute as CFString, &settable)
                    if settableResult != .success || settable.boolValue {
                        let label = [
                            axString(current, attribute: kAXTitleAttribute as String),
                            axString(current, attribute: kAXDescriptionAttribute as String),
                            axString(current, attribute: kAXPlaceholderValueAttribute as String),
                            axString(current, attribute: kAXValueAttribute as String)
                        ]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first { !$0.isEmpty } ?? ""

                        candidates.append(
                            TextInputCandidate(
                                element: current,
                                role: role,
                                label: label,
                                frame: frame
                            )
                        )
                    }
                }
            }

            if depth < maxDepth, candidates.count < maxCandidates {
                for child in axChildren(current) {
                    queue.append((child, depth + 1))
                }
            }
        }

        return candidates
    }

    private static func bestTextInputCandidate(from candidates: [TextInputCandidate], hintedText: String?) -> TextInputCandidate? {
        guard !candidates.isEmpty else { return nil }

        let keywords = [
            "search", "suche", "such", "eingabe", "input", "adresse", "address",
            "url", "feld", "field", "box", "chat", "titel", "title", "query"
        ]
        let hintTokens: Set<String> = {
            guard let hintedText, !hintedText.isEmpty else { return [] }
            return Set(
                hintedText
                    .lowercased()
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { $0.count >= 4 }
            )
        }()

        var bestCandidate: TextInputCandidate?
        var bestScore = Int.min

        for candidate in candidates {
            var score = 0
            switch candidate.role {
            case "AXSearchField":
                score += 3
            case "AXTextField":
                score += 2
            case "AXComboBox":
                score += 1
            case "AXTextArea":
                score += 0
            case "AXSecureTextField":
                score -= 1
            default:
                break
            }

            let lowercasedLabel = candidate.label.lowercased()
            if keywords.contains(where: { lowercasedLabel.contains($0) }) {
                score += 4
            }

            for token in hintTokens where lowercasedLabel.contains(token) {
                score += 3
            }

            if candidate.frame.height <= 48 {
                score += 1
            }

            if score > bestScore {
                bestScore = score
                bestCandidate = candidate
            }
        }

        return bestCandidate
    }

    // MARK: - AX helpers

    private static func axWindows(_ app: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else {
            return []
        }
        return array
    }

    private static func axChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else {
            return []
        }
        return array
    }

    private static func axString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let string = value as? String else {
            return nil
        }
        return string
    }

    private static func axLabel(_ element: AXUIElement, cachedValue: String? = nil) -> String? {
        if let title = axString(element, attribute: kAXTitleAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        if let description = axString(element, attribute: kAXDescriptionAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !description.isEmpty {
            return description
        }
        let value = (cachedValue ?? axString(element, attribute: kAXValueAttribute as String))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !value.isEmpty {
            return value
        }
        if let placeholder = axString(element, attribute: kAXPlaceholderValueAttribute as String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !placeholder.isEmpty {
            return placeholder
        }
        return nil
    }

    private static func axFrameInAppKitCoordinates(_ element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef,
              let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }

        let positionValue = positionRef as! AXValue
        let sizeValue = sizeRef as! AXValue
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size),
              position.x.isFinite,
              position.y.isFinite,
              size.width.isFinite,
              size.height.isFinite,
              size.width > 0,
              size.height > 0 else {
            return nil
        }

        let appKitY = globalAppKitY(fromAXY: position.y, height: size.height)
        return CGRect(x: position.x, y: appKitY, width: size.width, height: size.height)
    }

    private static func elementCenterInAppKitCoordinates(_ element: AXUIElement?) -> CGPoint? {
        guard let element, let frame = axFrameInAppKitCoordinates(element) else { return nil }
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private static func globalAppKitY(fromAXY axY: CGFloat, height: CGFloat) -> CGFloat {
        let menuBarScreenMaxY = NSScreen.screens.first?.frame.maxY
            ?? NSScreen.main?.frame.maxY
            ?? 0
        return CircleSelectSnapGeometry.appKitY(
            fromAXY: axY,
            height: height,
            menuBarScreenMaxY: menuBarScreenMaxY
        )
    }

    private static func formatPromptLine(for element: Element) -> String {
        let role = compactRole(element.role)
        let title = compactTitle(element.title)
        let x = Int(element.frame.origin.x.rounded())
        let y = Int(element.frame.origin.y.rounded())
        let width = Int(element.frame.width.rounded())
        let height = Int(element.frame.height.rounded())
        let disabledSuffix = element.isEnabled ? "" : " (disabled)"
        return "\(element.ref) \(role) \"\(title)\" @ \(x),\(y) \(width)x\(height)\(disabledSuffix)"
    }

    private static func compactRole(_ role: String) -> String {
        let stripped = role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
        let cleaned = stripped
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            .lowercased()
        return cleaned.isEmpty ? role.lowercased() : cleaned
    }

    private static func compactTitle(_ title: String, maxLength: Int = 80) -> String {
        let collapsed = title
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .replacingOccurrences(of: "\"", with: "'")
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLength - 1)) + "..."
    }
}

private func openClickyAccessibilityObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let monitor = Unmanaged<KlickAccessibilityEventMonitor>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    Task { @MainActor in
        monitor.noteChange(notification: name)
    }
}

/// Subscribes to accessibility notifications of the target app so the agent
/// loop notices UI changes immediately instead of polling.
@MainActor
final class KlickAccessibilityEventMonitor {
    static let shared = KlickAccessibilityEventMonitor()

    private static let notifications: [String] = [
        kAXFocusedUIElementChangedNotification,
        kAXFocusedWindowChangedNotification,
        kAXMainWindowChangedNotification,
        kAXWindowCreatedNotification,
        kAXWindowMovedNotification,
        kAXWindowResizedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
        kAXTitleChangedNotification,
        kAXLayoutChangedNotification,
        kAXValueChangedNotification,
        kAXSelectedTextChangedNotification,
        kAXSelectedChildrenChangedNotification,
        kAXRowCountChangedNotification,
        kAXUIElementDestroyedNotification,
        kAXMenuOpenedNotification,
        kAXMenuClosedNotification
    ]

    private var observer: AXObserver?
    private var observedPid: pid_t = 0
    private var changeCountValue = 0
    private var pendingLogCount = 0
    private var lastLoggedNotification = ""
    private var logWorkItem: DispatchWorkItem?

    var isObserving: Bool { observer != nil }
    var observedProcessIdentifier: pid_t { observedPid }
    var changeCount: Int { changeCountValue }

    func start(pid: pid_t) {
        guard pid > 0 else { return }
        if observer != nil, observedPid == pid { return }
        stop()

        var newObserver: AXObserver?
        let createResult = AXObserverCreate(pid, { observer, element, notification, refcon in
            openClickyAccessibilityObserverCallback(observer, element, notification, refcon)
        }, &newObserver)
        guard createResult == .success, let newObserver else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "ax_events.observer_failed",
                fields: ["pid": Int(pid), "code": Int(createResult.rawValue)]
            )
            return
        }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var registered = 0
        for notification in Self.notifications {
            if AXObserverAddNotification(newObserver, appElement, notification as CFString, refcon) == .success {
                registered += 1
            }
        }
        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(newObserver),
            CFRunLoopMode.commonModes
        )
        observer = newObserver
        observedPid = pid
        changeCountValue = 0
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "internal",
            event: "ax_events.observer_started",
            fields: ["pid": Int(pid), "registered": registered]
        )
    }

    func stop() {
        logWorkItem?.cancel()
        logWorkItem = nil
        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                CFRunLoopMode.commonModes
            )
        }
        observer = nil
        observedPid = 0
    }

    func noteChange(notification: String) {
        changeCountValue += 1
        pendingLogCount += 1
        lastLoggedNotification = notification
        logWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let last = self.lastLoggedNotification
            let events = self.pendingLogCount
            let total = self.changeCountValue
            self.pendingLogCount = 0
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "ax_events.change",
                fields: ["notification": last, "events": events, "changeCount": total]
            )
        }
        logWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    /// Waits until the observed app reports an accessibility change (up to
    /// maxWaitMilliseconds), then waits until no further change arrives for
    /// quietMilliseconds. Returns true when at least one change was seen.
    @discardableResult
    func waitForUIChange(maxWaitMilliseconds: Int = 400, quietMilliseconds: Int = 120) async -> Bool {
        let startedAt = CFAbsoluteTimeGetCurrent()
        let deadline = startedAt + Double(max(0, maxWaitMilliseconds)) / 1000.0
        let initialCount = changeCountValue
        var changed = false
        while CFAbsoluteTimeGetCurrent() < deadline {
            if changeCountValue != initialCount {
                changed = true
                break
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        if changed {
            let settleDeadline = CFAbsoluteTimeGetCurrent() + 0.35
            var lastSeen = changeCountValue
            var lastChangeAt = CFAbsoluteTimeGetCurrent()
            while CFAbsoluteTimeGetCurrent() < settleDeadline {
                if changeCountValue != lastSeen {
                    lastSeen = changeCountValue
                    lastChangeAt = CFAbsoluteTimeGetCurrent()
                }
                if CFAbsoluteTimeGetCurrent() - lastChangeAt >= Double(max(0, quietMilliseconds)) / 1000.0 {
                    break
                }
                try? await Task.sleep(nanoseconds: 15_000_000)
            }
        }
        let waitedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000.0)
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "internal",
            event: "ax_events.wait",
            fields: ["changed": changed, "waitedMs": waitedMs]
        )
        return changed
    }
}

/// Vision OCR fallback for windows whose accessibility tree is missing or too
/// small (canvas-rendered or non-native UI).
enum KlickAccessibilityVisionFallback {
    struct Element {
        let ref: String
        let text: String
        let frame: CGRect
    }

    struct Result {
        let elements: [Element]
        let promptText: String
    }

    static let minimumAccessibilityElementCount = 6

    @MainActor
    static func build(for window: KlickComputerUseWindowInfo, maxElements: Int = 40) async -> Result? {
        guard let capture = try? await KlickComputerUseWindowCaptureUtility.capture(window: window) else {
            return nil
        }
        guard let source = CGImageSourceCreateWithData(capture.imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observations = request.results, !observations.isEmpty else {
            return nil
        }

        let windowFrame = KlickAccessibilitySnapshot.appKitFrame(from: window.bounds)
        guard windowFrame.width > 0, windowFrame.height > 0 else {
            return nil
        }

        let sorted = observations.sorted { lhs, rhs in
            if lhs.boundingBox.maxY != rhs.boundingBox.maxY {
                return lhs.boundingBox.maxY > rhs.boundingBox.maxY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        var elements: [Element] = []
        var lines: [String] = []
        for observation in sorted {
            guard elements.count < maxElements else { break }
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let box = observation.boundingBox
            let frame = CGRect(
                x: windowFrame.minX + box.minX * windowFrame.width,
                y: windowFrame.minY + (1 - box.maxY) * windowFrame.height,
                width: box.width * windowFrame.width,
                height: box.height * windowFrame.height
            )
            guard frame.width >= 4, frame.height >= 4 else { continue }

            let ref = "v\(elements.count + 1)"
            let collapsed = text
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .replacingOccurrences(of: "\"", with: "'")
            let compactText = collapsed.count > 80 ? String(collapsed.prefix(79)) + "..." : collapsed
            elements.append(Element(ref: ref, text: compactText, frame: frame))
            lines.append(
                "\(ref) ocr \"\(compactText)\" @ \(Int(frame.origin.x.rounded())),\(Int(frame.origin.y.rounded())) \(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))"
            )
        }

        guard !elements.isEmpty else { return nil }
        return Result(elements: elements, promptText: lines.joined(separator: "\n"))
    }
}

enum KlickAccessibilityMenu {
    static func pressMenuItem(forPid pid: pid_t, titles: [String]) -> String? {
        guard AXIsProcessTrusted(), pid > 0, !titles.isEmpty else { return nil }
        let normalizedTitles = titles.map(normalizeTitle)
        guard normalizedTitles.allSatisfy({ !$0.isEmpty }) else { return nil }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBarRef,
              CFGetTypeID(menuBarRef) == AXUIElementGetTypeID() else {
            return nil
        }

        let menuBar = menuBarRef as! AXUIElement
        let maxDepth = 6
        let maxVisitedNodes = 2000
        var visited = 0

        func search(_ node: AXUIElement, titleIndex: Int, depth: Int) -> Bool {
            guard visited < maxVisitedNodes, depth <= maxDepth, titleIndex < normalizedTitles.count else {
                return false
            }
            visited += 1

            let children = axChildren(node)
            let role = axString(node, attribute: kAXRoleAttribute as String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let nodeTitle = axString(node, attribute: kAXTitleAttribute as String)
                .map(normalizeTitle) ?? ""

            if nodeTitle == normalizedTitles[titleIndex] {
                if titleIndex == normalizedTitles.count - 1 {
                    if role == "AXMenuItem" || role == "AXMenuBarItem" || children.isEmpty {
                        if AXUIElementPerformAction(node, kAXPressAction as CFString) == .success {
                            return true
                        }
                    }
                } else {
                    for child in children {
                        if search(child, titleIndex: titleIndex + 1, depth: depth + 1) {
                            return true
                        }
                    }
                }
            } else if role == "AXMenu" || role == "AXMenuBar" {
                for child in children {
                    if search(child, titleIndex: titleIndex, depth: depth + 1) {
                        return true
                    }
                }
            }

            return false
        }

        for child in axChildren(menuBar) {
            if search(child, titleIndex: 0, depth: 0) {
                return titles.joined(separator: " > ")
            }
        }
        return nil
    }

    nonisolated private static func normalizeTitle(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .lowercased()
    }

    private static func axChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else {
            return []
        }
        return array
    }

    private static func axString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let string = value as? String else {
            return nil
        }
        return string
    }
}
