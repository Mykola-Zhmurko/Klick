import Darwin
import Foundation
import Testing
@testable import OpenClicky

struct SecurityHardeningTests {
    // MARK: - Finding 4: AppBundleConfiguration.anthropicBaseURL

    @Test func anthropicBaseURLAllowsHTTPSAndLoopbackHTTP() {
        #expect(
            AppBundleConfiguration.validatedAnthropicBaseURL("https://api.anthropic.com")
                == "https://api.anthropic.com"
        )
        #expect(
            AppBundleConfiguration.validatedAnthropicBaseURL("https://proxy.example.com/anthropic/")
                == "https://proxy.example.com/anthropic"
        )
        #expect(
            AppBundleConfiguration.validatedAnthropicBaseURL("http://localhost:8080")
                == "http://localhost:8080"
        )
        #expect(
            AppBundleConfiguration.validatedAnthropicBaseURL("http://127.0.0.1:4000/")
                == "http://127.0.0.1:4000"
        )
        #expect(
            AppBundleConfiguration.validatedAnthropicBaseURL("http://[::1]:4000")
                == "http://[::1]:4000"
        )
    }

    @Test func anthropicBaseURLRejectsNonLoopbackHTTPAndInvalidURLs() {
        let fallback = AppBundleConfiguration.defaultAnthropicBaseURL
        let rejected = [
            "http://api.anthropic.com",
            "http://example.com",
            "http://10.0.0.1:8080",
            "http://localhost.evil.com",
            "ftp://example.com",
            "https://example.com?foo=bar"
        ]
        for candidate in rejected {
            #expect(
                AppBundleConfiguration.validatedAnthropicBaseURL(candidate) == fallback,
                "Expected \(candidate) to fall back to \(fallback)"
            )
        }
    }

    // MARK: - Finding 5: KlickAgentManager IPC socket security

    @Test func agentSupportDirectoryIsEnforcedToMode0700() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-sec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: 0o755)]
        )
        try KlickAgentManager.testEnsurePrivateSupportDirectory(at: dir)

        var st = stat()
        #expect(Darwin.lstat(dir.path, &st) == 0)
        #expect((st.st_mode & 0o777) == 0o700)
    }

    @Test func agentSocketCleanupRefusesRegularFilesAndSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("klick-sock-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try KlickAgentManager.testEnsurePrivateSupportDirectory(at: dir)

        let regularFile = dir.appendingPathComponent("regular.sock")
        try Data("keep".utf8).write(to: regularFile)
        #expect(!KlickAgentManager.testIsOwnedUnixSocket(at: regularFile.path))
        KlickAgentManager.clearStaleSocket(at: regularFile.path)
        #expect(!KlickAgentManager.testRemoveOwnedSocketIfPresent(at: regularFile.path))
        #expect(FileManager.default.fileExists(atPath: regularFile.path))

        let symlinkPath = dir.appendingPathComponent("link.sock").path
        #expect(Darwin.symlink(regularFile.path, symlinkPath) == 0)
        #expect(!KlickAgentManager.testIsOwnedUnixSocket(at: symlinkPath))
        KlickAgentManager.clearStaleSocket(at: symlinkPath)
        var st = stat()
        #expect(Darwin.lstat(symlinkPath, &st) == 0)
        #expect((st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK))
    }

    @Test func agentSocketConnectVerifiesSocketOwnershipAndPeerUID() throws {
        let socketURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("k-\(UUID().uuidString.prefix(8)).sock")
        let socketPath = socketURL.path
        defer { _ = Darwin.unlink(socketPath) }

        var serverFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(serverFD >= 0)
        defer {
            if serverFD >= 0 { _ = Darwin.close(serverFD) }
        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: address.sun_path)
        #expect(socketPath.utf8.count < maxLen)
        _ = socketPath.withCString { src in
            withUnsafeMutablePointer(to: &address.sun_path) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                    strncpy(dst, src, maxLen)
                }
            }
        }

        let bindResult = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(serverFD, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(bindResult == 0)
        #expect(Darwin.listen(serverFD, 1) == 0)

        #expect(KlickAgentManager.testIsOwnedUnixSocket(at: socketPath))
        #expect(!KlickAgentManager.testIsOwnedUnixSocket(at: socketPath, expectedUID: Darwin.getuid() &+ 1))

        let clientHandle = try KlickAgentManager.testOpenConnectedSocketHandle(path: socketPath)
        var clientClosed = false
        defer {
            if !clientClosed { try? clientHandle.close() }
        }
        #expect(KlickAgentManager.testIsPeerOwnedByCurrentUser(fd: clientHandle.fileDescriptor))
        #expect(!KlickAgentManager.testIsPeerOwnedByCurrentUser(fd: clientHandle.fileDescriptor, expectedUID: Darwin.getuid() &+ 1))

        try? clientHandle.close()
        clientClosed = true
        _ = Darwin.close(serverFD)
        serverFD = -1

        KlickAgentManager.clearStaleSocket(at: socketPath)
        var st = stat()
        #expect(Darwin.lstat(socketPath, &st) != 0)
    }

    // MARK: - Finding 6: KlickExternalControlBridgeServer proxy redirect protection

    @Test func proxyRedirectDelegateAllowsSameOriginRedirects() {
        let sameOriginCases: [(String, String)] = [
            ("https://api.anthropic.com/v1/messages", "https://api.anthropic.com/v2/messages"),
            ("https://api.anthropic.com/v1/messages", "https://API.ANTHROPIC.COM:443/v1/messages"),
            ("http://127.0.0.1:80/v1/chat/completions", "http://127.0.0.1/v2/chat/completions")
        ]
        for (origin, target) in sameOriginCases {
            let result = KlickExternalControlBridgeServer.testProxyRedirectDelegateResult(
                originalURL: URL(string: origin)!,
                redirectURL: URL(string: target)!
            )
            #expect(result?.url == URL(string: target)!)
        }
    }

    @Test func proxyRedirectDelegateBlocksCrossOriginRedirects() {
        let crossOriginCases: [(String, String)] = [
            ("https://api.anthropic.com/v1/messages", "https://evil.example.com/v1/messages"),
            ("https://api.anthropic.com/v1/messages", "https://sub.api.anthropic.com/v1/messages"),
            ("https://api.anthropic.com/v1/messages", "http://api.anthropic.com/v1/messages"),
            ("https://api.anthropic.com/v1/messages", "https://api.anthropic.com:8443/v1/messages")
        ]
        for (origin, target) in crossOriginCases {
            let result = KlickExternalControlBridgeServer.testProxyRedirectDelegateResult(
                originalURL: URL(string: origin)!,
                redirectURL: URL(string: target)!
            )
            #expect(result == nil, "Expected redirect from \(origin) to \(target) to be refused")
        }

        #expect(
            KlickExternalControlBridgeServer.testValidatedProxyRedirectRequest(
                from: nil,
                redirectRequest: URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            ) == nil
        )
    }
}
