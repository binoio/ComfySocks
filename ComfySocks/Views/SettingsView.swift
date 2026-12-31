//
//  SettingsView.swift
//  ComfySocks
//
//  Settings / Preferences window using standard macOS form controls.
//

import SwiftUI

public struct SettingsView: View {
    @ObservedObject public var proxyViewModel: ProxyStateViewModel
    @ObservedObject public var updaterViewModel: UpdaterViewModel

    public init(proxyViewModel: ProxyStateViewModel, updaterViewModel: UpdaterViewModel) {
        self.proxyViewModel = proxyViewModel
        self.updaterViewModel = updaterViewModel
    }

    public var body: some View {
        TabView {
            // MARK: - General Tab
            Form {
                Section("Appearance") {
                    Toggle("Show Dock Icon", isOn: Binding(
                        get: { !proxyViewModel.hideDockIcon },
                        set: { proxyViewModel.hideDockIcon = !$0 }
                    ))

                    if proxyViewModel.hideDockIcon {
                        Text("ComfySocks will remain available from the menu bar extra while the Dock icon is hidden.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Startup") {
                    Toggle("Start ComfySocks at login", isOn: $proxyViewModel.launchAtLogin)
                    Picker("Default connection", selection: $proxyViewModel.defaultMode) {
                        Text("Last used").tag(SSHProfile.Mode?.none)
                        ForEach(SSHProfile.Mode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(Optional(mode))
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("defaultConnection")
                    Toggle("Connect automatically on launch", isOn: $proxyViewModel.autoStartProxyOnLaunch)
                    Text("The default applies the next time ComfySocks opens. Edit connection details in the main window.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Safari & iCloud Private Relay") {
                    Toggle("Reset Safari networking on connect/disconnect", isOn: $proxyViewModel.resetSafariNetworkingOnToggle)
                    Text("Restarts Safari's background networking process (keeping windows and tabs open) so Safari drops cached iCloud Private Relay or proxy connections immediately.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .padding(10)
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            // MARK: - Network Tab
            Form {
                Section("Domain Routing") {
                    Toggle("Only proxy matching domains", isOn: $proxyViewModel.onlyProxyMatchingDomains)
                        .accessibilityIdentifier("onlyProxyMatchingDomains")
                    TextField("Domains", text: $proxyViewModel.matchingDomains, prompt: Text("e.g. *.binolabs.com"))
                        .accessibilityIdentifier("matchingDomains")
                        .textFieldStyle(.roundedBorder)
                        .disabled(!proxyViewModel.onlyProxyMatchingDomains)
                        .onSubmit { proxyViewModel.applyRoutingSettings() }
                    if proxyViewModel.onlyProxyMatchingDomains && !proxyViewModel.isDomainRoutingActive {
                        Text("Enter at least one valid domain (e.g. *.binolabs.com) and press Return to activate domain-only routing.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Uses a local macOS Auto Proxy (PAC) script so only matching domains and their subdomains go through the proxy; all other traffic goes direct. Enter comma-separated domains and press Return to apply.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("LAN DNS (Split-Horizon Names)") {
                    Toggle("Resolve hostnames via LAN DNS before proxying", isOn: $proxyViewModel.lanDNSEnabled)
                    TextField("DNS server", text: $proxyViewModel.lanDNSServer, prompt: Text("Auto (\(proxyViewModel.detectedLANDNSServer))"))
                        .accessibilityIdentifier("lanDNSServer")
                        .textFieldStyle(.roundedBorder)
                        .disabled(!proxyViewModel.lanDNSEnabled)
                        .onSubmit { proxyViewModel.applyLANDNSSettings() }
                    TextField("Domains", text: $proxyViewModel.lanDNSDomains, prompt: Text("All hostnames"))
                        .accessibilityIdentifier("lanDNSDomains")
                        .textFieldStyle(.roundedBorder)
                        .disabled(!proxyViewModel.lanDNSEnabled)
                        .onSubmit { proxyViewModel.applyLANDNSSettings() }
                    Text("Leave the server blank for automatic detection. Enter comma-separated domains to limit lookups, or leave blank for all hosts. If a lookup fails, the proxy resolves the name. Press Return to apply.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .padding(10)
            .tabItem {
                Label("Network", systemImage: "network")
            }

            // MARK: - Sparkle Updates Tab
            Form {
                Section("Software Updates (Sparkle 2)") {
                    Toggle("Automatically check for updates", isOn: Binding(
                        get: { updaterViewModel.automaticallyChecksForUpdates },
                        set: { updaterViewModel.automaticallyChecksForUpdates = $0 }
                    ))

                    Toggle("Automatically download updates", isOn: Binding(
                        get: { updaterViewModel.automaticallyDownloadsUpdates },
                        set: { updaterViewModel.automaticallyDownloadsUpdates = $0 }
                    ))
                    .disabled(!updaterViewModel.automaticallyChecksForUpdates)

                    if let lastCheck = updaterViewModel.lastUpdateCheckDate {
                        LabeledContent("Last checked:", value: lastCheck.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    CheckForUpdatesView(viewModel: updaterViewModel)
                }
            }
            .formStyle(.grouped)
            .padding(10)
            .tabItem {
                Label("Updates", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .frame(width: 480, height: 520)
    }
}
