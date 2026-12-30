//
//  SOCKS5BridgeServerTests.swift
//  ComfySocksTests
//

import XCTest
import Network
@testable import ComfySocks

final class SOCKS5BridgeServerTests: XCTestCase {

    func testProbeAcceptsUnauthenticatedServerWhenCredentialsAreConfigured() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        defer { listener.cancel() }

        let ready = expectation(description: "SOCKS5 server ready")
        let queue = DispatchQueue(label: "test.probe.server")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { greeting, _, _, _ in
                XCTAssertEqual(greeting, Data([0x05, 0x02, 0x00, 0x02]))
                connection.send(content: Data([0x05, 0x00]), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        listener.start(queue: queue)
        await fulfillment(of: [ready], timeout: 3)

        let port = try XCTUnwrap(listener.port)
        let config = ProxyConfig(host: "127.0.0.1", port: Int(port.rawValue), isEnabled: true,
                                 isAuthenticated: true, username: "testuser", password: "testpassword")
        let error = await SOCKS5Probe.check(config)
        XCTAssertNil(error)
    }

    // A greeting can succeed on a stale SSH listener even though CONNECT fails.
    func testWakeProbeRequiresCompleteSuccessfulForward() async throws {
        for reply: [UInt8] in [[5, 5, 0, 1, 0, 0, 0, 0, 0, 0], [5, 0, 0, 1], [5, 0, 0, 1, 0, 0, 0, 0, 0, 0]] {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .loopback
            let listener = try NWListener(using: parameters, on: .any)
            defer { listener.cancel() }
            let queue = DispatchQueue(label: "test.forward")
            let ready = expectation(description: "SOCKS listener ready")
            listener.stateUpdateHandler = { state in
                if case .ready = state { ready.fulfill() }
            }
            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 3, maximumLength: 3) { greeting, _, _, _ in
                    XCTAssertEqual(greeting, Data([5, 1, 0]))
                    connection.send(
                        content: Data([5, 0]),
                        completion: .contentProcessed { _ in
                            let host = Array("raw.githubusercontent.com".utf8)
                            let request = Data([5, 1, 0, 3, UInt8(host.count)] + host + [1, 187])
                            connection.receive(minimumIncompleteLength: request.count, maximumLength: request.count) {
                                data, _, _, _ in
                                XCTAssertEqual(data, request)
                                connection.send(
                                    content: Data(reply),
                                    completion: .contentProcessed { _ in
                                        connection.cancel()
                                    })
                            }
                        })
                }
            }
            listener.start(queue: queue)
            await fulfillment(of: [ready], timeout: 3)
            let config = ProxyConfig(port: Int(try XCTUnwrap(listener.port).rawValue))
            let error = await SOCKS5Probe.check(config, verifyForwarding: true)
            XCTAssertEqual(error == nil, reply[1] == 0 && reply.count == 10)
        }
    }

    override func tearDown() {
        super.tearDown()
    }

    private func waitUntil(_ condition: () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !condition() && Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    func testServerStartAndStop() async throws {
        let bridge = SOCKS5BridgeServer()
        defer { bridge.stop() }
        bridge.stop()
        XCTAssertFalse(bridge.isRunning)

        XCTAssertNoThrow(try bridge.start(
            port: 10899,
            upstreamHost: "127.0.0.1",
            upstreamPort: 1080,
            username: "testuser",
            password: "testpassword"
        ))

        let running = try await waitUntil { bridge.isRunning }
        XCTAssertTrue(running, "Bridge listener should become ready")
        XCTAssertEqual(bridge.listeningPort, 10899)
        bridge.stop()
        XCTAssertFalse(bridge.isRunning)
    }

    func testStopCancelsActiveClientConnections() async throws {
        let bridge = SOCKS5BridgeServer()
        defer { bridge.stop() }

        XCTAssertNoThrow(try bridge.start(
            port: 10898,
            upstreamHost: "127.0.0.1",
            upstreamPort: 1080,
            username: "testuser",
            password: "testpassword"
        ))

        let running = try await waitUntil { bridge.isRunning }
        XCTAssertTrue(running, "Bridge listener should become ready")

        let client = NWConnection(host: "127.0.0.1", port: 10898, using: .tcp)
        defer { client.cancel() }
        client.start(queue: DispatchQueue(label: "test.client"))
        let connected = try await waitUntil { bridge.activeConnectionCount >= 1 }
        XCTAssertTrue(connected, "Client should connect and be tracked")

        bridge.stop()
        XCTAssertFalse(bridge.isRunning)
        XCTAssertEqual(bridge.activeConnectionCount, 0)
    }

    func testUnreachableUpstreamFailsFastInsteadOfHanging() throws {
        let bridge = SOCKS5BridgeServer()
        defer { bridge.stop() }
        // Port 9 on loopback has no listener, so the upstream connection is refused.
        try bridge.start(port: 10897, upstreamHost: "127.0.0.1", upstreamPort: 9, username: "", password: "")

        let replied = XCTestExpectation(description: "Client receives SOCKS5 failure reply")
        let clientQueue = DispatchQueue(label: "test.refused.client")
        func attempt(_ remaining: Int) {
            let client = NWConnection(host: "127.0.0.1", port: 10897, using: .tcp)
            client.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    var req = Data([0x05, 0x01, 0x00, 0x05, 0x01, 0x00, 0x03, 11])
                    req.append(contentsOf: Array("example.com".utf8))
                    req.append(contentsOf: [0x01, 0xBB])
                    client.send(content: req, completion: .contentProcessed { _ in })
                    client.receive(minimumIncompleteLength: 12, maximumLength: 64) { data, _, _, _ in
                        if let data = data, data.count >= 12 {
                            XCTAssertEqual(Array(data.prefix(2)), [0x05, 0x00])   // greeting reply
                            XCTAssertEqual(data[3], 0x05)                       // connection refused
                            replied.fulfill()
                        }
                        client.cancel()
                    }
                case .waiting, .failed:
                    client.cancel()
                    if remaining > 0 { clientQueue.asyncAfter(deadline: .now() + 0.1) { attempt(remaining - 1) } }
                default: break
                }
            }
            client.start(queue: clientQueue)
        }
        attempt(20)
        wait(for: [replied], timeout: 5)
    }
}
