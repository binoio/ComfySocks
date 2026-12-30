## SSH connection checks after sleep

ComfySocks now waits for the selected network service to return and verifies that SSH Config and SSH Tunnel connections can forward traffic after wake. If the check fails, a red **Proxy Disconnected** badge appears and ComfySocks retries automatically.

The check opens a TCP connection through the proxy to the update host, `raw.githubusercontent.com`, on port 443. It sends no HTTP request. If your network blocks that host, the badge may show a disconnection even when other destinations work.

Requires Apple silicon and macOS 13 or later. Intel Macs can use [ComfySocks 1.2.0](https://github.com/binoio/ComfySocks/releases/tag/v1.2.0).
