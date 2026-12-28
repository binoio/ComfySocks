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
