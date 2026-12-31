// ThreeDDownloadPolicy.swift
// Provider-neutral safety check for URLs a generation provider is about to
// download from. Providers hand back model/thumbnail URLs from a remote API,
// so those URLs are untrusted input: this refuses anything that is not plain
// HTTPS, carries credentials, or points at loopback, link-local or private
// network space (SSRF).

import Foundation

public enum ThreeDDownloadPolicy {
    /// HTTPS, no userinfo, and a host that is not loopback / link-local /
    /// internal / an IP literal in any form.
    public static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host,
              !host.isEmpty,
              !isBlockedDownloadHost(host) else {
            return false
        }
        return true
    }

    public static func isBlockedDownloadHost(_ host: String) -> Bool {
        let normalized = normalizeHost(host)
        guard !normalized.isEmpty else {
            return true
        }
        // Any colon means an IPv6 literal (or port smuggling); any percent
        // means a zone ID or percent-encoded host component. Block both.
        if normalized.contains(":") || normalized.contains("%") {
            return true
        }
        if normalized.split(separator: ".", omittingEmptySubsequences: false).contains(where: \.isEmpty) {
            return true
        }
        if normalized == "localhost"
            || normalized.hasSuffix(".localhost")
            || normalized == "local"
            || normalized.hasSuffix(".local")
            || normalized == "internal"
            || normalized.hasSuffix(".internal") {
            return true
        }
        if isIPv4Literal(normalized) {
            return true
        }
        return false
    }

    private static func normalizeHost(_ host: String) -> String {
        var normalized = host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        while normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        if normalized.hasPrefix("["), normalized.hasSuffix("]"), normalized.count >= 2 {
            normalized.removeFirst()
            normalized.removeLast()
        }
        while normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        return normalized
    }

    /// Rejects IPv4 literals in canonical dotted-quad, short (e.g. `127.1`),
    /// decimal integer (`2130706433`), hexadecimal (`0x7f000001`), and octal
    /// (`0177.0.0.1`) forms without invoking `inet_pton`/`getaddrinfo`.
    private static func isIPv4Literal(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else {
            return false
        }
        return parts.allSatisfy(isIPv4NumericComponent)
    }

    private static func isIPv4NumericComponent(_ part: Substring) -> Bool {
        guard !part.isEmpty else { return false }
        if part.hasPrefix("0x") {
            let hexDigits = part.dropFirst(2)
            return !hexDigits.isEmpty && hexDigits.allSatisfy { $0.isASCII && $0.isHexDigit }
        }
        if part.hasPrefix("0"), part.count > 1 {
            return part.dropFirst().allSatisfy { ("0"..."7").contains($0) }
        }
        return part.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

/// Refuses HTTP redirects whose target fails `ThreeDDownloadPolicy.isAllowedDownloadURL(_:)`.
public final class ThreeDDownloadRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public override init() {
        super.init()
    }

    public static func validatedRedirectRequest(_ request: URLRequest) -> URLRequest? {
        guard let targetURL = request.url,
              ThreeDDownloadPolicy.isAllowedDownloadURL(targetURL) else {
            return nil
        }
        return request
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(Self.validatedRedirectRequest(request))
    }
}
