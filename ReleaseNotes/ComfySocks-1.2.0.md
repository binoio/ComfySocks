## SSH tunnels

Select **SSH Tunnel** with the proxy off to encrypt the connection from your Mac to an SSH server. ComfySocks uses macOS OpenSSH, checks the server against known hosts and reconnects automatically if SSH exits.

- Choose a private key or generate an Ed25519 key and copy the public key for your server. Generated keys have no passphrase. For passphrase protection, choose an encrypted key and unlock it with the macOS SSH agent and Keychain.
- Verify the server fingerprint in Terminal before connecting for the first time. See the [SSH setup guide](https://github.com/binoio/ComfySocks/blob/v1.2.0/README.md#ssh-tunnel).
- Your existing SOCKS5 settings and LAN DNS options remain available. QR sharing stays exclusive to SOCKS5.

Requires macOS 13 or later.
