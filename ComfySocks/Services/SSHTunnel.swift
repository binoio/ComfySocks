import Foundation

struct SSHProfile: Codable, Equatable {
  var enabled = false
  var host = ""
  var port = "22"
  var user = ""
  var identity = ""

  // Optional fields preserve profiles saved before SSH Config was available.
  var configAlias: String?
  var useConfig: Bool?

  enum Mode: String, CaseIterable {
    case socks, manual, config

    var title: String {
      switch self {
      case .socks: return "SOCKS5"
      case .manual: return "SSH Tunnel"
      case .config: return "SSH Config"
      }
    }
  }

  var mode: Mode {
    get { enabled ? (useConfig == true ? .config : .manual) : .socks }
    set {
      enabled = newValue != .socks
      useConfig = newValue == .config
    }
  }

  var alias: String {
    get { configAlias ?? "" }
    set { configAlias = newValue }
  }

  private static func validAlias(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix("-") && name.utf8.count <= 255
      && name.utf8.allSatisfy { byte in
        (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
          || "._-".utf8.contains(byte)
      }
  }

  // Suggestions only. OpenSSH resolves Include, wildcards, Match and precedence on connect.
  static func aliases(in config: String) -> [String] {
    var names = Set<String>()
    for line in config.split(whereSeparator: { $0.isNewline }) {
      let fields = line.prefix { $0 != "#" }.split { $0.isWhitespace || $0 == "=" }
      guard fields.first?.lowercased() == "host" else { continue }
      for field in fields.dropFirst() {
        let name = String(field).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        if validAlias(name) { names.insert(name) }
      }
    }
    return names.sorted()
  }

  static func suggestedAliases() -> [String] {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
    guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
      info.isRegularFile == true, let size = info.fileSize, size <= 1_048_576,
      let text = try? String(contentsOf: url, encoding: .utf8)
    else { return [] }
    return aliases(in: text)
  }

  func arguments(localPort: Int, control: String) throws -> [String] {
    let common = [
      "-N", "-T", "-M", "-S", control,
      "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
      "-o", "BatchMode=yes", "-o", "PreferredAuthentications=publickey",
      "-o", "ExitOnForwardFailure=yes", "-o", "ConnectTimeout=10",
      "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2",
    ]
    if mode == .config {
      guard Self.validAlias(alias) else { throw SSHFailure("Enter a single SSH host alias.") }
      return common + [
        "-a", "-x", "-o", "ControlPersist=no", "-o", "ForkAfterAuthentication=no",
        "-o", "PermitLocalCommand=no", "-o", "RemoteCommand=none", "-o", "Tunnel=no",
        "-o", "GatewayPorts=no", "-o", "ClearAllForwardings=yes", "--", alias,
      ]
    }
    let letters = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
    func valid(_ value: String, allowed: CharacterSet) -> Bool {
      !value.isEmpty && !value.hasPrefix("-") && value.unicodeScalars.allSatisfy(allowed.contains)
    }
    guard valid(host, allowed: letters.union(CharacterSet(charactersIn: ":"))),
      valid(user, allowed: letters), let port = UInt16(port), port > 0
    else {
      throw SSHFailure("Check the SSH host, username and port.")
    }
    // OpenSSH expands tokens in IdentityFile even when passed as a separate argument.
    guard identity.hasPrefix("/"), !identity.contains("%"), !identity.contains("$"),
      identity.rangeOfCharacter(from: .controlCharacters) == nil,
      (try? URL(fileURLWithPath: identity).resourceValues(forKeys: [.isRegularFileKey])
        .isRegularFile) == true,
      FileManager.default.isReadableFile(atPath: identity)
    else {
      throw SSHFailure("Choose a readable private key with a simple file path.")
    }
    return ["-F", "/dev/null"] + common + [
      "-o", "UseKeychain=yes", "-o", "IdentitiesOnly=yes",
      "-D", "127.0.0.1:\(localPort)", "-i", identity, "-p", String(port), "-l", user, "--", host,
    ]
  }

  // ClearAllForwardings also removes command-line -D. Request just our own
  // dynamic forward through the authenticated private master socket.
  static func forwardArguments(localPort: Int, control: String) -> [String] {
    [
      "-F", "/dev/null", "-S", control, "-O", "forward", "-D", "127.0.0.1:\(localPort)", "--",
      "localhost",
    ]
  }

  static func generateKey(in parent: URL) throws -> String {
    let directory = parent.appendingPathComponent("ComfySocks-" + UUID().uuidString)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    let path = directory.appendingPathComponent("id_ed25519").path
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
    task.arguments = ["-q", "-t", "ed25519", "-C", "ComfySocks", "-N", "", "-f", path]
    task.standardInput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw SSHFailure("Key generation failed.") }
    return path
  }

  func publicKey() throws -> String {
    // Never copy the private file or the comment (which can contain personal data).
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: identity + ".pub"))
    defer { try? file.close() }
    let data = try file.read(upToCount: 16384) ?? Data()
    let parts = String(decoding: data, as: UTF8.self).split(whereSeparator: { $0.isWhitespace })
    guard parts.count >= 2,
      [
        "ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256",
        "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521",
      ].contains(String(parts[0])),
      let blob = Data(base64Encoded: String(parts[1])),
      blob.starts(with: [0, 0, 0, UInt8(parts[0].utf8.count)] + Array(parts[0].utf8))
    else { throw SSHFailure("Invalid SSH public key.") }
    return parts.prefix(2).joined(separator: " ")
  }
}

struct SSHFailure: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

@MainActor
protocol SSHForwarding: AnyObject {
  var running: Bool { get }
  func start(_ profile: SSHProfile) async throws -> Int
  func stop()
}

@MainActor
final class SSHTunnel: SSHForwarding {
  private var process: Process?
  private var forward: Process?
  private var directory: URL?
  var running: Bool { process?.isRunning == true }

  func start(_ profile: SSHProfile) async throws -> Int {
    stop()
    let port = Int.random(in: 49152...65535)
    // Keep the Unix socket below Darwin's path limit and private to this session.
    let folder = URL(fileURLWithPath: "/tmp/cs-" + UUID().uuidString)
    let socket = folder.appendingPathComponent("master").path
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    task.arguments = try profile.arguments(localPort: port, control: socket)
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    directory = folder
    process = task
    do {
      try task.run()
      // A listening port alone could belong to another process. OpenSSH creates
      // its master socket after authentication and successful forward setup.
      for _ in 0..<150 {
        try await Task.sleep(nanoseconds: 100_000_000)
        guard task === process, task.isRunning else { break }
        if FileManager.default.fileExists(atPath: socket) {
          if profile.mode == .config {
            try await addForward(port: port, socket: socket)
            guard task === process, task.isRunning else { break }
          }
          let error = await SOCKS5Probe.check(ProxyConfig(port: port))
          if task === process, task.isRunning, error == nil { return port }
          break
        }
      }
      throw SSHFailure("SSH failed. Check connectivity, known_hosts and key access.")
    } catch {
      if task === process { stop() }
      throw error
    }
  }

  private func addForward(port: Int, socket: String) async throws {
    let request = Process()
    request.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    request.arguments = SSHProfile.forwardArguments(localPort: port, control: socket)
    request.standardInput = FileHandle.nullDevice
    request.standardOutput = FileHandle.nullDevice
    request.standardError = FileHandle.nullDevice
    forward = request
    defer {
      if request.isRunning { request.terminate() }
      if forward === request { forward = nil }
    }
    try request.run()
    for _ in 0..<60 {
      try await Task.sleep(nanoseconds: 50_000_000)
      if !request.isRunning {
        if request.terminationStatus == 0 { return }
        break
      }
    }
    throw SSHFailure("SSH connected but could not open the local proxy.")
  }

  func stop() {
    if let forward, forward.isRunning { forward.terminate() }
    forward = nil
    if let process, process.isRunning { process.terminate() }
    process = nil
    if let directory { try? FileManager.default.removeItem(at: directory) }
    directory = nil
  }
}
