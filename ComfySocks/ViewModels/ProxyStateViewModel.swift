//
//  ProxyStateViewModel.swift
//  ComfySocks
//

import Foundation
import Combine
import SwiftUI
import AppKit
import ServiceManagement

@MainActor
public final class ProxyStateViewModel: ObservableObject {
    @Published public var activeInterface: NetworkInterface?
    @Published public var availableInterfaces: [NetworkInterface] = []
    
    static var isTestHost: Bool {
        #if DEBUG
        return NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.arguments.contains("-isolatedUITest")
        #else
        return NSClassFromString("XCTestCase") != nil
        #endif
    }

    static let defaultModeKey = "sockystick.defaultMode"
    /// A nil preference restores the last selected profile, as in earlier releases.
    @Published var defaultMode: SSHProfile.Mode? {
        didSet {
            guard !Self.isTestHost || !(proxyManager is NetworkProxyManager) else { return }
            UserDefaults.standard.set(defaultMode?.rawValue, forKey: Self.defaultModeKey)
        }
    }

    static let sshKey = "sockystick.sshProfile"
    @Published var ssh = SSHProfile() {
        didSet {
            guard !Self.isTestHost || !(proxyManager is NetworkProxyManager) else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(ssh), forKey: Self.sshKey)
            sshMessage = nil
        }
    }
    var tunnel: SSHForwarding = SSHTunnel()
    @Published private var sshTask: Task<Void, Never>?
    private var sshInterface: String?
    private var sshPort: Int?
    var now: () -> Date = Date.init
    private var retryAfter = Date.distantPast
    private enum WakeRecovery { case idle, verifying, retrying }
    private var wakeRecovery = WakeRecovery.idle
    var probe: @MainActor (ProxyConfig, Bool) async -> String? = SOCKS5Probe.check
    @Published private(set) var sshMessage: String?
    var sshBusy: Bool { sshTask != nil }
    var sshLocked: Bool { sshBusy || sshInterface != nil }
    var toggleTitle: String {
        if sshBusy { return "Cancel SSH Connection" }
        if ssh.enabled { return isProxyEnabled || sshLocked ? "Turn Off Proxy" : "Connect SSH Tunnel" }
        return isProxyEnabled ? "Turn Off SOCKS5 Proxy" : "Turn On SOCKS5 Proxy"
    }

    @Published public var proxyHost: String
    @Published public var proxyPortString: String
    @Published public var useAuthentication: Bool
    @Published public var proxyUsername: String
    @Published public var proxyPassword: String

    @Published var hideStatusBar = false {
        didSet {
            guard !Self.isTestHost || !(proxyManager is NetworkProxyManager) else { return }
            UserDefaults.standard.set(hideStatusBar, forKey: "sockystick.hideStatusBar")
        }
    }

    @Published public var hideDockIcon: Bool {
        didSet {
            UserDefaults.standard.set(hideDockIcon, forKey: "sockystick.hideDockIcon")
            LogStore.log(level: .info, category: "Settings", message: "Hide Dock icon changed to \(hideDockIcon)")
            applyDockIconVisibility()
        }
    }

    @Published public var autoStartProxyOnLaunch: Bool {
        didSet {
            UserDefaults.standard.set(autoStartProxyOnLaunch, forKey: "sockystick.autoStartProxyOnLaunch")
            LogStore.log(level: .info, category: "Settings", message: "Auto-start proxy on launch changed to \(autoStartProxyOnLaunch)")
        }
    }

    @Published public var resetSafariNetworkingOnToggle: Bool {
        didSet {
            UserDefaults.standard.set(resetSafariNetworkingOnToggle, forKey: "sockystick.resetSafariNetworkingOnToggle")
            LogStore.log(level: .info, category: "Settings", message: "Reset Safari networking on toggle changed to \(resetSafariNetworkingOnToggle)")
        }
    }

    /// Resolve hostnames via the LAN DNS server (e.g. Pi-hole) in the local bridge before forwarding.
    @Published public var lanDNSEnabled: Bool = LANDNSSettings.load().isEnabled {
        didSet {
            guard lanDNSEnabled != oldValue else { return }
            UserDefaults.standard.set(lanDNSEnabled, forKey: LANDNSSettings.enabledKey)
            LogStore.log(level: .info, category: "Settings", message: "LAN DNS resolution changed to \(lanDNSEnabled)")
            applyLANDNSSettings()
        }
    }

    /// Explicit LAN DNS server; empty auto-detects the system's private IPv4 resolver.
    @Published public var lanDNSServer: String = LANDNSSettings.load().server {
        didSet { UserDefaults.standard.set(lanDNSServer.trimmingCharacters(in: .whitespaces), forKey: LANDNSSettings.serverKey) }
    }

    /// Domain suffixes to resolve on the LAN; empty means all hostnames.
    @Published public var lanDNSDomains: String = LANDNSSettings.load().domains {
        didSet { UserDefaults.standard.set(lanDNSDomains, forKey: LANDNSSettings.domainsKey) }
    }

    /// Detected LAN DNS server shown as the placeholder in Settings.
    public var detectedLANDNSServer: String {
        LANDNSResolver.systemLANDNSServer() ?? "none detected"
    }

    /// Restarts the bridge with the current LAN DNS settings when the proxy is on.
    public func applyLANDNSSettings() {
        guard isProxyEnabled, !ssh.enabled || sshLocked else { return }
        setProxyState(true)
    }

    /// Route only matching domains through the proxy via a local PAC script; all other traffic goes DIRECT.
    @Published public var onlyProxyMatchingDomains: Bool = ProxyRoutingSettings.load().isEnabled {
        didSet {
            guard onlyProxyMatchingDomains != oldValue else { return }
            guard !Self.isTestHost || !(proxyManager is NetworkProxyManager) else { return }
            UserDefaults.standard.set(onlyProxyMatchingDomains, forKey: ProxyRoutingSettings.enabledKey)
            LogStore.log(level: .info, category: "Settings", message: "Only proxy matching domains changed to \(onlyProxyMatchingDomains)")
            applyRoutingSettings()
        }
    }

    /// Comma/space-separated domains to route through the proxy when `onlyProxyMatchingDomains` is on (e.g. `*.binolabs.com`).
    @Published public var matchingDomains: String = ProxyRoutingSettings.load().domains {
        didSet {
            guard !Self.isTestHost || !(proxyManager is NetworkProxyManager) else { return }
            UserDefaults.standard.set(matchingDomains, forKey: ProxyRoutingSettings.domainsKey)
        }
    }

    public var isDomainRoutingActive: Bool {
        ProxyRoutingSettings(isEnabled: onlyProxyMatchingDomains, domains: matchingDomains).isActive
    }

    /// Re-applies system proxy settings (PAC vs global SOCKS5) when the proxy is currently on.
    public func applyRoutingSettings() {
        guard isProxyEnabled, !ssh.enabled || sshLocked else { return }
        setProxyState(true)
    }

    @Published public var launchAtLogin: Bool = false {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                    LogStore.log(level: .success, category: "Settings", message: "Registered app for Launch at Login")
                } else {
                    try SMAppService.mainApp.unregister()
                    LogStore.log(level: .info, category: "Settings", message: "Unregistered app from Launch at Login")
                }
            } catch {
                let errStr = error.localizedDescription
                LogStore.log(level: .error, category: "Settings", message: "SMAppService operation failed", details: errStr)
                print("SMAppService toggle failed: \(errStr)")
            }
        }
    }

    @Published public var isProxyEnabled: Bool = false
    @Published public var statusMessage: String = "Ready"
    @Published public var isUpdating: Bool = false
    @Published public var lastRefreshTime: Date? = nil

    enum ConnectionStatus: Equatable {
        case disabled, checking, reachable
        case failed(String)
        case disconnected(String)

        var label: String {
            switch self {
            case .disabled: return "Proxy Disabled"
            case .checking: return "Checking Proxy…"
            case .reachable: return "SOCKS5 Reachable"
            case .failed: return "Proxy Check Failed"
            case .disconnected: return "Proxy Disconnected"
            }
        }
    }

    @Published private(set) var connectionStatus: ConnectionStatus = .disabled

    var displayedStatusMessage: String {
        if let sshMessage { return sshMessage }
        if case .disconnected(let message) = connectionStatus { return message }
        if case .failed(let message) = connectionStatus { return message }
        if connectionStatus == .checking { return connectionStatus.label }
        return statusMessage
    }

    public var parsedPort: Int {
        Int(proxyPortString.trimmingCharacters(in: .whitespaces)) ?? 1080
    }

    /// The proxy configuration currently entered in the UI.
    public var currentConfig: ProxyConfig {
        if ssh.enabled { return ProxyConfig(host: "", port: 0) }
        return ProxyConfig(
            host: proxyHost.trimmingCharacters(in: .whitespaces),
            port: parsedPort,
            isEnabled: isProxyEnabled,
            isAuthenticated: useAuthentication,
            username: proxyUsername,
            password: proxyPassword
        )
    }

    private let proxyManager: NetworkProxyManagerProtocol
    private let keychainAccount: String
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?
    private var lastContinuous = ContinuousClock.now
    private var lastAwake = SuspendingClock.now
    private var probeConfig: ProxyConfig?
    private var probeID: UUID?
    private var lastProbeTime: Date?

    public init(
        proxyManager: NetworkProxyManagerProtocol = NetworkProxyManager.shared,
        keychainAccount: String = "socks5_password"
    ) {
        self.proxyManager = proxyManager
        self.keychainAccount = keychainAccount

        // The unit test host must leave the user's real proxy and credentials alone.
        let isUnitTestHost = Self.isTestHost && proxyManager is NetworkProxyManager
        
        let savedHost = UserDefaults.standard.string(forKey: "sockystick.proxyHost") ?? "127.0.0.1"
        let savedPort = UserDefaults.standard.string(forKey: "sockystick.proxyPort") ?? "1080"
        let savedUser = UserDefaults.standard.string(forKey: "sockystick.proxyUsername") ?? ""
        let savedPass = isUnitTestHost ? "" : (KeychainHelper.shared.readPassword(forAccount: keychainAccount) ?? "")
        
        let hasAuth = (!savedUser.isEmpty || !savedPass.isEmpty) || UserDefaults.standard.bool(forKey: "sockystick.useAuthentication")
        let savedAutoStart = UserDefaults.standard.bool(forKey: "sockystick.autoStartProxyOnLaunch")
        let savedHideDockIcon = UserDefaults.standard.bool(forKey: "sockystick.hideDockIcon")
        let savedResetSafari: Bool
        if UserDefaults.standard.object(forKey: "sockystick.resetSafariNetworkingOnToggle") == nil {
            savedResetSafari = true
        } else {
            savedResetSafari = UserDefaults.standard.bool(forKey: "sockystick.resetSafariNetworkingOnToggle")
        }
        
        self.proxyHost = savedHost
        self.proxyPortString = savedPort
        self.useAuthentication = hasAuth
        self.proxyUsername = savedUser
        self.proxyPassword = savedPass
        self.hideDockIcon = savedHideDockIcon
        self.autoStartProxyOnLaunch = savedAutoStart
        self.resetSafariNetworkingOnToggle = savedResetSafari
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)

        guard !isUnitTestHost else { return }
        hideStatusBar = UserDefaults.standard.bool(forKey: "sockystick.hideStatusBar")
        if let data = UserDefaults.standard.data(forKey: Self.sshKey) {
            ssh = (try? JSONDecoder().decode(SSHProfile.self, from: data)) ?? SSHProfile(enabled: true)
        }
        defaultMode = UserDefaults.standard.string(forKey: Self.defaultModeKey).flatMap(SSHProfile.Mode.init(rawValue:))
        if let defaultMode { ssh.mode = defaultMode }
        setupPersistenceSubscribers()

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.sshInterface != nil else { return }
                self.beginWakeRecovery()
                self.refreshStatus(silent: true)
            }
            .store(in: &cancellables)
        
        refreshStatus()
        applyDockIconVisibility()

        // Ensure SOCKS5 proxy & local auth bridge are running if proxy is active or auto-start is set
        if (isProxyEnabled || savedAutoStart) && NSClassFromString("XCTestCase") == nil {
            LogStore.log(level: .info, category: "AppLaunch", message: "Ensuring SOCKS5 proxy & auth bridge active on launch")
            setProxyState(true, forceSafariReset: true)
        }

        startPeriodicRefresh()
    }

    private func setupPersistenceSubscribers() {
        $proxyHost
            .dropFirst()
            .sink { [weak self] host in
                UserDefaults.standard.set(host, forKey: "sockystick.proxyHost")
                if let self = self, self.isProxyEnabled {
                    self.scheduleProxyReconfiguration()
                }
            }
            .store(in: &cancellables)

        $proxyPortString
            .dropFirst()
            .sink { [weak self] port in
                UserDefaults.standard.set(port, forKey: "sockystick.proxyPort")
                if let self = self, self.isProxyEnabled {
                    self.scheduleProxyReconfiguration()
                }
            }
            .store(in: &cancellables)

        $useAuthentication
            .dropFirst()
            .sink { [weak self] useAuth in
                UserDefaults.standard.set(useAuth, forKey: "sockystick.useAuthentication")
                if let self = self, self.isProxyEnabled {
                    self.scheduleProxyReconfiguration()
                }
            }
            .store(in: &cancellables)

        $proxyUsername
            .dropFirst()
            .sink { [weak self] username in
                UserDefaults.standard.set(username, forKey: "sockystick.proxyUsername")
                if !username.isEmpty, let self = self, !self.useAuthentication {
                    self.useAuthentication = true
                }
                if let self = self, self.isProxyEnabled {
                    self.scheduleProxyReconfiguration()
                }
            }
            .store(in: &cancellables)

        $proxyPassword
            .dropFirst()
            .sink { [weak self] password in
                guard let self = self else { return }
                KeychainHelper.shared.savePassword(password, forAccount: self.keychainAccount)
                if !password.isEmpty, !self.useAuthentication {
                    self.useAuthentication = true
                }
                if self.isProxyEnabled {
                    self.scheduleProxyReconfiguration()
                }
            }
            .store(in: &cancellables)
    }

    private var reconfigurationPending = false

    private func scheduleProxyReconfiguration() {
        guard !reconfigurationPending else { return }
        reconfigurationPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.reconfigurationPending = false
            if self.isProxyEnabled { self.setProxyState(true) }
        }
    }

    deinit {
        timer?.invalidate()
    }

    public func startPeriodicRefresh() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatus(silent: true)
            }
        }
    }

    private func beginWakeRecovery() {
        guard ssh.enabled, sshInterface != nil else { return }
        // A reconnect already in flight may itself have slept through a network change.
        sshTask?.cancel()
        sshTask = nil
        sshMessage = nil
        tunnel.stop()
        sshPort = nil
        wakeRecovery = .verifying
        retryAfter = .distantPast
        markDisconnected("SSH disconnected. Waiting for the network.")
        LogStore.log(level: .info, category: "SSH", message: "Reconnecting SSH after sleep")
    }

    private func markDisconnected(_ message: String) {
        probeID = nil
        probeConfig = nil
        lastProbeTime = nil
        connectionStatus = .disconnected(message)
        statusMessage = message
    }

    public func refreshStatus(silent: Bool = false) {
        if !silent { isUpdating = true }
        defer {
            lastRefreshTime = Date()
            if !silent { isUpdating = false }
        }

        // App Nap can delay a timer too. Only the continuous clock includes system sleep.
        let continuous = ContinuousClock.now
        let awake = SuspendingClock.now
        let slept = (continuous - lastContinuous) - (awake - lastAwake)
        lastContinuous = continuous
        lastAwake = awake
        if slept > .seconds(1), wakeRecovery == .idle { beginWakeRecovery() }

        let interfaces = proxyManager.fetchAllInterfaces()
        self.availableInterfaces = interfaces

        if let owner = sshInterface {
            activeInterface = interfaces.first { $0.name == owner }
            guard activeInterface != nil else {
                markDisconnected("SSH disconnected. Waiting for \(owner).")
                return
            }
        } else if activeInterface == nil || !interfaces.contains(where: { $0.name == activeInterface?.name }) {
            let previousName = activeInterface?.name ?? "None"
            self.activeInterface = interfaces.first(where: { $0.isPrimary }) ?? interfaces.first
            if let newIface = activeInterface {
                LogStore.log(level: .info, category: "Network", message: "Active interface selected: \(newIface.name) (\(newIface.device))", details: "Previous selection: \(previousName)")
            }
        }

        if let currentIface = activeInterface {
            guard let currentProxy = proxyManager.readSOCKSProxy(for: currentIface.name) else {
                markDisconnected("Proxy disconnected. Could not read system proxy settings.")
                return
            }
            let prevEnabled = self.isProxyEnabled
            self.isProxyEnabled = currentProxy.isEnabled
            if ssh.enabled, let owner = sshInterface, !sshBusy {
                if !currentProxy.isEnabled {
                    stopSSH()
                } else if !tunnel.running, now() >= retryAfter {
                    sshPort = nil
                    connectSSH(on: owner, reset: false)
                }
            }
            checkConnection(currentProxy, force: !silent)

            let scopeSuffix = isDomainRoutingActive ? " (matching domains only)" : ""
            if currentProxy.isEnabled, sshInterface != nil {
                if connectionStatus == .reachable {
                    statusMessage = "SSH tunnel connected on \(currentIface.name)\(scopeSuffix)"
                } else {
                    statusMessage = connectionStatus.label
                }
            } else if currentProxy.isEnabled {
                let authStr = !ssh.enabled && useAuthentication ? " (Auth: \(proxyUsername))" : ""
                statusMessage = "SOCKS5 Proxy ENABLED on \(currentIface.name)\(authStr)\(scopeSuffix)"
            } else {
                statusMessage = "SOCKS5 Proxy Disabled on \(currentIface.name)"
            }

            if !silent && prevEnabled != currentProxy.isEnabled {
                LogStore.log(
                    level: currentProxy.isEnabled ? .success : .info,
                    category: "Status",
                    message: "Proxy status refresh: SOCKS5 is \(currentProxy.isEnabled ? "ENABLED" : "DISABLED") on \(currentIface.name)"
                )
            }
        } else {
            checkConnection(ProxyConfig())
            statusMessage = "No active network interfaces found"
            isProxyEnabled = false
            if !silent {
                LogStore.log(level: .warning, category: "Network", message: "No active network interface detected")
            }
        }
    }

    private func checkConnection(_ systemConfig: ProxyConfig, force: Bool = false) {
        guard systemConfig.isEnabled else {
            probeID = nil
            probeConfig = nil
            lastProbeTime = nil
            connectionStatus = .disabled
            return
        }

        var config = systemConfig
        let ownedSSH = ssh.enabled && sshInterface != nil
        let verifyForwarding = ownedSSH && wakeRecovery != .idle
        if ownedSSH {
            guard tunnel.running, let sshPort else {
                markDisconnected("SSH tunnel disconnected")
                return
            }
            // Check the endpoint applications actually use, including the LAN DNS bridge.
            guard systemConfig.host == "127.0.0.1",
                systemConfig.port == sshPort || (lanDNSEnabled && systemConfig.port == 10800)
            else {
                markDisconnected("SSH disconnected. System proxy points elsewhere.")
                return
            }
            config = ProxyConfig(port: systemConfig.port, isEnabled: true)
        } else if !ssh.enabled, systemConfig.host == "127.0.0.1", systemConfig.port == 10800,
           useAuthentication || lanDNSEnabled {
            config = currentConfig
            config.username = config.username.trimmingCharacters(in: .whitespaces)
        }

        if probeConfig == config {
            if probeID != nil { return }
            if !force, let lastProbeTime, now().timeIntervalSince(lastProbeTime) < 15 { return }
        } else {
            connectionStatus = .checking
        }

        let id = UUID()
        probeID = id
        probeConfig = config
        Task { [weak self] in
            guard let probe = self?.probe else { return }
            let error = await probe(config, verifyForwarding)
            guard let self, self.probeID == id else { return }
            self.probeID = nil
            self.lastProbeTime = self.now()
            if let error {
                let disconnected = ConnectionStatus.disconnected("SSH disconnected. Retrying in 15 seconds.")
                if self.connectionStatus != .failed(error), self.connectionStatus != disconnected {
                    LogStore.log(level: .error, category: "Proxy", message: error)
                }
                guard ownedSSH else {
                    self.connectionStatus = .failed(error)
                    return
                }
                self.connectionStatus = disconnected
                self.statusMessage = disconnected.label
                // A blocked update host should not cause an endless cycle of tunnel restarts.
                if self.wakeRecovery != .retrying {
                    if verifyForwarding { self.wakeRecovery = .retrying }
                    self.tunnel.stop()
                    self.sshPort = nil
                    self.retryAfter = self.now().addingTimeInterval(15)
                }
            } else {
                if ownedSSH, let owner = self.sshInterface {
                    self.statusMessage = "SSH tunnel connected on \(owner)"
                    if verifyForwarding {
                        self.wakeRecovery = .idle
                        self.resetSafariNetworkingIfEnabled()
                        LogStore.log(level: .success, category: "SSH", message: "Verified forwarding after sleep")
                    }
                }
                self.connectionStatus = .reachable
            }
        }
    }

    private func stopSSH() {
        wakeRecovery = .idle
        probeID = nil
        probeConfig = nil
        sshTask?.cancel()
        sshTask = nil
        tunnel.stop()
        sshPort = nil
        sshInterface = nil
        sshMessage = nil
        retryAfter = .distantPast
    }

    private func connectSSH(on name: String, reset: Bool) {
        guard !sshBusy else { return }
        let reconnecting = sshInterface != nil
        sshMessage = reconnecting ? "Reconnecting SSH…" : "Connecting SSH…"
        sshTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.sshTask = nil } }
            do {
                let port: Int
                if let existing = self.sshPort, self.tunnel.running {
                    port = existing
                } else {
                    port = try await self.tunnel.start(self.ssh)
                }
                try Task.checkCancellation()
                guard self.activeInterface?.name == name else {
                    throw SSHFailure("Network interface changed.")
                }
                if reconnecting {
                    // The user can turn the proxy off while SSH is authenticating.
                    guard let current = self.proxyManager.readSOCKSProxy(for: name) else {
                        throw SSHFailure("Could not read system proxy settings.")
                    }
                    guard current.isEnabled else {
                        self.stopSSH()
                        self.refreshStatus()
                        return
                    }
                }
                guard self.proxyManager.setSOCKSProxy(for: name, host: "127.0.0.1", port: port,
                    useAuthentication: false, username: "", password: "") else {
                    throw SSHFailure("Could not configure the system proxy.")
                }
                guard self.proxyManager.setSOCKSProxyState(for: name, enabled: true) else {
                    // Setting the endpoint may already have enabled it. Do not leave a dead proxy.
                    if !reconnecting {
                        _ = self.proxyManager.setSOCKSProxyState(for: name, enabled: false)
                        self.refreshStatus()
                    }
                    throw SSHFailure("Could not configure the system proxy.")
                }
                self.sshInterface = name
                self.sshPort = port
                self.sshMessage = nil
                self.refreshStatus()
                if reset { self.resetSafariNetworkingIfEnabled() }
            } catch {
                guard !Task.isCancelled else { return }
                self.tunnel.stop()
                self.retryAfter = self.now().addingTimeInterval(15)
                let reason = (error as? SSHFailure)?.message ?? "Could not start SSH."
                self.sshMessage = reconnecting ? "SSH disconnected. Retrying in 15 seconds." : reason
            }
        }
    }

    public func toggleProxy() {
        if ssh.enabled {
            setProxyState(!isProxyEnabled && !sshLocked)
            return
        }
        guard let currentIface = activeInterface else {
            statusMessage = "Error: No interface selected"
            LogStore.log(level: .error, category: "Toggle", message: "Cannot toggle proxy: No interface selected")
            return
        }

        let host = proxyHost.trimmingCharacters(in: .whitespaces)
        let port = parsedPort
        let username = proxyUsername.trimmingCharacters(in: .whitespaces)
        let password = proxyPassword

        guard !host.isEmpty else {
            statusMessage = "Error: Proxy IP/Host cannot be empty"
            LogStore.log(level: .error, category: "Validation", message: "Proxy host IP is empty")
            return
        }

        if useAuthentication && username.isEmpty {
            statusMessage = "Error: Username required for authentication"
            LogStore.log(level: .error, category: "Validation", message: "Authentication enabled but username is empty")
            return
        }

        isUpdating = true
        LogStore.log(
            level: .info,
            category: "Toggle",
            message: "User triggered proxy toggle for interface '\(currentIface.name)' target Host: \(host):\(port) (Auth: \(useAuthentication ? username : "No"))"
        )

        if (!username.isEmpty || !password.isEmpty) && !useAuthentication {
            useAuthentication = true
        }
        let effectiveAuth = useAuthentication

        let previousEnabled = isProxyEnabled
        let resultConfig = proxyManager.toggleSOCKSProxy(
            for: currentIface.name,
            host: host,
            port: port,
            useAuthentication: effectiveAuth,
            username: username,
            password: password
        )
        self.isProxyEnabled = resultConfig.isEnabled
        checkConnection(resultConfig, force: true)

        if resultConfig.isEnabled != previousEnabled {
            resetSafariNetworkingIfEnabled()
        }

        if resultConfig.isEnabled {
            let authLabel = effectiveAuth ? " (Auth: \(username))" : ""
            statusMessage = "SOCKS5 Enabled on \(currentIface.name) (\(host):\(port))\(authLabel)"
            LogStore.log(level: .success, category: "Toggle", message: statusMessage)
        } else {
            statusMessage = "SOCKS5 Disabled on \(currentIface.name)"
            LogStore.log(level: .info, category: "Toggle", message: statusMessage)
        }
        
        lastRefreshTime = Date()
        isUpdating = false
    }

    public func setProxyState(_ enable: Bool, forceSafariReset: Bool = false) {
        if ssh.enabled {
            if enable, let name = activeInterface?.name {
                connectSSH(on: name, reset: forceSafariReset || !isProxyEnabled)
            } else if !enable {
                if let name = sshInterface ?? activeInterface?.name, isProxyEnabled || sshInterface != nil {
                    guard proxyManager.setSOCKSProxyState(for: name, enabled: false) else {
                        sshMessage = "Could not disable the system proxy."
                        return
                    }
                    resetSafariNetworkingIfEnabled()
                }
                stopSSH()
                refreshStatus()
            }
            return
        }
        guard let currentIface = activeInterface else {
            LogStore.log(level: .error, category: "State", message: "Cannot set proxy state: No interface selected")
            return
        }
        let previousEnabled = isProxyEnabled
        let host = proxyHost.trimmingCharacters(in: .whitespaces)
        let port = parsedPort
        let username = proxyUsername.trimmingCharacters(in: .whitespaces)
        let password = proxyPassword

        if (!username.isEmpty || !password.isEmpty) && !useAuthentication {
            useAuthentication = true
        }
        let effectiveAuth = useAuthentication

        LogStore.log(level: .info, category: "State", message: "Explicit setProxyState(\(enable)) called for \(currentIface.name)")

        if enable {
            _ = proxyManager.setSOCKSProxy(
                for: currentIface.name,
                host: host,
                port: port,
                useAuthentication: effectiveAuth,
                username: username,
                password: password
            )
            _ = proxyManager.setSOCKSProxyState(for: currentIface.name, enabled: true)
        } else {
            _ = proxyManager.setSOCKSProxyState(for: currentIface.name, enabled: false)
        }
        refreshStatus()

        if (isProxyEnabled != previousEnabled) || (forceSafariReset && isProxyEnabled) {
            resetSafariNetworkingIfEnabled()
        }
    }

    public func disableProxyOnQuit() {
        guard !Self.isTestHost || !(proxyManager is NetworkProxyManager) else { return }
        LogStore.log(level: .info, category: "Lifecycle", message: "Application quit triggered: Disabling SOCKS5 proxy")
        let wasEnabled = isProxyEnabled
        let priority = activeInterface?.name
        proxyManager.disableAllSOCKSProxies(priorityInterfaceName: priority)
        stopSSH()
        SOCKS5BridgeServer.shared.stop()
        self.isProxyEnabled = false
        checkConnection(ProxyConfig())
        self.statusMessage = "SOCKS5 Proxy Disabled"
        if wasEnabled {
            resetSafariNetworkingIfEnabled(synchronous: true)
        }
    }

    private func resetSafariNetworkingIfEnabled(synchronous: Bool = false) {
        guard resetSafariNetworkingOnToggle else { return }
        _ = proxyManager.resetSafariNetworking(synchronous: synchronous)
    }

    public func selectInterface(_ interface: NetworkInterface) {
        guard !sshLocked else { return }
        let oldName = activeInterface?.name ?? "None"
        self.activeInterface = interface
        LogStore.log(level: .info, category: "Network", message: "Switched interface from '\(oldName)' to '\(interface.name)' (\(interface.device))")
        refreshStatus()
    }

    public func applyPreset(host: String, port: Int, username: String = "", password: String = "") {
        guard !ssh.enabled else { return }
        LogStore.log(level: .info, category: "Preset", message: "Applying preset: \(host):\(port) (User: \(username.isEmpty ? "None" : username))")
        self.proxyHost = host
        self.proxyPortString = String(port)
        if !username.isEmpty {
            self.useAuthentication = true
            self.proxyUsername = username
            self.proxyPassword = password
        }
        if isProxyEnabled, let currentIface = activeInterface {
            _ = proxyManager.setSOCKSProxy(
                for: currentIface.name,
                host: host,
                port: port,
                useAuthentication: useAuthentication,
                username: proxyUsername,
                password: proxyPassword
            )
            refreshStatus()
            resetSafariNetworkingIfEnabled()
        }
    }

    public func applyDockIconVisibility() {
        guard let app = NSApp else { return }
        let activationPolicy: NSApplication.ActivationPolicy = hideDockIcon ? .accessory : .regular
        app.setActivationPolicy(activationPolicy)
        if !hideDockIcon {
            app.activate(ignoringOtherApps: true)
        }
    }
}
