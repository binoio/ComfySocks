## Connect with an SSH alias

If you already use `ssh homelab` in Terminal, turn off the proxy, choose **SSH Config**, select or type `homelab`, then click **Connect SSH Tunnel**. OpenSSH reads your hostname, username, port, identity, agent and jump host from your SSH configuration.

- Choose a named host from `~/.ssh/config` or type an alias covered by an included file or wildcard rule.
- Verify the server fingerprint in Terminal first and make sure your key is available without a password prompt. Use only trusted configuration files.
- Switch back to **SSH Tunnel** to use your saved manual settings. ComfySocks manages its own local proxy and suppresses extra configured port forwards on the main connection.

[SSH setup guide](https://github.com/binoio/ComfySocks/blob/v1.3.0/README.md#use-an-existing-ssh-alias)

Requires Apple silicon and macOS 13 or later. Intel Macs can use [ComfySocks 1.2.0](https://github.com/binoio/ComfySocks/releases/tag/v1.2.0).
