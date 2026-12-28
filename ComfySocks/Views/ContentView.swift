//
//  ContentView.swift
//  ComfySocks
//
//  Standard macOS window UI matched to default size and layout.
//

import SwiftUI

public struct ContentView: View {
    @ObservedObject public var viewModel: ProxyStateViewModel

    public init(viewModel: ProxyStateViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            Form {
                // MARK: - Network Interface Section
                Section("Network Interface") {
                    Picker("Active interface", selection: Binding(
                        get: { viewModel.activeInterface ?? viewModel.availableInterfaces.first },
                        set: { if let iface = $0 { viewModel.selectInterface(iface) } }
                    )) {
                        ForEach(viewModel.availableInterfaces) { iface in
                            Text(iface.displayName).tag(Optional(iface))
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(viewModel.sshLocked)
                }

                ConnectionFields(model: viewModel, showProxyActions: true)

                // MARK: - Action Row Section
                Section {
                    HStack {
                        StatusBadgeView(status: viewModel.connectionStatus)

                        Spacer()

                        Button(action: {
                            viewModel.toggleProxy()
                        }) {
                            Label(
                                viewModel.toggleTitle,
                                systemImage: "power"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(viewModel.isProxyEnabled ? .red : .accentColor)
                        .controlSize(.regular)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            // MARK: - Footer Status Bar
            HStack {
                Image(systemName: (viewModel.ssh.enabled || viewModel.useAuthentication) ? "lock.shield" : "info.circle")
                    .foregroundColor(.secondary)
                Text(viewModel.displayedStatusMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .help(viewModel.displayedStatusMessage)

                Spacer()

                Button(action: {
                    viewModel.refreshStatus()
                }) {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(viewModel.isUpdating ? 360 : 0))
                }
                .buttonStyle(.plain)
                .help("Refresh Status")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(NSColor.windowBackgroundColor))
        }
        .navigationTitle("ComfySocks")
        .frame(minWidth: 480, idealWidth: 520, maxWidth: 580, minHeight: 550, idealHeight: 590, maxHeight: 600)
    }
}
