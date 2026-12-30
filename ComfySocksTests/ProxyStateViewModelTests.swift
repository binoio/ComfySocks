//
//  ProxyStateViewModelTests.swift
//  ComfySocksTests
//

import AppKit
import XCTest
@testable import ComfySocks

final class MockNetworkProxyManager: NetworkProxyManagerProtocol {
    var defaultDeviceToReturn: String? = "en0"
    var interfacesToReturn: [NetworkInterface] = [
        NetworkInterface(name: "Wi-Fi", device: "en0", isPrimary: true),
        NetworkInterface(name: "USB 10/100/1000 LAN", device: "en5", isPrimary: false)
    ]
    var socksConfigToReturn = ProxyConfig(host: "127.0.0.1", port: 1080, isEnabled: false)

    var toggleCalledCount = 0
    var setProxyStateCalledCount = 0
    var failEnable = false
    var failRead = false
    var bridgePort: Int?
    func readSOCKSProxy(for interfaceName: String) -> ProxyConfig? {
        failRead ? nil : socksConfigToReturn
    }
    var lastAuthUsed = false
    var lastUsername = ""
    var lastPassword = ""

    func fetchDefaultDevice() -> String? {
        return defaultDeviceToReturn
    }

    func fetchAllInterfaces() -> [NetworkInterface] {
        return interfacesToReturn
    }

    func getSOCKSProxy(for interfaceName: String) -> ProxyConfig {
        return socksConfigToReturn
    }

    func setSOCKSProxy(for interfaceName: String, host: String, port: Int, useAuthentication: Bool, username: String, password: String) -> Bool {
        socksConfigToReturn.host = host
        socksConfigToReturn.port = bridgePort ?? port
        socksConfigToReturn.isAuthenticated = useAuthentication
        socksConfigToReturn.username = username
        socksConfigToReturn.password = password
        lastAuthUsed = useAuthentication
        lastUsername = username
        lastPassword = password
        return true
    }

    func setSOCKSProxyState(for interfaceName: String, enabled: Bool) -> Bool {
        setProxyStateCalledCount += 1
        socksConfigToReturn.isEnabled = enabled
        return !(enabled && failEnable)
    }

    func disableHTTPProxies(for interfaceName: String) {}

    func toggleSOCKSProxy(for interfaceName: String, host: String, port: Int, useAuthentication: Bool, username: String, password: String) -> ProxyConfig {
        toggleCalledCount += 1
        socksConfigToReturn.isEnabled.toggle()
        socksConfigToReturn.host = host
        socksConfigToReturn.port = port
        socksConfigToReturn.isAuthenticated = useAuthentication
        socksConfigToReturn.username = username
        socksConfigToReturn.password = password
        lastAuthUsed = useAuthentication
        lastUsername = username
        lastPassword = password
        return socksConfigToReturn
    }

    var disableAllCalledCount = 0
    var lastPriorityInterface: String? = nil
    var resetSafariCalledCount = 0

    func disableAllSOCKSProxies(priorityInterfaceName: String?) {
        disableAllCalledCount += 1
        lastPriorityInterface = priorityInterfaceName
        socksConfigToReturn.isEnabled = false
    }

    @discardableResult
    func resetSafariNetworking(synchronous: Bool) -> Int {
        resetSafariCalledCount += 1
        return 1
    }
}

@MainActor
final class ProxyStateViewModelTests: XCTestCase {
    var mockManager: MockNetworkProxyManager!
    var viewModel: ProxyStateViewModel!

    /// Tests run inside the real app host and share its defaults domain; snapshot and restore
    /// every key they touch so running the suite never wipes the user's saved proxy settings.
    static let isolatedDefaultsKeys = [
        "sockystick.defaultMode", "sockystick.sshProfile", "sockystick.proxyHost", "sockystick.proxyPort", "sockystick.useAuthentication",
        "sockystick.proxyUsername", "sockystick.proxyPassword", "sockystick.autoStartProxyOnLaunch",
        "sockystick.hideStatusBar", "sockystick.hideDockIcon", "sockystick.resetSafariNetworkingOnToggle",
        LANDNSSettings.enabledKey, LANDNSSettings.serverKey, LANDNSSettings.domainsKey
    ]
    private var savedDefaults: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in Self.isolatedDefaultsKeys {
            if let value = UserDefaults.standard.object(forKey: key) { savedDefaults[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
        KeychainHelper.shared.deletePassword(forAccount: "socks5_password_test")
        mockManager = MockNetworkProxyManager()
        viewModel = ProxyStateViewModel(proxyManager: mockManager, keychainAccount: "socks5_password_test")
        viewModel.probe = { _, _ in nil }
        viewModel.useAuthentication = false
        viewModel.proxyUsername = ""
        viewModel.proxyPassword = ""
    }

    override func tearDown() {
        KeychainHelper.shared.deletePassword(forAccount: "socks5_password_test")
        viewModel = nil
        mockManager = nil
        for key in Self.isolatedDefaultsKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    func testSSHIsolatedFromPasswordAndQRAndReconnects() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.proxyUsername = "synthetic"
        viewModel.proxyPassword = "synthetic-secret"
        viewModel.ssh.mode = .config
        viewModel.ssh.alias = "homelab"
        XCTAssertNil(viewModel.currentConfig.shadowrocketURI())
        viewModel.toggleProxy()
        try await waitForSSH()
        XCTAssertTrue(viewModel.isProxyEnabled)
        XCTAssertEqual(mockManager.socksConfigToReturn.host, "127.0.0.1")
        XCTAssertEqual(mockManager.socksConfigToReturn.port, 54001)
        XCTAssertFalse(mockManager.lastAuthUsed)
        XCTAssertEqual(mockManager.lastPassword, "")
        XCTAssertEqual(mockManager.lastUsername, "")
        tunnel.running = false
        viewModel.refreshStatus()
        try await waitForSSH()
        XCTAssertEqual(mockManager.socksConfigToReturn.port, 54002)
        viewModel.toggleProxy()
        XCTAssertFalse(tunnel.running)
        XCTAssertFalse(viewModel.isProxyEnabled)
    }

    // The SSH process can survive sleep even when the remote session is dead.
    func testWakeReplacesRunningSSHConfigTunnelAndRespectsStop() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.mode = .config
        viewModel.ssh.alias = "homelab"
        viewModel.toggleProxy()
        try await waitForSSH()
        XCTAssertTrue(tunnel.running)

        try await simulateWake()
        XCTAssertEqual(tunnel.starts, 2)
        XCTAssertEqual(mockManager.socksConfigToReturn.port, 54002)
        XCTAssertTrue(viewModel.isProxyEnabled)

        viewModel.toggleProxy()
        try await simulateWake()
        XCTAssertEqual(tunnel.starts, 2)
        XCTAssertFalse(viewModel.isProxyEnabled)
    }

    func testWakeRetriesWhenInterfacesReturn() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.mode = .config
        viewModel.ssh.alias = "homelab"
        viewModel.toggleProxy()
        try await waitForSSH()

        let interfaces = mockManager.interfacesToReturn
        mockManager.interfacesToReturn = []
        try await simulateWake()
        XCTAssertFalse(tunnel.running)
        XCTAssertEqual(tunnel.starts, 1)

        mockManager.interfacesToReturn = interfaces
        viewModel.refreshStatus(silent: true)
        try await waitForSSH()
        XCTAssertEqual(tunnel.starts, 2)
        XCTAssertTrue(viewModel.isProxyEnabled)

        mockManager.socksConfigToReturn.isEnabled = false
        try await simulateWake()
        XCTAssertFalse(tunnel.running)
        XCTAssertFalse(viewModel.sshLocked)
        XCTAssertFalse(viewModel.isProxyEnabled)
    }

    // A different service can be listed before Wi-Fi returns. Never transfer or forget the tunnel.
    func testWakeWaitsForOriginalServiceAndShowsDisconnected() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.mode = .config
        viewModel.ssh.alias = "homelab"
        viewModel.toggleProxy()
        try await waitForSSH()

        let wifi = mockManager.interfacesToReturn.removeFirst()
        try await simulateWake()
        XCTAssertTrue(viewModel.sshLocked)
        XCTAssertEqual(viewModel.connectionStatus.label, "Proxy Disconnected")
        XCTAssertTrue(viewModel.displayedStatusMessage.contains("disconnected"))
        XCTAssertEqual(tunnel.starts, 1)

        mockManager.interfacesToReturn.append(wifi)
        viewModel.refreshStatus(silent: true)
        try await waitForSSH()
        XCTAssertEqual(viewModel.activeInterface?.name, wifi.name)
        XCTAssertEqual(tunnel.starts, 2)
        XCTAssertEqual(mockManager.resetSafariCalledCount, 2)
    }

    func testWakeReadFailureRetainsOwnershipUntilForwardingSucceeds() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.mode = .config
        viewModel.ssh.alias = "homelab"
        viewModel.resetSafariNetworkingOnToggle = false
        viewModel.toggleProxy()
        try await waitForSSH()

        mockManager.failRead = true
        try await simulateWake()
        XCTAssertTrue(viewModel.sshLocked)
        XCTAssertEqual(viewModel.connectionStatus.label, "Proxy Disconnected")
        mockManager.failRead = false
        viewModel.probe = { config, verify in
            XCTAssertTrue(verify)
            XCTAssertEqual(config.port, 54002)
            return "Forwarding rejected"
        }
        viewModel.refreshStatus(silent: true)
        try await waitForSSH()
        XCTAssertEqual(viewModel.connectionStatus.label, "Proxy Disconnected")
        XCTAssertTrue(viewModel.displayedStatusMessage.contains("disconnected"))
        XCTAssertFalse(tunnel.running)
        XCTAssertTrue(viewModel.sshLocked)
        XCTAssertEqual(mockManager.resetSafariCalledCount, 0)
        viewModel.refreshStatus(silent: true)
        XCTAssertFalse(viewModel.sshBusy)

        viewModel.probe = { _, verify in
            XCTAssertTrue(verify)
            return nil
        }
        let retry = Date().addingTimeInterval(16)
        viewModel.now = { retry }
        viewModel.refreshStatus(silent: true)
        try await waitForSSH()
        XCTAssertEqual(viewModel.connectionStatus, .reachable)
        XCTAssertEqual(tunnel.starts, 3)
    }

    func testWakeVerifiesBridgeAndBoundsRestartsWhenDestinationBlocked() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.mode = .config
        viewModel.ssh.alias = "homelab"
        viewModel.lanDNSEnabled = true
        mockManager.bridgePort = 10800
        viewModel.toggleProxy()
        try await waitForSSH()

        var attempts = 0
        viewModel.probe = { config, verify in
            XCTAssertTrue(verify)
            XCTAssertEqual(config.port, 10800)
            attempts += 1
            return attempts < 3 ? "Blocked" : nil
        }
        try await simulateWake()
        let firstRetry = Date().addingTimeInterval(16)
        viewModel.now = { firstRetry }
        viewModel.refreshStatus(silent: true)
        try await waitForSSH()
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(tunnel.running)
        XCTAssertEqual(viewModel.connectionStatus.label, "Proxy Disconnected")

        viewModel.now = { firstRetry.addingTimeInterval(16) }
        viewModel.refreshStatus(silent: true)
        for _ in 0..<100 where attempts < 3 { await Task.yield() }
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(tunnel.starts, 3)
        XCTAssertEqual(viewModel.connectionStatus, .reachable)
    }

    // A late success from the previous port must never turn a stopped proxy green.
    func testStopDuringWakeVerificationIgnoresLateSuccess() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.mode = .config
        viewModel.ssh.alias = "homelab"
        viewModel.toggleProxy()
        try await waitForSSH()

        let started = expectation(description: "Wake probe started")
        var pending: CheckedContinuation<String?, Never>?
        viewModel.probe = { _, verify in
            XCTAssertTrue(verify)
            return await withCheckedContinuation {
                pending = $0
                started.fulfill()
            }
        }
        try await simulateWake(waitForProbe: false)
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(viewModel.connectionStatus, .checking)
        viewModel.toggleProxy()
        try XCTUnwrap(pending).resume(returning: nil)
        await Task.yield()
        XCTAssertEqual(viewModel.connectionStatus, .disabled)
        XCTAssertFalse(tunnel.running)
    }

    private func simulateWake(waitForProbe: Bool = true) async throws {
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        // Drain the main queue so the wake subscriber has run before checking sshBusy.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        try await waitForSSH(waitForProbe: waitForProbe)
    }

    func testSSHFailureAndCancellationLeaveProxyOff() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.enabled = true
        tunnel.fail = true
        viewModel.toggleProxy()
        try await waitForSSH()
        XCTAssertEqual(viewModel.displayedStatusMessage, "Untrusted host")
        tunnel.fail = false
        viewModel.toggleProxy()
        viewModel.toggleProxy()
        await Task.yield()
        XCTAssertFalse(tunnel.running)
        XCTAssertEqual(mockManager.setProxyStateCalledCount, 0)
        XCTAssertFalse(viewModel.isProxyEnabled)
    }

    private func waitForSSH(waitForProbe: Bool = true) async throws {
        // The forwarding probe runs in its own task after SSH startup completes.
        for _ in 0..<100 {
            if !viewModel.sshBusy && (!waitForProbe || viewModel.connectionStatus != .checking) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(viewModel.sshBusy)
    }

    /// networksetup may activate the local endpoint before the explicit state change fails.
    func testSSHSetupFailureRollsBackListenerAndProxy() async throws {
        let tunnel = MockTunnel()
        viewModel.tunnel = tunnel
        viewModel.ssh.enabled = true
        mockManager.failEnable = true
        viewModel.toggleProxy()
        try await waitForSSH()
        XCTAssertFalse(mockManager.socksConfigToReturn.isEnabled)
        XCTAssertFalse(tunnel.running)
    }

    func testDefaultConnectionAppliesOnNextLaunchOnly() {
        XCTAssertNil(viewModel.defaultMode)
        viewModel.ssh.alias = "homelab"
        viewModel.ssh.host = "manual.example"
        viewModel.ssh.mode = .manual
        viewModel.defaultMode = .config
        XCTAssertEqual(viewModel.ssh.mode, .manual)
        XCTAssertEqual(mockManager.setProxyStateCalledCount, 0)

        func relaunch() {
            viewModel = ProxyStateViewModel(proxyManager: mockManager, keychainAccount: "socks5_password_test")
        }
        relaunch()
        XCTAssertEqual(viewModel.ssh.mode, .config)
        XCTAssertEqual(viewModel.ssh.alias, "homelab")
        XCTAssertEqual(viewModel.ssh.host, "manual.example")
        viewModel.ssh.mode = .socks
        relaunch()
        XCTAssertEqual(viewModel.ssh.mode, .config)

        viewModel.defaultMode = nil
        viewModel.ssh.mode = .manual
        relaunch()
        XCTAssertNil(viewModel.defaultMode)
        XCTAssertEqual(viewModel.ssh.mode, .manual)
        viewModel.defaultMode = .socks
        relaunch()
        XCTAssertEqual(viewModel.ssh.mode, .socks)
    }

    func testInitialState() {
        XCTAssertEqual(viewModel.availableInterfaces.count, 2)
        XCTAssertEqual(viewModel.activeInterface?.name, "Wi-Fi")
        XCTAssertFalse(viewModel.isProxyEnabled)
        XCTAssertFalse(viewModel.hideDockIcon)
    }

    func testToggleProxyUnauthenticated() {
        XCTAssertFalse(viewModel.isProxyEnabled)

        viewModel.toggleProxy()

        XCTAssertTrue(viewModel.isProxyEnabled)
        XCTAssertEqual(mockManager.toggleCalledCount, 1)
        XCTAssertFalse(mockManager.lastAuthUsed)
        XCTAssertTrue(viewModel.statusMessage.contains("SOCKS5 Enabled"))
    }

    func testToggleProxyAuthenticated() {
        viewModel.useAuthentication = true
        viewModel.proxyUsername = "alice"
        viewModel.proxyPassword = "secretpassword"

        viewModel.toggleProxy()

        XCTAssertTrue(viewModel.isProxyEnabled)
        XCTAssertTrue(mockManager.lastAuthUsed)
        XCTAssertEqual(mockManager.lastUsername, "alice")
        XCTAssertEqual(mockManager.lastPassword, "secretpassword")
        XCTAssertTrue(viewModel.statusMessage.contains("Auth: alice"))
    }

    func testSelectInterface() {
        let lan = mockManager.interfacesToReturn[1]
        viewModel.selectInterface(lan)

        XCTAssertEqual(viewModel.activeInterface?.name, "USB 10/100/1000 LAN")
    }

    func testApplyPreset() {
        viewModel.applyPreset(host: "10.0.0.9", port: 9050)

        XCTAssertEqual(viewModel.proxyHost, "10.0.0.9")
        XCTAssertEqual(viewModel.proxyPortString, "9050")
        XCTAssertEqual(viewModel.parsedPort, 9050)
    }

    func testDisableProxyOnQuit() {
        // Enable proxy first
        viewModel.toggleProxy()
        XCTAssertTrue(viewModel.isProxyEnabled)

        // Trigger quit cleanup
        viewModel.disableProxyOnQuit()

        XCTAssertFalse(viewModel.isProxyEnabled)
        XCTAssertEqual(mockManager.disableAllCalledCount, 1)
        XCTAssertEqual(mockManager.lastPriorityInterface, "Wi-Fi")
        XCTAssertEqual(viewModel.statusMessage, "SOCKS5 Proxy Disabled")
    }

    /// The previous status dot left only one sock shaft across the middle of the icon.
    func testMenuBarIconsShowOneOrTwoSocks() throws {
        for (icon, expected) in [(MenuBarIcon.disconnected, 1), (MenuBarIcon.connected, 2)] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(icon.tiffRepresentation)))
            let row = bitmap.pixelsHigh / 2
            let ink = (0..<bitmap.pixelsWide).map { x in
                (bitmap.colorAt(x: x, y: row)?.alphaComponent ?? 0) > 0.5
            }
            let shafts = ink.split(separator: false)
            XCTAssertEqual(shafts.count, expected)
            XCTAssertTrue(shafts.allSatisfy { $0.count >= bitmap.pixelsWide / 6 })
        }
    }

    func testMenuBarIconsExistAndAreTemplates() {
        let disconnectedIcon = MenuBarIcon.disconnected
        XCTAssertNotNil(disconnectedIcon)
        XCTAssertEqual(disconnectedIcon.size.width, 18.0)
        XCTAssertEqual(disconnectedIcon.size.height, 18.0)
        XCTAssertTrue(disconnectedIcon.isTemplate)

        let connectedIcon = MenuBarIcon.connected
        XCTAssertNotNil(connectedIcon)
        XCTAssertEqual(connectedIcon.size.width, 18.0)
        XCTAssertEqual(connectedIcon.size.height, 18.0)
        XCTAssertTrue(connectedIcon.isTemplate)
    }

    func testStatusBarPreference() {
        XCTAssertFalse(viewModel.hideStatusBar)
        viewModel.hideStatusBar = true
        viewModel = ProxyStateViewModel(proxyManager: mockManager, keychainAccount: "socks5_password_test")
        XCTAssertTrue(viewModel.hideStatusBar)
        viewModel.hideStatusBar = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "sockystick.hideStatusBar"))
    }

    func testHideDockIconToggleAndPersistence() {
        XCTAssertFalse(viewModel.hideDockIcon)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "sockystick.hideDockIcon"))

        viewModel.hideDockIcon = true
        XCTAssertTrue(viewModel.hideDockIcon)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "sockystick.hideDockIcon"))

        viewModel.hideDockIcon = false
        XCTAssertFalse(viewModel.hideDockIcon)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "sockystick.hideDockIcon"))
    }

    func testApplyDockIconVisibility() {
        viewModel.hideDockIcon = true
        viewModel.applyDockIconVisibility()
        
        viewModel.hideDockIcon = false
        viewModel.applyDockIconVisibility()
    }

    func testResetSafariNetworkingOnToggleDefaultAndBehavior() {
        XCTAssertTrue(viewModel.resetSafariNetworkingOnToggle)
        XCTAssertEqual(mockManager.resetSafariCalledCount, 0)

        // Turning ON resets Safari Networking
        viewModel.toggleProxy()
        XCTAssertTrue(viewModel.isProxyEnabled)
        XCTAssertEqual(mockManager.resetSafariCalledCount, 1)

        // Turning OFF resets Safari Networking
        viewModel.toggleProxy()
        XCTAssertFalse(viewModel.isProxyEnabled)
        XCTAssertEqual(mockManager.resetSafariCalledCount, 2)

        // When disabled in settings, toggling does not reset Safari Networking
        viewModel.resetSafariNetworkingOnToggle = false
        viewModel.toggleProxy()
        XCTAssertTrue(viewModel.isProxyEnabled)
        XCTAssertEqual(mockManager.resetSafariCalledCount, 2)

        // Quit when enabled respects setting
        viewModel.disableProxyOnQuit()
        XCTAssertEqual(mockManager.resetSafariCalledCount, 2)

        // Re-enable setting and verify quit resets Safari Networking once when proxy was active
        viewModel.resetSafariNetworkingOnToggle = true
        viewModel.toggleProxy()
        XCTAssertEqual(mockManager.resetSafariCalledCount, 3)
        viewModel.disableProxyOnQuit()
        XCTAssertEqual(mockManager.resetSafariCalledCount, 4)
        // Second quit call while already disabled should not reset Safari again
        viewModel.disableProxyOnQuit()
        XCTAssertEqual(mockManager.resetSafariCalledCount, 4)
    }
}
