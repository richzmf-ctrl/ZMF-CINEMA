# Security

## Network exposure

- **RTV+ answers only private addresses:**
  - 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16
  - loopback (127.0.0.0/8)
  - link-local (169.254.0.0/16)
  - CGNAT/VPN (100.64.0.0/10, used by Tailscale and many VPNs)

  Requests from any other address get HTTP 403 before any data is read. If a router forwards the port by mistake, the server still refuses internet clients.
- **There is no unauthenticated access to cameras, audio or controls.** These routes all require a paired-device token:
  - every `/api/*` route except `/api/pair` and `/api/info`;
  - every live HLS playlist and segment (`/live/*`);
  - every episode file (`/episodes/*`).

  Only the static web-app shell (HTML/CSS/JS) is public.
- **Pairing:**
  - The code has 6 digits, is valid for 10 minutes and works once.
  - After 5 wrong attempts, pairing locks for 60 seconds.
  - A successful pairing issues a random 192-bit token.
  - The server stores only the token's SHA-256 hash.
  - Devices can be revoked in **16 RTV+ Devices**.
- **Tokens in URLs:** iOS media players cannot send headers. So the HLS playlist is rewritten to append the token (`?t=`) to segment URLs. This only happens for an already-authenticated request. Use RTV+ over your own Wi-Fi or VPN only.
- **Transport:** RTV+ uses plain HTTP inside your LAN in V0.1.0. Traffic on your Wi-Fi is protected only by Wi-Fi encryption (WPA2/WPA3), or by your VPN when used remotely. HTTPS with a local certificate is planned (see STATUS.md).
- **Published episodes only:** unpublished episodes are never served.
- **Local LLM:** the optional local LLM is contacted only on `127.0.0.1`. The client refuses any other host.

## What the running AI can and cannot do

The houseguest AI and J.A.R.V.I.S. departments are ordinary code paths inside the application:
- They cannot run programs.
- They cannot change operating-system settings.
- They cannot install software or modify files outside the application's data folder.
- Language-model output is treated as dialogue text only. It is length-limited, stripped of control characters, and never executed or parsed as commands.

Child processes are limited to the following, launched by fixed code with fixed arguments:
- FFmpeg, for encoding;
- `llama-server`, only when you start it via `tools/start_llm.ps1`.

## Updates and downloads

- The application **never downloads or installs executable updates by itself**.
- `tools/install_dependencies.ps1` shows each URL and asks for confirmation before every download. It also shows the SHA-256 of what was downloaded, so you can compare it with the publisher's value.
- Run it again whenever you choose. It is the only path by which new executables arrive.

## Reporting

Report security issues privately to ZMF Hollywood Studios rather than in a public issue tracker.
