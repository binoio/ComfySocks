# ComfySocks

[Download ComfySocks](https://github.com/binoio/ComfySocks/releases/latest) · [Website](https://bino.io/ComfySocks/)

A macOS GUI Dock and Menu Bar app for quickly toggling SOCKS5 proxy configurations on active network interfaces.

![ComfySocks Icon](docs/images/icon.svg)

## Features

- **One-Click Proxy Toggle**: Easily enable or disable SOCKS5 proxy state on active default or selected network interfaces (`Wi-Fi`, `Ethernet`).
- **Dock & Menu Bar Modes**: Control proxy settings from the status item popover or the main desktop window. A pair of socks means the proxy is reachable. A single sock appears while the proxy is off, being checked or unreachable.
- **LAN DNS Resolution**: Resolves hostnames on your LAN DNS server (e.g. Pi-hole) before forwarding, so split-horizon names reach LAN vhosts instead of WAN addresses when the remote proxy's resolver disagrees. The LAN DNS server is auto-detected from the system DNS configuration or the DHCP lease. Falls back to remote resolution on failure. Configurable in **Settings → Network**.
- **Shadowrocket QR Code**: Show a QR code of the current proxy configuration that Shadowrocket on iOS can scan to add the same SOCKS5 server.
- **Auto-Detection**: Automatically identifies your active default network device (e.g. `en0`) and maps it to the system network setup service.
- **Sparkle 2 Updates**: Integrated automatic software updates signed with EdDSA keys.
- **Developer ID & Notarization**: Native macOS app built with Swift and SwiftUI, signed with Apple Developer ID.

## Requirements

- Apple silicon and macOS 13.0 (Ventura) or later for releases starting with 1.2.1. Intel Macs can use [1.2.0](https://github.com/binoio/ComfySocks/releases/tag/v1.2.0).
- Xcode 15.0+ to build from source

## Connection settings

Select the active interface and edit connection details in the main window. The menu bar dropdown lets you toggle the proxy or reopen the window.

Use **View → Hide Status Bar** or **Show Status Bar** to change the main window footer. ComfySocks remembers your choice. **Proxy → Refresh Status** (⌘R) and **Window → Logs** (⌥⌘L) remain available with the status bar hidden.

In **Settings → General**, choose **Default connection** to select a mode for the next launch, including automatic connections. **Last used** keeps the previous behavior. Changing the default leaves your current connection alone.

## SSH tunnel

### Use an existing SSH alias

If `ssh homelab` works in Terminal, turn off the proxy, choose **SSH Config** in the main window, select or type `homelab`, then click **Connect SSH Tunnel**. The host menu suggests literal `Host` entries from `~/.ssh/config`. Type aliases defined by `Include` files or wildcard rules directly.

OpenSSH resolves the host, user, port, identity files, agent and jump host. Verify the host fingerprint in Terminal before connecting. The app uses noninteractive public-key authentication and strict host verification. Unlock encrypted keys in an agent the app can access. For a custom agent, configure `IdentityAgent` in the host entry if the socket is available only in your shell.

Use a trusted config. OpenSSH can run local commands through directives such as `Match exec` and `ProxyCommand`. ComfySocks uses a private control socket, disables session commands and configured forwards on the main connection, and requests its own loopback SOCKS listener. The manual SSH settings are saved separately.

### Enter server details manually

With the proxy off, choose **SSH Tunnel** in the main window. Enter the actual server hostname, SSH port (usually 22) and account name. The server needs to permit TCP forwarding. No remote SOCKS daemon is required.

1. Choose an existing private key. For a passphrase-protected key, unlock it with the macOS SSH agent and Keychain using `ssh-add --apple-use-keychain ~/.ssh/id_ed25519` (substitute your path). Alternatively, **Generate Ed25519** creates a new key without a passphrase in a private directory under `~/.ssh`. Protect that file like a password.
2. Use **Copy Public Key** with a matching `.pub` file and add the copied line to the remote account’s `~/.ssh/authorized_keys`. Keep the private file on this Mac.
3. Verify the host in Terminal, for example with `ssh -F /dev/null -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 -p 22 alice@server.example.com`. Substitute your key, port, username and server. Compare the fingerprint with one obtained independently from the administrator before accepting. Exit the session. Manual SSH Tunnel mode requires a matching known host and ignores SSH configuration files.
4. Select **Connect SSH Tunnel**. The app starts macOS OpenSSH on a random IPv4 loopback port, checks the local SOCKS handshake, then configures the selected network service. LAN DNS settings still apply. QR export is available only in SOCKS5 mode.

Keep ComfySocks open. When your Mac wakes from sleep, ComfySocks waits for the selected network service and reconnects the active SSH Config or SSH Tunnel session. If SSH exits while enabled, the app retries automatically while the service remains enabled. Proxy-aware apps can lose connectivity during recovery. This is not a VPN or a kill switch. Local processes can use the loopback listener. Turn off the proxy before switching profiles or interfaces.

After wake, ComfySocks checks forwarding through the configured local proxy by opening a TCP connection to the update host (`raw.githubusercontent.com` on port 443). It sends no HTTP request. If this fails, the badge shows **Proxy Disconnected**. ComfySocks retries the tunnel once after 15 seconds, then rechecks forwarding every 15 seconds until it succeeds or you turn off the proxy. Networks that block the update host can show a disconnected badge even when other destinations work.

## Developer Workflow

```bash
# Build Debug configuration
zsh Scripts/build.sh

# Run Debug app
zsh Scripts/run.sh

# Run cross-platform repository checks
zsh Scripts/check.sh

# Run native macOS test suite
zsh Scripts/test.sh

# Run unit and UI test suite
zsh Scripts/test.sh --ui

# Render icon assets
xcrun swift Scripts/generate_icon.swift
```

After moving or renaming a checkout, a missing Sparkle XCFramework at the previous path means Xcode cached absolute paths. Move `build/DerivedData` aside and rerun the build. If XCTest stalls before launch under Downloads, use `xcodebuild test -project ComfySocks.xcodeproj -scheme ComfySocks -destination "platform=macOS" -derivedDataPath "$(mktemp -d)"`. Run test scripts sequentially because each stops the previous app process.

GitHub Actions runs the cross-platform repository checks on Linux. Run the native Xcode test suite locally on macOS before releasing.

## Release Workflow

```bash
# Package the release and update the Sparkle feed
zsh Scripts/release.sh
```

See [RELEASE.md](RELEASE.md) for signing prerequisites and publication. ComfySocks keeps the original Sockystick bundle identifier, preferences and Keychain service so existing installations can upgrade in place.
