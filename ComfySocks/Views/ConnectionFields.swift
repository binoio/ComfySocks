import SwiftUI

struct ConnectionFields: View {
  @ObservedObject var model: ProxyStateViewModel
  var showProxyActions = false
  @State private var showingQRCode = false

  var body: some View {
    Section {
      ConnectionPicker(model: model)
      switch model.ssh.mode {
      case .socks:
        endpoint(host: $model.proxyHost, port: $model.proxyPortString)
        Toggle("Require authentication", isOn: $model.useAuthentication)
        username($model.proxyUsername)
        LabeledContent("Password") {
          SecureField("Password", text: $model.proxyPassword, prompt: Text("Saved in Keychain"))
            .labelsHidden()
            .frame(width: fieldWidth)
        }
        if showProxyActions {
          HStack {
            Button("Use localhost") { model.applyPreset(host: "127.0.0.1", port: 1080) }
              .help("Set host to 127.0.0.1 and port to 1080")
            Spacer()
            Button {
              showingQRCode = true
            } label: {
              Label("QR Code", systemImage: "qrcode")
            }
            .help("Import this proxy into Shadowrocket on iOS")
            .accessibilityIdentifier("showQRCodeButton")
            .sheet(isPresented: $showingQRCode) { ProxyQRCodeView(config: model.currentConfig) }
          }
        }
      case .manual:
        Group {
          endpoint(host: $model.ssh.host, port: $model.ssh.port)
          username($model.ssh.user)
          SSHKeyFields(model: model)
        }
        .disabled(model.sshLocked || model.isProxyEnabled)
      case .config:
        AliasFields(model: model)
          .disabled(model.sshLocked || model.isProxyEnabled)
      }
    }
    .textFieldStyle(.roundedBorder)
  }

  @ViewBuilder
  private func endpoint(host: Binding<String>, port: Binding<String>) -> some View {
    LabeledContent("Host") {
      TextField("Host", text: host, prompt: Text("Hostname or IP address"))
        .labelsHidden()
        .frame(width: fieldWidth)
    }
    LabeledContent("Port") {
      TextField("Port", text: port)
        .labelsHidden()
        .frame(width: fieldWidth)
    }
  }

  private func username(_ value: Binding<String>) -> some View {
    LabeledContent("Username") {
      TextField("Username", text: value)
        .labelsHidden()
        .frame(width: fieldWidth)
    }
  }
}

private let fieldWidth: CGFloat = 240

private struct ConnectionPicker: View {
  @ObservedObject var model: ProxyStateViewModel

  var body: some View {
    // Change form sections after the picker finishes its update.
    let selection = Binding(
      get: { model.ssh.mode },
      set: { mode in
        Task { @MainActor in
          guard !model.isProxyEnabled, !model.sshLocked else { return }
          model.ssh.mode = mode
        }
      })
    LabeledContent("Connection type") {
      Picker("Connection type", selection: selection) {
        Text("SOCKS5").tag(SSHProfile.Mode.socks)
        Text("SSH Tunnel").tag(SSHProfile.Mode.manual)
        Text("SSH Config").tag(SSHProfile.Mode.config)
      }
      .pickerStyle(.menu)
      .labelsHidden()
      .fixedSize()
      .frame(width: fieldWidth, alignment: .trailing)
      .accessibilityIdentifier("connectionType")
    }
    .disabled(model.isProxyEnabled || model.sshLocked)
    .help("Turn the proxy off before changing connection type.")
  }
}

private struct AliasFields: View {
  @ObservedObject var model: ProxyStateViewModel
  @State private var aliases: [String] = []

  var body: some View {
    LabeledContent("Host alias") {
      AliasComboBox(value: $model.ssh.alias, aliases: aliases)
        .frame(width: fieldWidth, height: 24)
    }
    .task {
      if ProxyStateViewModel.isTestHost {
        aliases = SSHProfile.aliases(
          in: ProcessInfo.processInfo.environment["TEST_SSH_CONFIG"] ?? "")
      } else {
        aliases = await Task.detached { SSHProfile.suggestedAliases() }.value
      }
    }
    Text(
      "Choose or type a host from ~/.ssh/config. Verify the server fingerprint in Terminal before connecting."
    )
    .font(.caption).foregroundStyle(.secondary)
  }
}

// Named hosts are suggestions. Included files and wildcard rules also allow typed aliases.
private struct AliasComboBox: NSViewRepresentable {
  @Binding var value: String
  let aliases: [String]
  @Environment(\.isEnabled) private var isEnabled

  func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

  func makeNSView(context: Context) -> NSComboBox {
    let box = NSComboBox()
    box.delegate = context.coordinator
    box.alignment = .right
    box.placeholderString = "Choose or type an alias"
    box.setAccessibilityLabel("Host alias")
    box.setAccessibilityIdentifier("sshConfigAlias")
    box.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return box
  }

  func updateNSView(_ box: NSComboBox, context: Context) {
    let coordinator = context.coordinator
    coordinator.value = $value
    coordinator.updating = true
    defer { coordinator.updating = false }
    box.isEnabled = isEnabled
    if box.objectValues as? [String] != aliases {
      box.removeAllItems()
      box.addItems(withObjectValues: aliases)
    }
    if box.stringValue != value { box.stringValue = value }
  }

  final class Coordinator: NSObject, NSComboBoxDelegate {
    var value: Binding<String>
    var updating = false
    init(value: Binding<String>) { self.value = value }

    func controlTextDidChange(_ notification: Notification) {
      guard !updating, let box = notification.object as? NSComboBox else { return }
      value.wrappedValue = box.stringValue
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
      guard !updating, let box = notification.object as? NSComboBox,
        let selected = box.objectValueOfSelectedItem as? String
      else { return }
      value.wrappedValue = selected
    }
  }
}

private struct SSHKeyFields: View {
  @ObservedObject var model: ProxyStateViewModel
  @State private var confirmGeneration = false
  @State private var feedback = ""

  var body: some View {
    LabeledContent("Private key") {
      HStack {
        Spacer(minLength: 4)
        Text(
          model.ssh.identity.isEmpty
            ? "None selected" : URL(fileURLWithPath: model.ssh.identity).lastPathComponent
        )
        .lineLimit(1).truncationMode(.middle)
        .help(model.ssh.identity)
        Button("Choose…") {
          let panel = NSOpenPanel()
          panel.showsHiddenFiles = true
          panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ssh")
          if panel.runModal() == .OK, let url = panel.url {
            model.ssh.identity = url.path
            feedback = ""
          }
        }
      }.frame(width: fieldWidth)
    }
    HStack {
      Button("Generate Ed25519…") { confirmGeneration = true }
        .alert("Create a key without a passphrase?", isPresented: $confirmGeneration) {
          Button("Cancel", role: .cancel) {}
          Button("Generate") {
            do {
              let parent = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                ".ssh")
              try FileManager.default.createDirectory(
                at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
              model.ssh.identity = try SSHProfile.generateKey(in: parent)
              feedback = "Key created. Copy the public key to the server’s authorized_keys."
            } catch { feedback = "Could not create the SSH key." }
          }
        } message: {
          Text(
            "The private key will be stored in a new folder under ~/.ssh. Anyone with a copy can use it. Choose an encrypted key instead if you need passphrase protection."
          )
        }
      Spacer()
      Button("Copy Public Key") {
        do {
          let key = try model.ssh.publicKey()
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(key, forType: .string)
          feedback = "Public key copied."
        } catch { feedback = "Check the matching .pub file beside the private key." }
      }
      .disabled(model.ssh.identity.isEmpty)
    }
    Text(
      feedback.isEmpty
        ? "Verify the server fingerprint in Terminal first. SSH uses known_hosts and your Keychain or SSH agent."
        : feedback
    )
    .font(.caption).foregroundStyle(.secondary)
  }
}
