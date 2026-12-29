# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build

```bash
swift build -c release                                    # arm64 only (fast, for local testing)
swift build -c release --arch arm64 --arch x86_64        # universal binary (for releases)
```

No Xcode project — SPM only (`Package.swift`). Minimum platform: macOS 13.

## Run for testing

Open `.build/release/Netfluss` directly or `swift run` (debug build). The app is a `LSUIElement` (menu-bar-only, no Dock icon).

Important: text input and focus can behave differently when running the raw binary (`.build/.../Netfluss`) versus a real bundled `Netfluss.app`. If typing does not work in text fields during local testing, verify the issue with a packaged `.app` before changing UI code.

## Manual release build (notarized zip)

The CI workflow (`.github/workflows/release.yml`) handles this automatically on tag push. To build locally:

```bash
swift build -c release --arch arm64 --arch x86_64
mkdir -p NetFluss.app/Contents/{MacOS,Resources,Frameworks,Library/HelperTools,Library/LaunchDaemons}
cp .build/apple/Products/Release/Netfluss NetFluss.app/Contents/MacOS/NetFluss
cp .build/apple/Products/Release/NetflussPrivilegedHelper NetFluss.app/Contents/Library/HelperTools/NetflussPrivilegedHelper
cp Packaging/Info.plist NetFluss.app/Contents/Info.plist
cp Packaging/LaunchDaemons/com.local.netfluss.privilegedhelper.plist \
  NetFluss.app/Contents/Library/LaunchDaemons/com.local.netfluss.privilegedhelper.plist
cp Packaging/Resources/AppIcon.icns NetFluss.app/Contents/Resources/AppIcon.icns
cp Packaging/Resources/AppIconDark.icns NetFluss.app/Contents/Resources/AppIconDark.icns
cp -R Packaging/Resources/SpeedTest NetFluss.app/Contents/Resources/SpeedTest
cp -R Packaging/Resources/*.lproj NetFluss.app/Contents/Resources/   # REQUIRED — see note below
ditto .build/apple/Products/Release/Sparkle.framework NetFluss.app/Contents/Frameworks/Sparkle.framework   # REQUIRED — linked via @executable_path/../Frameworks; missing = dyld abort at launch
# Bundle the universal (arm64 + x86_64) VPN toolchain: openvpn + WireGuard
# (wireguard-go, wg, wg-quick, bash) and their dylib closures, all rewritten to
# @loader_path and signed. Needs no `brew install` — it downloads pinned Homebrew
# bottles straight from ghcr.io (both arm64_sonoma and x86_64 sonoma), so the
# Intel slice is produced on Apple Silicon with no Intel Mac / Intel CI runner.
# Both slices target macOS 14, so OpenVPN and WireGuard need macOS 14 (the app itself runs on 13). Version pins live at
# the top of the script; refresh only to versions that still publish an x86_64
# `sonoma` bottle, and update Packaging/VPN/bottles.sha256 with them. Use INTEL=0 for a quick arm64-only local bundle.
./Packaging/VPN/build-vpn-bundle.sh NetFluss.app/Contents/Library/VPN "Developer ID Application: Rana GmbH (D6P24X5377)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.x.x" NetFluss.app/Contents/Info.plist
xattr -cr NetFluss.app   # strip resource-fork/Finder xattrs or codesign fails with "resource fork ... not allowed"
# Sparkle: sign its nested helpers inside-out (never --deep), then the framework
S=NetFluss.app/Contents/Frameworks/Sparkle.framework/Versions/B
codesign --force --sign "Developer ID Application: Rana GmbH (D6P24X5377)" --options=runtime --timestamp "$S/XPCServices/Installer.xpc"
codesign --force --sign "Developer ID Application: Rana GmbH (D6P24X5377)" --options=runtime --timestamp --preserve-metadata=entitlements "$S/XPCServices/Downloader.xpc"
codesign --force --sign "Developer ID Application: Rana GmbH (D6P24X5377)" --options=runtime --timestamp "$S/Autoupdate"
codesign --force --sign "Developer ID Application: Rana GmbH (D6P24X5377)" --options=runtime --timestamp "$S/Updater.app"
codesign --force --sign "Developer ID Application: Rana GmbH (D6P24X5377)" --options=runtime --timestamp NetFluss.app/Contents/Frameworks/Sparkle.framework
codesign --force --sign "Developer ID Application: Rana GmbH (D6P24X5377)" \
  --options=runtime --timestamp NetFluss.app/Contents/Library/HelperTools/NetflussPrivilegedHelper
# Releases sign with Netfluss-vpn.entitlements (IKEv2 `allow-vpn` + encrypted-DNS
# `dns-settings`), which only launch with the Developer ID profile embedded. That
# profile must grant both (Personal VPN + Network Extensions on the App ID).
cp NetFluss_Developer_ID_VPN.provisionprofile NetFluss.app/Contents/embedded.provisionprofile
codesign --force --sign "Developer ID Application: Rana GmbH (D6P24X5377)" \
  --options=runtime --timestamp --entitlements Netfluss-vpn.entitlements NetFluss.app
ditto -c -k --sequesterRsrc --keepParent NetFluss.app Netfluss-1.x.x.zip
xcrun notarytool submit Netfluss-1.x.x.zip --apple-id <id> --password <pwd> --team-id D6P24X5377 --wait
xcrun stapler staple NetFluss.app
```

Signing identity: `Developer ID Application: Rana GmbH (D6P24X5377)`
Team ID: `D6P24X5377`
Bundle ID: `com.local.netfluss`

**Do not skip the `*.lproj` copy.** `AppLanguage.bundle(for:)` in `Localization.swift` looks up `Localizable.strings` in `Bundle.main`; if the `.lproj` folders are missing from `Contents/Resources/` it falls back to `Bundle.module`, which traps at launch (`resource_bundle_accessor.swift: Fatal error: unable to find bundle named NetFluss_Netfluss`) because the SPM resource bundle is not shipped inside the `.app`. The app crashes on startup with no visible UI. The CI workflow (`release.yml`) already does this copy; the manual steps must match.

## Architecture

Netfluss is a pure-SwiftPM macOS menu bar app. Its only third-party dependency is Sparkle 2 (in-app updates), pinned exactly in `Package.swift`; `Sparkle.framework` must be copied into `Contents/Frameworks` and signed (see the manual release steps).

### Startup sequence (important)

`AppDelegate.applicationDidFinishLaunching` → creates `AppState` → which creates `NetworkMonitor` then `StatusBarController`. **`AppState` must not be initialised before `applicationDidFinishLaunching`** — doing so (e.g. as a SwiftUI `@StateObject`) causes an NSCGSPanic/EXC_BAD_INSTRUCTION crash on Intel Macs (macOS 13) because `NSStatusBar.system.statusItem()` is called before the window-server connection exists.

### Key objects and their roles

| File | Role |
|---|---|
| `Netfluss.swift` | `@main` entry, `AppDelegate` wiring |
| `AppState.swift` | Owns `NetworkMonitor` + `StatusBarController`; registers all `UserDefaults` defaults |
| `NetworkMonitor.swift` | `@MainActor ObservableObject`; drives a `DispatchSourceTimer`; publishes `adapters`, `totals`, `topApps`, IP addresses, DNS state |
| `StatusBarController.swift` | Owns `NSStatusItem` + `NSPopover`; subscribes to `monitor.$totals` via Combine; handles menu bar label vs icon mode |
| `MainWindowStyle.swift` | The main window views (`mainWindowStyle`: `instrument`, the default, `quiet`, `tiles` or `classic`), and per view: section order key, default order, popover height key. Also the pure layouts `InstrumentLayout` and `TilesLayout`. `PopoverSection.isEnabled` / `setEnabled` map a section to its preference |
| `MainWindowParts.swift`, `MainWindowSections.swift`, `RateGraph.swift` | What Instrument, Quiet and Tiles share: window scaffold (height, scrolling, resize grip), `MainWindowLook` (number font, track and line colours), and per section what it shows, when it warns and what a click does. The views only arrange these; Classic has its own |
| `InstrumentView.swift`, `InstrumentSections.swift` | The Instrument view: rates and 60 s graph on top, network flow, then the sections in up to three columns |
| `QuietView.swift` | The Quiet view: one 360 pt column; DNS, Wi-Fi and VPN fold away, one open at a time (`quietOpenSection`) |
| `TilesView.swift` | The Tiles view: 404 pt wide, tiles in one or two columns; DNS, Wi-Fi and VPN open a page in place of the tiles |
| `MenuBarView.swift` | The Classic view: one 340 pt column (header totals, adapter cards in a ScrollView capped at 6, IP section, DNS switcher, Top Apps) |
| `RateHistory.swift` | The last 60 s of total rates for the graph, filled while no window is open |
| `PreferencesView.swift` | Settings window: tabs in the title bar plus search; one `Preferences…Pane.swift` per tab. The `NSWindow` is made by `PreferencesWindowController` |
| `StatisticsView.swift`, `StatisticsChart.swift`, `StatisticsTable.swift` | The statistics window: sums and chart on top, adapters and proxy nodes beside the apps below. `StatisticsLayout` says how many lines each list gets |
| `NetworkSliceView.swift`, `NetworkSliceChart.swift`, `NetworkSliceTables.swift` | The Network Slice window: rates and a 4 min graph on top, hosts, services and apps side by side, every connection below; a click on an entry filters them. Nothing scrolls except "Show all". `NetworkSliceLayout` says how many lines each part gets and how high the window is with them |
| `NetworkSliceManager.swift` | Rates of the last interval and sums since opening per host, service, app and connection; peaks; reverse DNS and countries, only for the 12 biggest hosts. `NetworkSliceTop` cuts a list to the lines there are and sums up the rest |
| `SpeedTestView.swift`, `SpeedTestChart.swift`, `SpeedTestTable.swift` | The speed test window: the numbers of one test and all saved tests side by side on top (the curve of the running one instead), the saved tests with their notes below; a click on one shows it at the top. `SpeedTestLayout` says how many lines the table gets, `SpeedTestSubject` which test is at the top |
| `SpeedTestManager.swift` | Runs M-Lab or Cloudflare in a hidden web page (`Packaging/Resources/SpeedTest`), which must be in a window for that; `receive(_:at:)` takes its reports. Keeps the last 30 results. Never start a test from a unit test: M-Lab publishes the IP address |
| `FittingWindow.swift`, `DataWindowParts.swift` | What the statistics, the Network Slice and the speed test share: the window that is as high as its content until the user sets a height, figures, bars, sortable headings |
| `SettingsControls.swift` | The rows, switches, segments, colour menus and reorder list all panes are built from. A new setting also needs an entry in `PreferencesSearch.swift` (a test checks) |
| `Models.swift` | Value types: `AdapterStatus`, `RateTotals`, `AppTraffic`, `InterfaceSample`, `DNSPreset` |
| `Themes.swift` | `AppTheme` struct + Dracula/Nord/Solarized presets; `Palette` (colours of Instrument, Quiet, Tiles and the settings window, light and dark); `Color(hex:)` extension |
| `Formatters.swift` | `RateFormatter.formatRate()` — bits vs bytes, auto-scaling |
| `EncryptedDNS.swift` | DoH/DoT via `NEDNSSettingsManager` (no helper, no proxy): one per-app system config; switching to plain DNS *pauses* it by limiting it to the dummy match domain `paused.netfluss.invalid` instead of removing it, so the user's approval survives (an on-demand Disconnect rule does NOT stop a running config). The user must switch it on in System Settings › Network › VPN & Filters — apps can't. Needs the `dns-settings` entitlement (raw builds report it unavailable). No DNS-over-QUIC: macOS has no native support |
| `AppUpdater.swift` | Sparkle 2 wrapper: feed = `appcast.xml` on the latest GitHub release (`SUFeedURL`), EdDSA key `SUPublicEDKey` in `Info.plist`; only starts inside a bundled `.app` with that key, otherwise "Check for Updates" opens the releases page |

### Data flow

`DispatchSourceTimer` (main queue) → `NetworkMonitor.refresh()` every N seconds →
- `InterfaceSampler` (BSD `getifaddrs` + CoreWLAN) → updates `adapters` and `totals`
- `NetworkStatisticsClient` (polls the `com.apple.network.statistics` kernel control, ~0% CPU) → Top Apps, app statistics, the Network Slice and the rx fallback. Consumers register with `setDemand(_:_:)`; it polls every 1 s for live consumers and every 10 s when only statistics need it (closed flows push their final counts, so slow polling loses nothing). `netstat -n -b -v` only stands in when the client can't attribute flows (`canAttributeApps`)
- `InterfaceSampler` (SCDynamicStore + `api.ipify.org`) → updates IP addresses

`StatusBarController` subscribes to `monitor.$totals` via Combine and calls `updateLabel()` on every tick.

`MenuBarView` and `PreferencesView` observe `monitor` as `@EnvironmentObject`.

Preferences changes are propagated via `UserDefaults.didChangeNotification` → `StatusBarController.applyPreferences()` → restarts the timer if the interval changed.

### Top Apps — platform notes

Top Apps, app statistics and the Network Slice come from `NetworkStatisticsClient`: per-flow byte counts plus each flow's owning PID and local/remote addresses from its `SRC_DESC` descriptor (offsets in `NetworkStatisticsClient.Layout`, read on macOS 27.2.1; TCP and UDP differ). The client checks the first descriptors' process names against `proc_name` and reports `processAttributionFailed` if the layout moved, in which case all three fall back to `netstat` diffs. A TCP flow described before it connected has no addresses yet; the client asks again and holds its Network Slice bytes until it has them.

- **Never run `nettop`.** It costs >100% CPU on macOS 27 however it is invoked; a test fails if `/usr/bin/nettop` appears in `Sources/`.
- **Don't trust `netstat` rxbytes for download volumes:** on macOS 27.2.1 every TCP socket's rxbytes is twice the real value (txbytes are right).
- `netstat -n -b -v` has two column formats: macOS 15 prints the PID as a column at `rxIndex + 4`, macOS 26+ appends a `name:pid` token. `ProcessNetworkSampler.parseNetstat` tries the token first.
- A raw debug build's child `netstat` sees no inet sockets at all; test netstat paths from the shell or a signed build.
- Rates need a baseline, so "Gathering data…" for a few seconds on first open is expected.

### Popover layout constraint

In the Classic view adapter cards are in a `ScrollView` capped at 6 cards tall (`adapterScrollHeight` in `MenuBarView.swift`). IP addresses and Top Apps are always outside the scroll area. This prevents the popover from growing beyond screen height when many VPN/virtual interfaces are active.

### Adapter ordering and custom names

Stored in `UserDefaults`:
- `"adapterOrder"` — `[String]` of BSD names in user-defined order
- `"adapterCustomNames"` — JSON-encoded `[String: String]` BSD name → custom label

Both are read in `MenuBarView.filteredAdapters()`, `NetworkMonitor.listedAdapters` (the other views) and `PreferencesAdaptersPane.swift`.

### Pictures of the windows

`NETFLUSS_SNAPSHOTS=<folder> swift test --filter WindowSnapshotTests` renders the main window, every settings pane, the statistics window, the Network Slice and the speed test with sample data, light and dark.

## Releasing

Every version ships for macOS and Windows together, from the same commit.

1. Commit and push to `main`; Windows CI must pass on the commit
2. `Tools/release.sh X.Y.Z notes.md` (`--dry-run` checks only). It creates two GitHub releases from the same notes:
   `vX.Y.Z` "NetFluss X.Y.Z" (latest) and `win-vX.Y.Z` "NetFluss X.Y.Z for Windows" (never latest). Their tags start
   `release.yml` (builds, signs, notarizes, staples, uploads the zip and the Sparkle appcast) and `windows-release.yml`.
   Keep them two releases: Sparkle reads `releases/latest/download/appcast.xml`, and Windows installs only look for
   `win-v` tags. `--mac-only` / `--windows-only` release one platform; Windows betas are `X.Y.Z-beta.N --windows-only`.
   Run it locally: a tag pushed by a workflow's `GITHUB_TOKEN` starts no other workflow
3. After the Mac workflow completes, get the SHA256:
   `curl -sL https://github.com/rana-gmbh/netfluss/releases/download/vX.Y.Z/NetFluss-X.Y.Z.zip | shasum -a 256`
4. Update `Casks/netfluss.rb` in the `rana-gmbh/homebrew-netfluss` tap with the new version and SHA256

## Commit style

- Author: rana-gmbh — no `Co-Authored-By` lines
