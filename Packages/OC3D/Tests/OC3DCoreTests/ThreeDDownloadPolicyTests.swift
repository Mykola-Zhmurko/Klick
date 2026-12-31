import XCTest
@testable import OC3DCore

final class ThreeDDownloadPolicyTests: XCTestCase {
    private func allowed(_ s: String) -> Bool {
        guard let url = URL(string: s) else { return false }
        return ThreeDDownloadPolicy.isAllowedDownloadURL(url)
    }

    func testAllowsPlainHTTPSPublicHosts() {
        XCTAssertTrue(allowed("https://api.tripo3d.ai/models/abc.glb"))
        XCTAssertTrue(allowed("https://api.tripo3d.ai./model.glb"))
        XCTAssertTrue(allowed("https://cdn.example.com/a/b/c.glb?sig=xyz"))
    }

    func testRejectsNonHTTPSSchemes() {
        XCTAssertFalse(allowed("http://api.tripo3d.ai/model.glb"))
        XCTAssertFalse(allowed("file:///etc/passwd"))
        XCTAssertFalse(allowed("ftp://example.com/model.glb"))
        XCTAssertFalse(allowed("data:application/octet-stream;base64,AAAA"))
    }

    func testRejectsCredentialsInURL() {
        XCTAssertFalse(allowed("https://user@example.com/model.glb"))
        XCTAssertFalse(allowed("https://user:secret@example.com/model.glb"))
    }

    func testRejectsLoopbackAndLinkLocal() {
        XCTAssertFalse(allowed("https://localhost/model.glb"))
        XCTAssertFalse(allowed("https://LOCALHOST/model.glb"), "host comparison must be case-insensitive")
        XCTAssertFalse(allowed("https://127.0.0.1/model.glb"))
        XCTAssertFalse(allowed("https://127.1.2.3/model.glb"))
        XCTAssertFalse(allowed("https://0.0.0.0/model.glb"))
        XCTAssertFalse(allowed("https://printer.local/model.glb"))
    }

    func testRejectsCloudMetadataEndpoint() {
        XCTAssertFalse(allowed("https://169.254.169.254/latest/meta-data/"))
    }

    func testRejectsPrivateRanges() {
        XCTAssertFalse(allowed("https://10.0.0.1/model.glb"))
        XCTAssertFalse(allowed("https://10.255.255.255/model.glb"))
        XCTAssertFalse(allowed("https://192.168.1.1/model.glb"))
        for second in [16, 20, 31] {
            XCTAssertFalse(allowed("https://172.\(second).0.1/model.glb"), "172.\(second) is private")
        }
    }

    func testRejectsIPv6Literals() {
        XCTAssertTrue(ThreeDDownloadPolicy.isBlockedDownloadHost("::1"))
        XCTAssertTrue(ThreeDDownloadPolicy.isBlockedDownloadHost("[::1]"))
        XCTAssertTrue(ThreeDDownloadPolicy.isBlockedDownloadHost("[fd00::1]"))
        XCTAssertTrue(ThreeDDownloadPolicy.isBlockedDownloadHost("[2606:4700::1111]"),
                      "the whole IPv6 family is blocked rather than range-enumerated")
    }

    func testRejectsTrailingDotsAndInternalHosts() {
        XCTAssertFalse(allowed("https://localhost./model.glb"))
        XCTAssertFalse(allowed("https://LOCALHOST../model.glb"))
        XCTAssertFalse(allowed("https://sub.localhost/model.glb"))
        XCTAssertFalse(allowed("https://local/model.glb"))
        XCTAssertFalse(allowed("https://printer.local./model.glb"))
        XCTAssertFalse(allowed("https://service.internal/model.glb"))
        XCTAssertFalse(allowed("https://service.internal./model.glb"))
    }

    func testRejectsAllIPv4LiteralForms() {
        let literals = [
            "https://8.8.8.8/model.glb",
            "https://172.15.0.1/model.glb",
            "https://127.1/model.glb",
            "https://10.1/model.glb",
            "https://0x7f000001/model.glb",
            "https://0x7f.0.0.1/model.glb",
            "https://2130706433/model.glb",
            "https://0177.0.0.1/model.glb",
            "https://100.64.0.1/model.glb",
            "https://127.0.0.1./model.glb"
        ]
        for candidate in literals {
            XCTAssertFalse(allowed(candidate), "expected IP literal to be rejected: \(candidate)")
        }
    }

    func testRedirectDelegateAllowsSafeTargetAndRejectsUnsafeTargets() {
        let delegate = ThreeDDownloadRedirectDelegate()
        let allowedRequest = URLRequest(url: URL(string: "https://cdn.example.com/model.glb")!)
        XCTAssertNotNil(ThreeDDownloadRedirectDelegate.validatedRedirectRequest(allowedRequest))

        let blockedURLs = [
            "http://127.0.0.1/secret",
            "https://localhost./secret",
            "https://169.254.169.254/latest/meta-data/",
            "https://0x7f000001/secret",
            "https://0177.0.0.1/secret",
            "https://service.internal./secret"
        ]
        let session = URLSession.shared
        let originalURL = URL(string: "https://api.tripo3d.ai/model.glb")!
        let task = session.dataTask(with: originalURL)
        defer { task.cancel() }

        for raw in blockedURLs {
            let target = URL(string: raw)!
            let redirectRequest = URLRequest(url: target)
            XCTAssertNil(
                ThreeDDownloadRedirectDelegate.validatedRedirectRequest(redirectRequest),
                "expected validatedRedirectRequest to block \(raw)"
            )
            let response = HTTPURLResponse(
                url: originalURL,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": raw]
            )!
            var delegatedResult: URLRequest? = redirectRequest
            delegate.urlSession(
                session,
                task: task,
                willPerformHTTPRedirection: response,
                newRequest: redirectRequest
            ) { result in
                delegatedResult = result
            }
            XCTAssertNil(delegatedResult, "expected delegate to refuse redirect to \(raw)")
        }
    }
}
