# NetFluss

[![GitHub release](https://img.shields.io/github/v/release/rana-gmbh/NetFluss)](https://github.com/rana-gmbh/NetFluss/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/rana-gmbh/NetFluss/total)](https://github.com/rana-gmbh/NetFluss/releases)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

A native network monitor for **macOS and Windows**: real-time upload and download rates in the menu bar or on the taskbar, the apps using your bandwidth, router-wide traffic, historical statistics, DNS switching with encrypted DNS, a built-in VPN client and speed testing.

Latest release: **NetFluss 2.9**, for Mac and Windows

## NetFluss for Mac and Windows

NetFluss is a native app on both platforms, with the same features and released together under the same version number.

- **Mac:** download `NetFluss-2.9.zip` from the [latest release](https://github.com/rana-gmbh/NetFluss/releases/latest), or install it with [Homebrew](#install). Signed and notarized with Rana GmbH's Apple Developer ID.
- **Windows:** download the installer from [NetFluss 2.9 for Windows](https://github.com/rana-gmbh/NetFluss/releases/tag/win-v2.9.0) (x64 or Arm). It needs no administrator rights, keeps itself up to date, and is code-signed by Rana GmbH with Microsoft's Azure Artifact Signing. While the publisher builds up a reputation, SmartScreen may still ask you to confirm the first start (**More info → Run anyway**). Building it yourself is described in [windows/README.md](windows/README.md).

Every release is built from this repository by GitHub Actions ([Mac](.github/workflows/release.yml), [Windows](.github/workflows/windows-release.yml)) and signed there, from a release tag only.

**Privacy:** see the privacy policy for [Windows](PRIVACY.md) or [Mac](PRIVACY-macOS.md). NetFluss sends no telemetry. The few online lookups it makes on its own — the daily update check and the public IP and country lookups — are listed there, and each can be switched off in Preferences, and on Windows in the installer too.

## New in 2.9

- **Export and import your settings.** Moving to a new computer, or setting up a second one? Preferences → General → Transfer Settings exports your setup to a single `.netfluss` file that you import on another Mac or a Windows PC, in either direction. Choose what goes in: settings and appearance, DNS presets and rules, VPN profiles with their passwords, and your usage history and speed tests. VPN profiles and passwords only travel in a file you protect with a password, which encrypts the whole file (AES-256-GCM). An import replaces only the sections you check, adds VPN profiles and DNS presets without deleting any, and merges usage history without counting anything twice. The file format is documented in [docs/SETTINGS-PROFILE.md](docs/SETTINGS-PROFILE.md).
- **Now in French and Spanish.** Both apps, Preferences, the popover and the Windows installer are fully translated, alongside English, German and Simplified and Traditional Chinese.
- **Fixes:** on the Mac, OpenVPN no longer removes the route to your local network when it disconnects ([#72](https://github.com/rana-gmbh/NetFluss/issues/72)), and the popover closes when you click in another app ([#74](https://github.com/rana-gmbh/NetFluss/issues/74)). On Windows, the taskbar meter steps aside when the task buttons reach it ([#75](https://github.com/rana-gmbh/NetFluss/issues/75)), and Setup asks for administrator approval itself when it installs in Program Files.

<p align="center">
  <img src="Screenshots/NetFluss%20Export%20Settings.png" width="560" alt="The Export Settings dialog in NetFluss Preferences, with its four sections">
</p>

## New in 2.8

- **Encrypted DNS: DNS-over-HTTPS and DNS-over-TLS.** The DNS switcher now offers DoH and DoT versions of Cloudflare, Google, Quad9, Mullvad and AdGuard, plus OpenDNS over DoH, and you can add your own server. They work in the popover and in the automatic DNS rules per Wi-Fi network. Plain DNS lookups travel unencrypted, so the café's Wi-Fi or your provider can read them and even send you to a fake address; with DoH or DoT they are encrypted and the server's certificate is checked. On the Mac it is built into macOS (switch NetFluss on once in System Settings → Network → VPN & Filters); on Windows, DoH needs Windows 11 and DoT Windows 11 24H2.
- **NetFluss for Windows is out of beta:** the first stable release, code-signed and at feature parity with the Mac. From now on both are released together.
- **Lighter on the Mac.** Top Apps, app statistics and the Network Slice read the kernel's own network statistics; NetFluss no longer starts `nettop`, which could take more than a full CPU core on macOS 27. Per-app download figures are correct again (on macOS 27 `netstat` reports downloads twice as large).
- **Fixes:** on Windows, the M-Lab speed test measures upload at full speed, and updating an installation in Program Files no longer fails ([#70](https://github.com/rana-gmbh/NetFluss/issues/70)). On the Mac, the M-Lab upload no longer shows 0 Mbit/s ([#64](https://github.com/rana-gmbh/NetFluss/issues/64)).

<p align="center">
  <img src="Screenshots/NetFluss%20DoH%20DoT.png" width="380" alt="The NetFluss popover with Cloudflare (DoH) active, shown in the menu bar">
</p>

## New in 2.7.2

- **Two new looks for the VPN indicator.** Besides the dot and the shield, the menu bar VPN mark can now be a **Globe** — a network globe with a shield badge, crossed out when off — or **Bars**, the same artwork macOS uses for its own VPN menu. All four take your chosen colour and dim while the tunnel is down. Preferences → Appearance.
- **VPN that stops when you tell it to.** Disconnect now waits until the tunnel is really gone (#68). Quitting, updating or logging out takes the connection down first, and a tunnel left behind by a crash is cleaned up. VPNs you set up in System Settings are followed live.
- **Safer VPN configs.** Before an imported config runs, NetFluss checks it and refuses anything that could run code as root: WireGuard `PreUp`/`PostUp`/`PreDown`/`PostDown` lines, and OpenVPN plugins and file-writing options. It then runs a private copy that nothing else can change. The bundled tools are updated to OpenVPN 2.6.19 and OpenSSL 3.5.8, and their signature is checked before they run.
- **More stable.** DNS rules now work with the link indicator switched off, stop retrying a resolver that won't take, and say when a rule is waiting for the connection (#69). Damaged statistics are restored from a daily backup instead of being lost. System commands can no longer hang the app.
- **Easier to find your way.** A gear button in the popover opens the menu, Preferences has a search field, and a new install starts with a short welcome. VoiceOver can now read the menu bar and the popover's buttons.
- **A switch for the public IP lookups**, in Preferences → General, and a [privacy policy for the Mac app](PRIVACY-macOS.md).

OpenVPN and WireGuard now need macOS 14 or later; IKEv2 and system VPNs still work on macOS 13.

## New in 2.7

- **Automatic DNS by Wi-Fi network — the right resolver wherever you are.** Give a network a rule and NetFluss switches the resolver when you join it: your own DNS at home, something else on café Wi-Fi.
  - Rules are per network name, and can be **pinned to one access point** — an SSID alone is a weak key, since anyone can name their network after your router.
  - A catch-all for **any other network** covers wired connections and anything without a rule of its own, so a public resolver never follows you home.
  - **Captive portals are handled.** Hotel and café logins work by intercepting DNS, so NetFluss waits until you are actually online before changing anything — switching early is what leaves you connected with nothing loading.
  - It stands aside while a VPN profile controls DNS, and needs the privileged helper, so a switch never costs you a password prompt.
  - Set it up under Preferences → DNS → Automatic DNS.

- **Wi-Fi and Ethernet indicator — what the connection is doing, at a glance.** An optional symbol right of the rates that follows whichever interface carries your traffic: a Wi-Fi glyph on wireless, a cable plug on Ethernet.
  - **Green** connected, **amber** connected but no internet, **red** not connected — each colour yours to choose, so the state does not depend on telling red from green.
  - Amber is real: NetFluss checks internet access the way macOS does, often enough to notice a captive portal or a dead upstream, and rarely enough to cost nothing.
  - With a VPN up the symbol still shows the connection underneath, because the VPN shield beside it already says it is tunnelled.

- **The active DNS resolver in the menu bar.** Its name appears next to the indicators, in a colour you pick, and only while it is not the system default — so the menu bar stays quiet on a network you have not overridden.

<p align="center">
  <img src="Screenshots/NetFluss%202.7%20menu%20bar.webp" width="442" alt="NetFluss 2.7 menu bar: rates, Wi-Fi indicator, VPN shield, country flag and the active resolver">
</p>

- **Rename the built-in DNS profiles.** Call Cloudflare "Home" or Quad9 "Work"; the new name appears in the popover switcher, the menu bar and every rule. The servers stay fixed, so a name can never point somewhere it does not say.

- **Per-node proxy statistics.** For sing-box, mihomo, Clash Verge and other clients with a Clash API, NetFluss records how much traffic each outbound node carried and shows it in the Statistics window — useful when your subscription is metered. Traffic the controller counts but cannot attribute to a node is listed separately rather than quietly lost.

- **A bigger, clearer VPN indicator.** The shield is sized independently of the rate font (10–18 pt) instead of being stuck at the size of the text, and your chosen colour now applies whether or not a tunnel is up.

- **Fixes.** Explanations in Preferences no longer cut off mid-sentence, and hovering shows the full text. The empty settings window that appeared at every launch is gone. "Grant Location Access" now works instead of silently doing nothing.

## New in 2.6

- **VPN indicator in the menu bar — protected at a glance.** An optional dot or shield right of the upload and download rates shows whether a VPN is up, in a size you pick (10–20 pt) so it stays readable next to the rates. It works with the **VPN connections built into NetFluss** *and* with **external VPN clients** — Tunnelblick, the WireGuard app, Mullvad, Tailscale, the macOS VPN settings and others: NetFluss detects any active tunnel, no matter which app started it.
  - Pick the colour, and choose whether the indicator stays visible (dimmed) while no VPN is connected.
  - Optionally add the **flag of the country your public IP is in**, so you see your exit location without opening the popover. It updates within seconds when a VPN connects or disconnects.
  - Enable both under Preferences → Appearance. Detection is lightweight and only runs while one of the options is on.

<p align="center">
  <img src="Screenshots/NetFluss%20VPN%20indicator.webp" width="420" alt="NetFluss VPN indicator and country flag in the menu bar">
</p>

- **Traffic Timer — measure traffic from start to stop.** A new optional popover section that works like the stopwatch on your phone: press start and it adds up download and upload from that moment on — handy for checking how much a download, a backup or a video call really moves.
  - Pause, resume and reset with round buttons; the elapsed time, the running total, the **average download and upload rate** and a download/upload split bar are always in view.
  - The **starting time** (and, while paused, when you paused) is shown under the total.
  - It keeps counting while the popover is closed and survives a restart (it comes back paused). Turn it on in Preferences → Appearance, in the popover sections list.

<p align="center">
  <img src="Screenshots/NetFluss%20Traffic%20Timer.webp" width="420" alt="NetFluss Traffic Timer in the popover">
</p>

- **Auto-update** — NetFluss now keeps itself up to date. Once a day it checks for a new version and shows you what's new; one click downloads, verifies and installs the update and relaunches NetFluss — or skip it, or get reminded later. **Check for Updates…** is also in the menu bar icon's right-click menu and in About, and the daily check can be switched off in Preferences → General. Every update is verified with an EdDSA signature *and* NetFluss's Apple Developer ID before it is installed. *Coming from 2.5 or earlier? Download 2.6 once manually — from then on NetFluss updates itself.*

- **Clearer router connection errors** — OPNsense, OpenWRT and UniFi now say exactly what went wrong instead of a generic "cannot reach": HTTPS refused (with the `http://` or port to enter instead), a TLS failure, or a changed router certificate — with a new **Trust Current Certificate** button in the OPNsense credential test. Addresses like `router.lan:8443` are accepted, and re-trusting a certificate now works for URL-form addresses too. (#56)

- **Complete German, 简体中文 and 繁體中文 translations** — every remaining dialog and message, including router, VPN and speed-test errors, is now translated.

## New in 2.5

- **Network Slice — see who your Mac is talking to, right now.** A dedicated live-traffic window, opened from the menu bar icon's right-click menu. A rolling Traffic Rate chart at the top, and below it three linked columns — **Network Hosts**, **Services**, and **Apps** — each ranked by volume with a relative usage bar. Remote hosts are reverse-resolved to hostnames and tagged with a country flag, so a row reads `dns.google 🇺🇸` instead of a bare IP.
  - Each column has a **⚡ live / Σ accumulated** toggle: ⚡ shows only the last sample interval (what is moving *this second*), Σ shows the running total since you opened the window.
  - **Pause** freezes the view so you can read a burst without it scrolling away.
  - Built on the same lightweight `netstat` diffing NetFluss already uses — **no packet capture, no `nettop` daemon, no extra privileges**, and sampling stops the moment you close the window.

<p align="center">
  <img src="Screenshots/NetFluss%20Network%20Slice.webp" width="820" alt="NetFluss Network Slice window">
</p>

  - **Click any row to drill in.** A **host** expands to every connection with it — which app, local and remote port, protocol, service, and per-connection download/upload.

<p align="center">
  <img src="Screenshots/NetFluss%20Network%20Slice%20Network%20Hosts%20Details.webp" width="820" alt="Network Slice — network host details">
</p>

  - A **service** (https, imaps, a bare port number…) expands to every host and app using it — useful for answering "what is all this HTTPS traffic, actually?"

<p align="center">
  <img src="Screenshots/NetFluss%20Network%20Slice%20Services%20Details.webp" width="820" alt="Network Slice — service details">
</p>

  - An **app** expands to every host it is currently connected to, with the service and port for each.

<p align="center">
  <img src="Screenshots/NetFluss%20Network%20Slice%20App%20Details.webp" width="820" alt="Network Slice — app details">
</p>

- **Data Usage totals, right in the popover** — a new section showing how much you have actually moved, without opening a separate window: **Upload**, **Download**, and an emphasised **Total** row, each split across a **Today** and a **This Month** column, read from the history NetFluss already collects. It updates live while the popover is open, and a chart button in its header jumps straight to the full Bandwidth Statistics window. Enable it under Preferences → Statistics (it needs historical statistics collection turned on); tunnel adapters can be excluded from the figures, and loopback and AirDrop always are. (Thanks to [@truekasun](https://github.com/truekasun).)

- **VPN fixes — WireGuard and Intel Macs.** A round of fixes for issues reported against the 2.4 VPN client:
  - **Universal (Intel) VPN binaries are back.** The bundled OpenVPN and WireGuard toolchain ships arm64 *and* x86_64 slices again, both targeting macOS 13, so VPN works on Intel Macs. The release build now hard-fails if either slice is missing, so it can't regress silently. (#48)
  - **WireGuard no longer corrupts your DNS.** `wg-quick`'s orphan-prone DNS monitor is stopped, private tunnel DNS is routed *through* the tunnel, and NetFluss now tracks the real `utun` interface instead of guessing. Teardown, file permissions, and stale-config cleanup were hardened. (#48, #50)
  - **The real OpenVPN failure reason** is surfaced instead of a generic error, and a new **VPN Diagnostics** log (Preferences → VPN) records the bundled tools, their architecture, and the connection tool's full output — copyable in one click for bug reports. (#49)
  - **Helper repair** — "Install helper" now fixes a stale registration, and the helper re-registers itself when the app bundle moves.

- **Lower energy use and better stability**
  - Fixed a crash caused by a data race on the process-name cache behind Top Apps.
  - Network diagnostics are only recorded while a capture is actually running; failing router monitors back off exponentially instead of retrying in a tight loop; statistics pruning is throttled and polling suspends on screen sleep/lock.
  - Main-thread stalls were taken out of the DNS, VPN, and Preferences paths, the statistics archive loads off the main thread, and adapter drag-reordering no longer churns.

- **Security hardening** — router monitors use TOFU certificate pinning with session reuse and never silently downgrade to HTTP; Keychain items are pinned to this device; OpenVPN configs are sanitized before use; the IKEv2 password is kept out of `argv`; helper logs are opened `O_NOFOLLOW`.

- **UniFi: UDR and API-key support** — UniFi Dream Router is supported, and you can authenticate with a Network API key instead of a local admin account (API keys work with 2FA enabled and never expire), with clearer, more granular connection errors.

- **More accurate usage totals** — loopback and AirDrop are excluded from totals, since they never carry internet traffic. (#54)

- **Complete German, 简体中文 and 繁體中文 translations** for everything above.

## New in 2.4

- **Built-in VPN client** — NetFluss now ships with a lean VPN client. Many VPN providers offer profiles for routers; you can now import them straight into NetFluss and connect from the menu bar, so you are no longer dependent on the provider's own client software. NetFluss supports the **OpenVPN** protocol, **WireGuard**, and native **IKEv2 / IPsec / L2TP**.
  - Pick a profile and server, connect/disconnect, and see the connection status, exit country & flag, and public IP — right from the popover.
  - **Per-profile DNS** — apply one of your NetFluss DNS presets while a VPN is connected; the previous resolver is restored automatically on disconnect.
  - **Auto-reconnect** — automatically re-establish a tunnel that drops, with exponential backoff.
  - **Connect on launch** — bring a chosen profile up when NetFluss starts.
  - Import, rename, reorder, and delete profiles in Preferences → VPN; credentials are stored in the macOS Keychain.

<p align="center">
  <img src="Screenshots/NetFluss%20VPN%20Popover.webp" width="420" alt="NetFluss VPN in the popover">
</p>

<p align="center">
  <img src="Screenshots/NetFluss%20VPN%20settings.webp" width="820" alt="NetFluss VPN settings">
</p>

- **Much lower energy use** — background sampling was reworked so NetFluss's Activity Monitor energy impact drops back to normal menu-bar-app levels (no more heavyweight per-process sampling running every few seconds).

- **Accurate download rate in every scenario** — the macOS 26.5 fix for the frozen `ifi_ibytes` inbound counter now reads a lightweight kernel-statistics source, so the download number and Bandwidth Statistics history stay correct without the earlier CPU cost.

- **"System default" menu bar color** — a new colour choice that follows the menu bar appearance automatically, staying legible when the wallpaper switches between light and dark. (Thanks to [@mvanhorn](https://github.com/mvanhorn).)

## New in 2.3

- **Wi-Fi manager in the popover** — see every nearby Wi-Fi network, switch with a click, pin SSIDs to the top of the list, and have temporarily out-of-range pinned networks stay visible until you unpin them. Passwords entered through NetFluss are written into macOS's Known Networks via the privileged helper, so the standard macOS Wi-Fi menu will reuse them later — even if NetFluss isn't running. Especially handy on travel or in environments with many SSIDs.

<p align="center">
  <img src="Screenshots/FileFluss%20wifi%20manager.webp" width="420" alt="NetFluss Wi-Fi manager">
</p>

- **Customisable popover sections** — Preferences → Appearance now lets you drag the popover segments (Download / Upload, Network adapters, Network flow, DNS, Router, Wi-Fi Networks, Top Apps) into any order you like, and tick or untick each section right from the reorder list. The visibility toggles stay in sync with the existing per-section toggles elsewhere in Preferences.

<p align="center">
  <img src="Screenshots/FileFluss%20Popover%20sections.webp" width="420" alt="NetFluss popover section customisation">
</p>

- **Wi-Fi settings pane** — new Preferences → Wi-Fi pane with a toggle to enable the section and an option to cap the list to the strongest N networks (pinned and currently-connected networks always show). Preferences → General now also exposes one-click buttons to grant Location access and install the privileged helper, so the user never has to hunt for the right pane in System Settings.

<p align="center">
  <img src="Screenshots/FileFluss%20Wifi%20settings.webp" width="420" alt="NetFluss Wi-Fi settings pane">
</p>

- **Fix for Macs whose download counter stayed at 0.00** — on macOS 26.5 the kernel's `ifi_ibytes` counter is frozen on the active physical Wi-Fi / Ethernet adapter for some configurations (often Macs with a managed profile or specific NetworkExtension-based security software). NetFluss now detects that and substitutes a per-process inbound rate from `nettop` so both the menu-bar number and the Bandwidth Statistics history record correctly. Auto-pauses the helper subprocess when no real traffic is happening, so unaffected Macs see no extra CPU usage.

<p align="center">
  <img src="screenshot.png" width="420" alt="NetFluss screenshot">
</p>

## Features

### Menubar

- Live upload ↑ and download ↓ rates displayed in the menu bar
- Four menu bar styles: Standard, Unified pill, Dashboard, and Icon
- Separate color choices for upload arrow, download arrow, upload number, and download number
- Monospaced digits for stable layout
- Configurable font size (8–16 pt), font style (Monospaced / System / Rounded), pinned unit, and decimal precision
- **Icon mode** — switch to a single symbol in the menu bar and choose between multiple icon options, including the NetFluss app-style icon
- **VPN indicator & country flag** — optional marks right of the rates: a VPN status dot, shield, globe or bars (custom colour, dimmed while the tunnel is down, optionally hidden altogether when disconnected) that works with NetFluss' built-in VPN connections and with external VPN clients (Tunnelblick, WireGuard, Mullvad, Tailscale, macOS VPN settings, …), plus the flag of your public IP's country, which can be limited to the times a tunnel is actually up. Both marks share one size setting, independent of the rate font.
- **Wi-Fi / Ethernet link indicator** — an optional symbol that follows the interface carrying your traffic and colours itself by state: connected, connected without internet (captive portal or dead upstream), or not connected. All three colours are configurable
- **Active DNS resolver** — optionally show the current resolver's name in the menu bar, in a colour of your choosing, shown only while it differs from the system default
- **Launch at login** — toggle in Preferences → Launch

### Popover

- **Header** — total Download and Upload rates shown prominently at the top
- **Adapter cards** — each active network interface as a card with:
  - SF Symbol icon for Wi-Fi, Ethernet, or other adapters
  - Link speed badge (Wi-Fi TX rate or Ethernet speed)
  - Per-card DL/UL rates with coloured arrows
  - Wi-Fi frequency band (2.4 GHz / 5 GHz / 6 GHz) or "Ethernet"
  - ↺ reconnect button — cycles the adapter off and back on (Wi-Fi: no password needed; Ethernet: approved via the NetFluss helper)
  - ℹ️ **Wi-Fi detail popover** — click the (i) button on any Wi-Fi card to see: Standard (e.g. Wi-Fi 6 / 802.11ax), Security (WPA3 Personal, etc.), Channel & Width, RSSI, Noise, SNR, ESSID, BSSID (with copy), and Tx Rate
- **IP addresses** — two display modes:
  - **List view** — External, Internal, and Router IP, each with a one-click copy button
  - **Connection flow view** — visual network path from your Mac through the router (and VPN, if active) to the internet, with country flag for VPN exit nodes
- **DNS Switcher** — switch between DNS providers directly from the popover (enable in Preferences):
  - Built-in presets: System Default, Cloudflare, Google, Quad9, OpenDNS
  - Add your own custom DNS presets with up to four DNS servers
  - **Rename the built-in presets** — the new name is used everywhere; the servers stay fixed
  - Shows the currently active DNS with a green checkmark
  - Built on a bundled privileged helper for reliable DNS changes and Ethernet resets
- **Automatic DNS by network** — per-SSID rules that switch the resolver when you join a network, optionally pinned to a single access point, with a catch-all for everything else:
  - Waits out captive portals before changing anything, so a hotel login page still works
  - Suspends itself while a VPN profile is controlling DNS
  - Requires the privileged helper, so switching never prompts for a password
- **Wi-Fi Switcher** — list nearby Wi-Fi networks and join them from the popover (enable in Preferences):
  - Tap a known network to join silently; new secured networks prompt for a password
  - Successful joins are written into macOS's Known Networks via the privileged helper, so the system Wi-Fi menu reuses the password later — even if NetFluss isn't running
  - **Pin SSIDs** to the top of the list; pinned networks stay visible (marked "Not available") even when out of range, and a tap re-triggers a targeted scan to try reconnecting
  - **(i) details** popover per row showing band, channel, RSSI, security, BSSID
  - Optional "only show the N strongest" cap so the list stays short in crowded environments
- **Router Bandwidth** — shows total WAN download/upload rates from supported routers:
  - **Fritz!Box** via TR-064 API
  - **UniFi** via the UniFi OS / controller REST API
  - **OpenWRT** via the ubus JSON-RPC API
  - **OPNsense** via the OPNsense REST API
- **Top Apps** — optional section listing the top 5 processes by current network traffic, with a relative usage bar per app (enable in Preferences)
  - **Live updates while visible** — app traffic refreshes live while the popup or pinned window is open
  - **App filtering** — hide noisy background processes (e.g. mDNSResponder) from the list via Preferences or hover to hide directly
- **Data Usage** — optional section with Upload, Download, and Total rows across a Today and a This Month column, read from the collected history and updated live while the popover is open; a chart button opens the full Bandwidth Statistics window (enable in Preferences → Statistics)
- **Traffic Timer** — optional section styled like a phone stopwatch: start it and it adds up download and upload from that moment on, with average rates, a download/upload split bar, and the starting time; pause, resume, or reset at any time. It keeps measuring while the popover is closed and survives a relaunch (paused)
- **Pin button** — turn the popup into a movable floating window so NetFluss can stay open like a live widget
- **Scrollable popover** — the popover is scrollable and resizable for smaller screens, preventing overflow when many adapters or sections are active
- **Edge-aware popover positioning** — keeps the popover fully visible when the menu bar icon sits near the left or right screen border
- **Footer** — quick access to Preferences, About, and Quit

### Network Slice

- **Live traffic window** — "who your Mac is talking to right now", opened from the menu bar icon's right-click menu
- **Traffic Rate chart** — rolling download/upload timeline across the last minute
- **Three linked columns** — Network Hosts, Services, and Apps, each ranked by volume with a relative usage bar
  - Remote hosts are reverse-resolved to hostnames and tagged with a **country flag**
  - Services are named where known (https, imaps, …) and fall back to `Port N`
- **⚡ live / Σ accumulated toggle** per column — the last sample interval only, or the running total since the window was opened
- **Drill-down** — click any host, service, or app to see its individual connections with app, local port, remote port, protocol, service, and per-connection download/upload
- **Pause** — freeze the view to read a burst of traffic
- **No packet capture** — reads the per-connection byte counters macOS already keeps, the same source as Top Apps and app statistics; no `nettop`, no extra privileges, and sampling stops when the window closes

<p align="center">
  <img src="Screenshots/NetFluss%20Network%20Slice.webp" width="820" alt="NetFluss Network Slice window">
</p>

### VPN

- **Lean built-in VPN client** — connect to your VPN without installing the provider's own client app
- **Import provider profiles** — single config files, a folder of them, or a `.zip` bundle (e.g. a provider's router profiles); each config becomes a selectable server
  - **OpenVPN** (`.ovpn`) and **WireGuard** (`.conf`) run via bundled, signed binaries through the NetFluss privileged helper
  - **IKEv2 / IPsec / L2TP** via the native macOS VPN stack (username/password / EAP)
- **Popover controls** — choose a profile and server, connect/disconnect, and see the live status, exit-node country & flag, and public IP
- **Per-profile DNS** — apply a DNS preset while connected; the previous resolver is restored on disconnect
- **Auto-reconnect** — automatically re-establish a dropped tunnel, with exponential backoff
- **Connect on launch** — start a chosen profile automatically when NetFluss launches
- **Profile management** — import, rename, reorder, and delete profiles in Preferences → VPN; credentials stored securely in the macOS Keychain
- **Config checks** — imported configs are checked before they run, and anything that could run code with administrator rights (WireGuard `PostUp`-style hooks, OpenVPN plugins) is refused
- **VPN Diagnostics** — a log in Preferences → VPN recording the bundled tools, their architecture, and the connection tool's full output; copy it to the clipboard in one click for bug reports

### Statistics

- Dedicated statistics window with `1H`, `24H`, `7D`, `30D`, and `1Y` ranges
- Download and upload timelines, top adapters, and top apps
- Historical bandwidth analysis by adapter and by app
- Top adapter ranking with automatic `Other` grouping when many interfaces are active
- Top 10 apps for download and upload over each selected range
- **Per-proxy-node traffic** for clients that expose the Clash API (sing-box, mihomo, Clash Verge and others) — every outbound node listed, not a top ten, so a metered subscription can be reconciled; traffic the controller cannot attribute to a node is shown separately rather than dropped
- Minute-level detail for the `1H` view
- Optional app statistics collection with energy-conscious background sampling
- Demo/sample data mode for previewing the interface before real history accumulates
- Improved app attribution for Safari/WebKit traffic and more reliable adapter accounting for LAN/NAS transfers

<p align="center">
  <img src="Screenshots/statistics.webp" width="820" alt="NetFluss statistics window">
</p>

### Speed Test

- Dedicated speed test window launched from the menu bar icon context menu
- Integrated M-Lab and Cloudflare speed tests
- Download, upload, latency, jitter, and server details in a dedicated window
- Provider selector remembered between runs
- Right-click the menu bar icon to start a test instantly
- Speed test history can be opened without automatically starting a new test
- Persistent speed test history stored locally on the Mac
- Notes field for each saved result, useful for remembering where or why the test was taken
- Compact locale-aware timestamps in speed test history

<p align="center">
  <img src="Screenshots/speedtest.webp" width="820" alt="NetFluss speed test">
</p>

#### Speed Test History

<p align="center">
  <img src="Screenshots/speedtest%20history.webp" width="820" alt="NetFluss speed test history">
</p>

### Preferences

- Clear pane-based Preferences window with sections for General, Adapters, Statistics, Appearance, Top Apps, DNS, Wi-Fi, and Router settings
- **Language selector** — choose English, German, French, Spanish, Simplified Chinese, Traditional Chinese, or follow the macOS system language
- **General** — launch at login, refresh interval (0.5 – 5 seconds), display rates in bits or bytes, and automatic update checks once per day (can be switched off)
- **Transfer Settings** — export your settings, DNS presets and rules, VPN profiles and passwords (password-protected) and your usage history to a `.netfluss` file, and import it on another Mac or a Windows PC
- **Adapters** — show/hide inactive adapters, show/hide other adapters (VPN, virtual interfaces), adapter grace period, per-adapter visibility toggles, custom names, and drag-to-reorder
- **Statistics** — toggle historical adapter statistics and app statistics separately
- **Appearance** — upload/download arrow colours, upload/download number colours, menu bar style, menu bar size, font style, pinned unit, decimal places, IP address display options, and **drag-to-reorder popover sections** with per-section visibility toggles
- **General → System access** — one-click buttons to grant Location access (required to list Wi-Fi networks) and to install the privileged helper used for DNS changes and Wi-Fi credential persistence
- **IP addresses** — choose List, Flow, or None for the popover IP section, plus IPv4/IPv6 external IP preference
- **Top Apps** — show/hide the section, configure the grace period, and filter noisy background apps from the live Top Apps list
- **DNS Switcher** — toggle the DNS picker in the popover; includes built-in presets plus editable custom presets with up to four server fields, visibility toggles, drag-to-reorder, and delete for each preset
- **Wi-Fi Switcher** — toggle the Wi-Fi networks picker in the popover and optionally cap the list to the strongest N networks; pinned and currently-connected networks are always shown regardless of the cap
- **Router** — configure Fritz!Box, UniFi, OpenWRT, and OPNsense bandwidth monitoring in one place, with credentials stored securely in macOS Keychain where needed
- Options to calculate total bandwidth from only visible adapters and to exclude VPN/tunnel adapters from totals while still showing them in the adapter list

<p align="center">
  <img src="Screenshots/FileFluss%20New%20preferences.webp" width="820" alt="NetFluss preferences window">
</p>

<p align="center">
  <img src="Screenshots/FileFluss%20New%20languages.webp" width="820" alt="NetFluss language preferences">
</p>

### About

- Version number with link to release notes on GitHub
- Made by Rana GmbH — www.ranagmbh.de
- Refreshed app icon introduced with NetFluss 2.x
- **Auto-update** — Check for Updates (also in the menu bar icon's right-click menu) shows what's new and downloads, verifies, installs and relaunches the new version in one click; updates are verified with an EdDSA signature and the Apple Developer ID
- Optional daily background update check that offers new versions with Install / Skip / Remind Me Later

<p align="center">
  <img src="Screenshots/About%20with%20new%20icon.webp" width="420" alt="NetFluss About window with new icon">
</p>

## Requirements

- **Mac:** macOS 13 Ventura or later (OpenVPN and WireGuard need macOS 14 Sonoma or later)
- **Windows:** Windows 10 version 2004 or later, or Windows 11, on x64 or Arm. Encrypted DNS needs Windows 11 (DNS-over-TLS: 24H2)
- To build from source: Xcode 15+ or a Swift 5.10+ toolchain for the Mac; the .NET 10 SDK for Windows ([windows/README.md](windows/README.md))

## Install

**Mac:** download `NetFluss-2.9.zip` from the [latest release](https://github.com/rana-gmbh/NetFluss/releases/latest), unzip it, and move `NetFluss.app` to `/Applications`.

NetFluss is notarized and signed with a Developer ID certificate, so Gatekeeper should clear it automatically on first launch.

You can also use Homebrew to install NetFluss on the Mac:

```bash
brew tap rana-gmbh/netfluss
brew trust rana-gmbh/netfluss
brew install --cask netfluss
```

Homebrew requires third-party taps to be trusted before it will load them, so the `brew trust` step is needed once. Without it, the install stops with `Error: Refusing to load cask rana-gmbh/netfluss/netfluss from untrusted tap`. Later updates come through `brew upgrade --cask netfluss`.

**Windows:** run `NetFluss-Setup-2.9.0-x64.exe` (or `-arm64`) from [NetFluss 2.9 for Windows](https://github.com/rana-gmbh/NetFluss/releases/tag/win-v2.9.0). A portable zip is there too.

## Build from source

```bash
swift build -c release
```

Or open `Package.swift` in Xcode and run the executable scheme.

## Notes

- Wi-Fi SSID and band use CoreWLAN. macOS may prompt for Location Services permission to expose SSID details.
- Ethernet link speed is read from `ifi_baudrate` and may show `—` when unavailable.
- External IP is fetched from `ipwho.is` (with `api.ipify.org` as fallback).
- Popup Top Apps uses live per-process sampling while visible; historical app statistics can be enabled separately in Preferences.
- DNS changes and Ethernet resets in the packaged app use the bundled NetFluss helper and may require one-time system approval.
- OpenWRT monitoring expects ubus access to be available on the router; a manual host can help when auto-detection resolves to a different gateway.
- OPNsense monitoring requires API credentials created in OPNsense and can use a manually configured host when auto-detection points to another router.
- Speed test adapter pinning is not implemented yet; tests currently follow the default active route.

## Contributors

Thanks to everyone who has improved NetFluss with their code:

- [ninelives233](https://github.com/ninelives233): NetFluss no longer falls back to a CPU-heavy `nettop` when macOS reports harmless network-statistics errors ([#66](https://github.com/rana-gmbh/NetFluss/pull/66), in 2.8).
- [nisamd](https://github.com/nisamd): an option to exclude traffic to devices on your local network, such as a NAS or a home server, from Top Apps and app statistics ([#76](https://github.com/rana-gmbh/NetFluss/pull/76)).

## Buy me a coffee

If you enjoy using NetFluss please consider supporting the project via this link: https://buymeacoffee.com/robertrudolph

## License

NetFluss is released under the [GNU General Public License v3.0](LICENSE).
Copyright © 2026 Rana GmbH
