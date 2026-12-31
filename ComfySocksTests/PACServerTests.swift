//
//  PACServerTests.swift
//  ComfySocksTests
//

import XCTest
@testable import ComfySocks

final class PACServerTests: XCTestCase {

    func testNormalizedDomainsHandlesWildcardsDuplicatesAndRejectsInjection() {
        let settings = ProxyRoutingSettings(
            isEnabled: true,
            domains: " *.binolabs.com, .BINOLABS.COM, foo.local\nbar\";alert(1)//, ..invalid.., * "
        )
        XCTAssertEqual(settings.normalizedDomains, ["binolabs.com", "foo.local"])
        XCTAssertTrue(settings.isActive)
    }

    func testIsActiveRequiresEnabledAndAtLeastOneValidDomain() {
        XCTAssertFalse(ProxyRoutingSettings(isEnabled: false, domains: "*.binolabs.com").isActive)
        XCTAssertFalse(ProxyRoutingSettings(isEnabled: true, domains: "   ").isActive)
        XCTAssertFalse(ProxyRoutingSettings(isEnabled: true, domains: "invalid;js").isActive)
        XCTAssertTrue(ProxyRoutingSettings(isEnabled: true, domains: "*.binolabs.com").isActive)
    }

    func testGeneratePACScriptForMatchingDomains() {
        let script = ProxyRoutingSettings.generatePACScript(
            proxyHost: "127.0.0.1",
            proxyPort: 10800,
            domains: ["binolabs.com", "example.internal"]
        )
        XCTAssertTrue(script.contains("h === \"binolabs.com\" || dnsDomainIs(h, \".binolabs.com\")"))
        XCTAssertTrue(script.contains("h === \"example.internal\" || dnsDomainIs(h, \".example.internal\")"))
        XCTAssertTrue(script.contains("return \"SOCKS5 127.0.0.1:10800; SOCKS 127.0.0.1:10800\";"))
        XCTAssertTrue(script.contains("return \"DIRECT\";"))
    }

    func testGeneratePACScriptFallsBackToDirectWhenEmpty() {
        let script = ProxyRoutingSettings.generatePACScript(
            proxyHost: "127.0.0.1",
            proxyPort: 10800,
            domains: []
        )
        XCTAssertTrue(script.contains("return \"DIRECT\";"))
        XCTAssertFalse(script.contains("SOCKS5"))
    }

    func testPACServerServesGeneratedScriptOverLoopbackHTTP() async throws {
        let server = PACServer()
        defer { server.stop() }

        let pacURLString = try server.start(
            port: 0,
            proxyHost: "127.0.0.1",
            proxyPort: 10800,
            domains: ["binolabs.com"]
        )
        XCTAssertTrue(server.isRunning)
        XCTAssertTrue(pacURLString.hasPrefix("http://127.0.0.1:"))
        XCTAssertTrue(pacURLString.hasSuffix(".pac"))

        let url = try XCTUnwrap(URL(string: pacURLString))
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        let (data, response) = try await session.data(from: url)

        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "application/x-ns-proxy-autoconfig")
        XCTAssertTrue((http.value(forHTTPHeaderField: "Cache-Control") ?? "").contains("no-store"))

        let body = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(body.contains("dnsDomainIs(h, \".binolabs.com\")"))
        XCTAssertTrue(body.contains("SOCKS5 127.0.0.1:10800"))
    }

    func testParseAutoProxyOutputAndReadSOCKSProxyDetectsComfySocksPAC() {
        final class PACStub: NetworkProxyManager {
            var autoOutput = ""
            override func runCommand(executablePath: String, arguments: [String]) -> (
                stdout: String, stderr: String, exitCode: Int32
            ) {
                if arguments.first == "-getsocksfirewallproxy" {
                    return ("Enabled: No\nServer: \nPort: 0\n", "", 0)
                }
                if arguments.first == "-getautoproxyurl" {
                    return (autoOutput, "", 0)
                }
                return ("", "", 0)
            }
        }

        let stub = PACStub()
        stub.autoOutput = "URL: http://127.0.0.1:10801/proxy-1.pac\nEnabled: Yes\n"
        XCTAssertEqual(stub.readSOCKSProxy(for: "Wi-Fi")?.isEnabled, true)

        // Third-party corporate PAC must not be reported as ComfySocks enabled.
        stub.autoOutput = "URL: https://corp.example.com/proxy.pac\nEnabled: Yes\n"
        XCTAssertEqual(stub.readSOCKSProxy(for: "Wi-Fi")?.isEnabled, false)

        stub.autoOutput = "URL: (null)\nEnabled: No\n"
        XCTAssertEqual(stub.readSOCKSProxy(for: "Wi-Fi")?.isEnabled, false)
    }
}
