## SSH reconnects after sleep

Fixes a problem that could leave networking offline after your Mac woke from sleep. ComfySocks now reconnects active SSH Config and SSH Tunnel sessions automatically. If the network is still coming back, ComfySocks retries while the proxy remains enabled.

Requires Apple silicon and macOS 13 or later. Intel Macs can use [ComfySocks 1.2.0](https://github.com/binoio/ComfySocks/releases/tag/v1.2.0).
