//
//  PACServer.swift
//  ComfySocks
//
//  Loopback-only HTTP server delivering a dynamically generated Proxy Auto-Config
//  (PAC) script so macOS routes only matching domains (and their subdomains)
//  through the SOCKS5 proxy while all other traffic goes DIRECT.
//

import Foundation
import Network

public struct ProxyRoutingSettings: Equatable {
    public static let enabledKey = "sockystick.onlyProxyMatchingDomains"
    public static let domainsKey = "sockystick.matchingDomains"

    /// Master switch for domain-only PAC routing.
    public var isEnabled: Bool
    /// Comma/space/newline-separated domain patterns (e.g. "*.binolabs.com").
    public var domains: String

    public init(isEnabled: Bool = false, domains: String = "") {
        self.isEnabled = isEnabled
        self.domains = domains
    }

    public static func load(from defaults: UserDefaults = .standard) -> ProxyRoutingSettings {
        ProxyRoutingSettings(
            isEnabled: defaults.bool(forKey: enabledKey),
            domains: defaults.string(forKey: domainsKey) ?? ""
        )
    }

    /// Validated, deduplicated bare domain suffixes (e.g. "*.binolabs.com" -> "binolabs.com").
    /// Rejects any characters outside ASCII hostname syntax so generated PAC JS is injection-safe.
    public var normalizedDomains: [String] {
        var seen = Set<String>()
        var result: [String] = []
        let tokens = domains.split(whereSeparator: { $0 == "," || $0.isWhitespace })
        for raw in tokens {
            var token = String(raw).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if token.contains("..") { continue }
            if token.hasPrefix("*.") {
                token.removeFirst(2)
            } else if token.hasPrefix(".") {
                token.removeFirst()
            }
            if token.hasSuffix(".") {
                token.removeLast()
            }
            guard Self.isValidDomain(token) else { continue }
            if seen.insert(token).inserted {
                result.append(token)
            }
        }
        return result
    }

    /// True when domain-only PAC mode is enabled and at least one valid domain is configured.
    public var isActive: Bool {
        isEnabled && !normalizedDomains.isEmpty
    }

    static func isValidDomain(_ domain: String) -> Bool {
        guard !domain.isEmpty, domain.utf8.count <= 253, !domain.contains("..") else { return false }
        let hasAlnum = domain.unicodeScalars.contains {
            ("a"..."z").contains($0) || ("0"..."9").contains($0)
        }
        guard hasAlnum else { return false }
        return domain.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "-"
        }
    }

    /// Generates a standards-compliant PAC script that proxies matching domains and their
    /// subdomains through `proxyHost:proxyPort` and sends all other hosts `DIRECT`.
    public static func generatePACScript(proxyHost: String, proxyPort: Int, domains: [String]) -> String {
        let safeHost = proxyHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { $0.isASCII && !$0.isWhitespace && $0 != "\"" && $0 != "\\" && $0 != ";" }
        let formattedHost = safeHost.contains(":") && !safeHost.hasPrefix("[") ? "[\(safeHost)]" : safeHost
        let validDomains = domains.filter(isValidDomain)

        guard !formattedHost.isEmpty, (1...65535).contains(proxyPort), !validDomains.isEmpty else {
            return "function FindProxyForURL(url, host) {\n  return \"DIRECT\";\n}\n"
        }

        let conditions = validDomains.map { domain in
            "h === \"\(domain)\" || dnsDomainIs(h, \".\(domain)\")"
        }.joined(separator: " ||\n      ")

        let proxyDirective = "SOCKS5 \(formattedHost):\(proxyPort); SOCKS \(formattedHost):\(proxyPort)"
        return """
        function FindProxyForURL(url, host) {
          var h = (host || "").toLowerCase().replace(/\\.+$/, "");
          if (\(conditions)) {
            return "\(proxyDirective)";
          }
          return "DIRECT";
        }
        """
    }
}

public final class PACServer {
    public static let shared = PACServer()
    public static let defaultPort: UInt16 = 10801
    public static let urlPrefix = "http://127.0.0.1:\(defaultPort)/"

    public var isRunning: Bool { onQueueSync { running } }
    public var listeningPort: UInt16 { onQueueSync { activePort } }
    public var currentTargetHost: String { onQueueSync { targetHost } }
    public var currentTargetPort: Int { onQueueSync { targetPort } }
    public var currentPACURL: String? { onQueueSync { pacURL } }

    private var listener: NWListener?
    private var running = false
    private var activePort: UInt16 = defaultPort
    private var targetHost: String = ""
    private var targetPort: Int = 1080
    private var pacURL: String?
    private var scriptBody: Data = Data()
    private var generation: UInt64 = 0
    private let queue = DispatchQueue(label: "com.comfysocks.pacserver", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Void>()

    public init() {
        queue.setSpecific(key: queueKey, value: ())
    }

    private func onQueueSync<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return work()
        }
        return queue.sync(execute: work)
    }

    /// Starts (or restarts) the loopback PAC HTTP server and returns a cache-busted PAC URL.
    @discardableResult
    public func start(
        port: UInt16 = defaultPort,
        proxyHost: String,
        proxyPort: Int,
        domains: [String]
    ) throws -> String {
        stop()

        let script = ProxyRoutingSettings.generatePACScript(
            proxyHost: proxyHost,
            proxyPort: proxyPort,
            domains: domains
        )
        let bodyData = Data(script.utf8)

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback

        let listener: NWListener
        if port == 0 {
            listener = try NWListener(using: parameters)
        } else {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                throw NSError(domain: "PACServer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid port \(port)"])
            }
            listener = try NWListener(using: parameters, on: nwPort)
        }

        let readySem = DispatchSemaphore(value: 0)
        var startError: Error?

        onQueueSync {
            self.generation &+= 1
            self.scriptBody = bodyData
            self.targetHost = proxyHost
            self.targetPort = proxyPort
            self.listener = listener
        }

        listener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let boundPort = listener.port?.rawValue ?? port
                self.activePort = boundPort
                self.running = true
                let url = "http://127.0.0.1:\(boundPort)/proxy-\(self.generation).pac"
                self.pacURL = url
                LogStore.log(
                    level: .success,
                    category: "Proxy",
                    message: "Local PAC server active on \(url) (domains: \(domains.joined(separator: ", ")))"
                )
                readySem.signal()
            case .failed(let err):
                self.running = false
                startError = err
                LogStore.log(level: .error, category: "Proxy", message: "Local PAC server failed", details: err.localizedDescription)
                readySem.signal()
            case .cancelled:
                self.running = false
            default:
                break
            }
        }

        listener.start(queue: queue)
        _ = readySem.wait(timeout: .now() + 2.0)

        if let err = startError {
            stop()
            throw err
        }

        let url = onQueueSync {
            self.pacURL ?? "http://127.0.0.1:\(self.activePort)/proxy-\(self.generation).pac"
        }
        return url
    }

    public func stop() {
        onQueueSync {
            listener?.cancel()
            listener = nil
            running = false
            pacURL = nil
            targetHost = ""
            targetPort = 1080
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let body = self.scriptBody
            let headers =
                "HTTP/1.1 200 OK\r\n" +
                "Content-Type: application/x-ns-proxy-autoconfig\r\n" +
                "Cache-Control: no-store, no-cache, must-revalidate\r\n" +
                "Content-Length: \(body.count)\r\n" +
                "Connection: close\r\n\r\n"
            var response = Data(headers.utf8)
            response.append(body)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
