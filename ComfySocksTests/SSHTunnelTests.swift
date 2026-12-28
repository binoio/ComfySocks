import XCTest

@testable import ComfySocks

@MainActor
final class MockTunnel: SSHForwarding {
  var running = false
  var fail = false
  var starts = 0
  func start(_ profile: SSHProfile) async throws -> Int {
    starts += 1
    if fail { throw SSHFailure("Untrusted host") }
    running = true
    return 54000 + starts
  }
  func stop() { running = false }
}

final class SSHTunnelTests: XCTestCase {
  func testLegacyProfileAndModeSwitchPreserveManualSettings() throws {
    let data = Data(
      #"{"enabled":true,"host":"server.test","port":"2200","user":"alice","identity":"/key"}"#.utf8)
    var profile = try JSONDecoder().decode(SSHProfile.self, from: data)
    XCTAssertEqual(profile.mode, .manual)
    profile.mode = .config
    profile.alias = "homelab"
    profile = try JSONDecoder().decode(SSHProfile.self, from: JSONEncoder().encode(profile))
    XCTAssertEqual(profile.mode, .config)
    XCTAssertEqual(profile.alias, "homelab")
    profile.mode = .socks
    XCTAssertFalse(profile.enabled)
    profile.mode = .manual
    XCTAssertEqual(profile.identity, "/key")
    XCTAssertEqual(profile.host, "server.test")
    XCTAssertEqual(profile.port, "2200")
    XCTAssertEqual(profile.alias, "homelab")
  }

  func testSuggestsOnlyLiteralHosts() {
    let config = """
      Host * !except *.example
      HOST = homelab second # comment
        HostName real.example
      Match host other
      Host "third" homelab
      """
    XCTAssertEqual(SSHProfile.aliases(in: config), ["homelab", "second", "third"])
  }

  func testAliasCannotSupplyOptionsOrShellSyntax() {
    var profile = SSHProfile()
    profile.mode = .config
    for name in [
      "", "a b", "-v", "user@host", "host\nother", "$(anything)", "host;bad", "*", "a/b",
    ] {
      profile.alias = name
      XCTAssertThrowsError(try profile.arguments(localPort: 54222, control: "/tmp/example"))
    }
  }

  func testOpenSSHResolvesConfigWithoutExtraForwards() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = root.appendingPathComponent("config")
    try """
    Host homelab
      HostName server.example
      Port 2222
      User alice
      IdentityFile /tmp/synthetic.pub
      IdentityAgent /tmp/synthetic.sock
      ControlPersist yes
      ForkAfterAuthentication yes
      ForwardAgent yes
      StrictHostKeyChecking no
      LocalForward 9000 localhost:9001
      RemoteForward 9010 localhost:9011
      DynamicForward 9020
    """.write(to: config, atomically: true, encoding: .utf8)
    var profile = SSHProfile(host: "ignored", user: "ignored", identity: "/unused")
    profile.mode = .config
    profile.alias = "homelab"
    let args = try profile.arguments(localPort: 54222, control: "/tmp/private-socket")
    XCTAssertEqual(Array(args.suffix(2)), ["--", "homelab"])
    for override in ["-F", "-i", "-l", "-p", "IdentitiesOnly=yes", "-D"] {
      XCTAssertFalse(args.contains(override))
    }
    // OpenSSH -G resolves the fixture without connecting or reading personal configuration.
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    task.arguments = ["-G", "-F", config.path] + args
    let output = Pipe()
    task.standardOutput = output
    try task.run()
    let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .split(separator: "\n").map(String.init)
    task.waitUntilExit()
    XCTAssertEqual(task.terminationStatus, 0)
    for expected in [
      "hostname server.example", "port 2222", "user alice",
      "identityfile /tmp/synthetic.pub", "identityagent /tmp/synthetic.sock",
      "controlpath /tmp/private-socket", "controlpersist no", "forkafterauthentication no",
      "forwardagent no", "stricthostkeychecking true", "batchmode yes",
    ] {
      XCTAssertTrue(lines.contains(expected), expected)
    }
    XCTAssertFalse(
      lines.contains {
        $0.hasPrefix("localforward ") || $0.hasPrefix("remoteforward ")
          || $0.hasPrefix("dynamicforward ")
      })
    let forward = SSHProfile.forwardArguments(localPort: 54222, control: "/tmp/private-socket")
    XCTAssertEqual(
      forward,
      [
        "-F", "/dev/null", "-S", "/tmp/private-socket", "-O", "forward",
        "-D", "127.0.0.1:54222", "--", "localhost",
      ])
  }

  func testKeyGenerationAndArguments() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = try SSHProfile.generateKey(in: dir)
    let profile = SSHProfile(enabled: true, host: "example.test", user: "alice", identity: path)
    let key = try profile.publicKey()
    XCTAssertTrue(key.hasPrefix("ssh-ed25519 "))
    XCTAssertEqual(key.split(separator: " ").count, 2)
    let args = try profile.arguments(localPort: 51000, control: "/tmp/example")
    for required in [
      "StrictHostKeyChecking=yes", "BatchMode=yes", "UseKeychain=yes",
      "PreferredAuthentications=publickey", "IdentitiesOnly=yes", "ExitOnForwardFailure=yes",
      "127.0.0.1:51000", path,
    ] {
      XCTAssertTrue(args.contains(required))
    }
    // A misplaced private key must never reach the pasteboard.
    try Data(contentsOf: URL(fileURLWithPath: path)).write(to: URL(fileURLWithPath: path + ".pub"))
    XCTAssertThrowsError(try profile.publicKey())
  }

  func testRejectsInvalidOptions() throws {
    var profile = SSHProfile(
      enabled: true, host: "example.test", user: "alice", identity: "/bin/sh")
    for host in ["-oProxyCommand=anything", "user@host", "host\nextra", ""] {
      profile.host = host
      XCTAssertThrowsError(try profile.arguments(localPort: 51000, control: "/tmp/example"))
    }
    profile.host = "example.test"
    profile.port = "65536"
    XCTAssertThrowsError(try profile.arguments(localPort: 51000, control: "/tmp/example"))
  }
}
