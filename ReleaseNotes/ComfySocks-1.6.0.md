## Only proxy matching domains

ComfySocks now includes a **Domain Routing** section in **Settings → Network** with an **Only proxy matching domains** toggle and a configurable domain list (for example, `*.binolabs.com`).

When enabled, ComfySocks serves a local macOS Auto Proxy (PAC) script over loopback (`127.0.0.1:10801`) so only matching domains and their subdomains route through your SOCKS5 proxy or SSH tunnel, while all other traffic goes direct with zero proxy overhead. Existing authentication bridges, LAN DNS split-horizon resolution, and third-party corporate PAC files continue to work cleanly.

Requires Apple silicon and macOS 13 or later. Intel Macs can use [ComfySocks 1.2.0](https://github.com/binoio/ComfySocks/releases/tag/v1.2.0).
