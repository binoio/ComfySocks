import SwiftUI

struct ConnectionPicker: View {
  @ObservedObject var model: ProxyStateViewModel

  var body: some View {
    // Change form sections after the segmented control finishes its update.
    let selection = Binding(
      get: { model.ssh.enabled },
      set: { enabled in
        Task { @MainActor in
          guard !model.isProxyEnabled, !model.sshLocked else { return }
          model.ssh.enabled = enabled
        }
      })
    Picker("Connection", selection: selection) {
      Text("SOCKS5").tag(false)
      Text("SSH Tunnel").tag(true)
    }
    .pickerStyle(.segmented)
    .disabled(model.isProxyEnabled || model.sshLocked)
    .help("Turn the proxy off before changing connection type.")
  }
}

struct SSHFields: View {
  @ObservedObject var model: ProxyStateViewModel
  @State private var confirmGeneration = false
  @State private var feedback = ""

  var body: some View {
    Group {
      TextField("SSH host", text: $model.ssh.host, prompt: Text("server.example.com"))
      TextField("SSH port", text: $model.ssh.port)
      TextField("SSH username", text: $model.ssh.user)
      LabeledContent("Private key") {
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
    .disabled(model.sshLocked || model.isProxyEnabled)
  }
}
