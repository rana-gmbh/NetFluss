# NetFluss settings profile (`.netfluss`), format version 1

One file carries a user's NetFluss setup from one computer to another: macOS to macOS, Windows to Windows,
or across. Both apps write and read exactly this format. Test fixtures written by each platform live in
`Tests/Fixtures/SettingsProfile/` and are read by both test suites.

## Envelope

UTF-8 JSON. Unknown keys are ignored everywhere, so later versions can add fields. An optional field may be
`null` or missing altogether; readers treat both the same (the Mac writer leaves empty optionals out).

```json
{
  "format": "netfluss-profile",
  "version": 1,
  "createdAt": "2026-12-08T10:15:30Z",
  "platform": "macos",              // "macos" | "windows": the writer
  "appVersion": "2.9",
  "sections": ["settings", "dns", "vpn", "history"],
  "payload": { … },                 // present when not encrypted
  "encryption": { … },              // present when encrypted …
  "ciphertext": "base64"            // … together with this, instead of "payload"
}
```

- `sections` lists what the payload holds, so the import dialog can show it before asking for a password.
- A reader refuses `format` ≠ `netfluss-profile` and `version` > 1.
- **The `vpn` section only appears in an encrypted file.** It carries config files with private keys and the
  stored passwords. Router and proxy-API credentials travel in the same section. An unencrypted file has
  neither.

### Dates

Every timestamp is ISO 8601 in UTC with whole seconds: `2026-12-08T10:15:30Z`. No fractional seconds (the Mac's
`.iso8601` decoder rejects them), no offsets.

### Encryption

```json
"encryption": {
  "kdf": "pbkdf2-sha256", "iterations": 600000, "salt": "base64 (16 bytes)",
  "cipher": "aes-256-gcm", "nonce": "base64 (12 bytes)"
}
```

- Key = PBKDF2-HMAC-SHA256(password as UTF-8, salt, iterations), 32 bytes.
- `ciphertext` = base64(AES-256-GCM ciphertext ‖ 16-byte tag) of the payload JSON (UTF-8).
- Additional authenticated data: the ASCII bytes `netfluss-profile/1`.
- A wrong password and a damaged file both fail the tag check; the app says "wrong password or damaged file".
- Readers accept `iterations` from 100 000 to 10 000 000 and refuse anything else.

## Payload

```json
{
  "settings": { … },     // section "settings"
  "macos":    { … },     // section "settings": Mac-only keys
  "windows":  { … },     // section "settings": Windows-only keys
  "adapters": { … },     // section "settings"
  "dns":      { … },     // section "dns"
  "vpn":      { … },     // section "vpn"
  "credentials": { … },  // section "vpn"
  "history":  { … }      // section "history"
}
```

### `settings`: shared preferences

Keys are the macOS `UserDefaults` names; values are in the Mac's form. Windows maps each key to its own
`AppSettings` property. A reader ignores keys it doesn't know, and keeps the current value for a key whose
value doesn't fit (wrong type, out of range, unknown enum value).

| Key | Type | Windows property | Conversion |
|---|---|---|---|
| `refreshInterval` | number 0.5…5 | `RefreshIntervalSeconds` | |
| `useBits` | bool | `UseBits` | |
| `lookUpPublicIP` | bool | `AllowIpLookups` | |
| `externalIPv6` | bool | `ExternalIPv6` | |
| `automaticUpdateChecksEnabled` | bool | `AutomaticUpdateChecks` | |
| `appLanguage` | `system` `en` `de` `zh-Hans` `zh-Hant` `fr` `es` | `Language` | `System` `English` `German` `SimplifiedChinese` `TraditionalChinese` `French` `Spanish` |
| `showInactive` | bool | `ShowInactiveAdapters` | |
| `showOtherAdapters` | bool | `ShowOtherAdapters` | |
| `totalsOnlyVisibleAdapters` | bool | `TotalsFromVisibleAdaptersOnly` | |
| `excludeTunnelAdaptersFromTotals` | bool | `ExcludeTunnelAdapters` | |
| `adapterGracePeriodEnabled` | bool | `AdapterGraceEnabled` | |
| `adapterGracePeriodSeconds` | number | `AdapterGraceSeconds` | |
| `showTopApps` | bool | `ShowTopApps` | |
| `topAppsGracePeriodEnabled` | bool | `TopAppsGraceEnabled` | |
| `topAppsGracePeriodSeconds` | number | `TopAppsGraceSeconds` | |
| `excludeLocalNetworkTraffic` | bool | `ExcludeLocalNetworkTraffic` | On Windows it applies to Top Apps only |
| `hiddenApps` | [string] | `HiddenApps` | |
| `downloadColor` / `downloadColorHex` | string / `RRGGBB` | `DownloadAccent` / `DownloadCustomHex` | The Mac also writes `automatic` (the colour of the chosen main window view); Windows has no such value and keeps its own |
| `uploadColor` / `uploadColorHex` | string / `RRGGBB` | `UploadAccent` / `UploadCustomHex` | as above |
| `menuBarFontSize` | number 8…16 | `ReadoutFontSize` | |
| `menuBarIconSymbol` | string | `TrayIconGlyph` | `arrow.up.arrow.down` ↔ `arrows`, `antenna.radiowaves.left.and.right` ↔ `antenna`, others the same |
| `menuBarRateAlignment` | `left` `center` `right` | `RateAlignment` | |
| `menuBarVPNIndicator` | `off` `dot` `shield` `globe` `bars` | `VpnIndicator` | |
| `menuBarVPNIndicatorColor` / `…Hex` | string | `VpnIndicatorColor` / `…Hex` | |
| `menuBarVPNShowWhenOff` | bool | `VpnShowWhenOff` | |
| `menuBarVPNIndicatorSize` | number 10…18 | `VpnIndicatorSize` | |
| `menuBarShowCountryFlag` | bool | `ShowCountryFlag` | |
| `menuBarCountryFlagOnlyWithVPN` | bool | `CountryFlagOnlyWithVpn` | |
| `menuBarLinkIndicator` | bool | `LinkIndicator` | |
| `menuBarLinkCheckInternet` | bool | `LinkCheckInternet` | |
| `menuBarLinkProbeURL` | string | `LinkProbeUrl` | |
| `menuBarLinkColorOnline` / `…Hex` | string | `LinkColorOnline` / `…Hex` | likewise `Limited`, `Offline` |
| `menuBarShowResolver` | bool | `ShowResolver` | |
| `menuBarResolverColor` / `…Hex` | string | `ResolverColor` / `…Hex` | |
| `popoverSectionOrder` | [string] | `PopoverSectionOrder` | same raw ids; on the Mac the order of the Classic view |
| `showTotalsHeader` `showAdapterList` `showUsageSummary` `showTrafficTimer` | bool | same names, PascalCase | |
| `connectionStatusMode` / `lastConnectionStatusMode` | `flow` `list` `none` | `ConnectionMode` / `LastConnectionMode` | `Flow` `List` `None` |
| `collectStatistics` `collectAppStatistics` `collectProxyNodeStatistics` | bool | same names, PascalCase | |
| `clashAPIHost` | string | `ClashApiHost` | |
| `speedTestProvider` | `mlab` `cloudflare` | `SpeedTestProvider` | |
| `showDNSSwitcher` | bool | `ShowDnsSwitcher` | |
| `showWifiSwitcher` | bool | `ShowWifiSwitcher` | |
| `wifiLimitEnabled` / `wifiLimitCount` | bool / int | `WifiLimitEnabled` / `WifiLimitCount` | |
| `pinnedWifiSSIDs` | [string] | `PinnedWifiNetworks` | |
| `showVPN` | bool | `ShowVpn` | |
| `fritzBoxEnabled` / `fritzBoxHost` | bool / string | `FritzBoxEnabled` / `FritzBoxHost` | |
| `unifiEnabled` / `unifiHost` / `unifiUseAPIKey` | bool / string / bool | `UniFiEnabled` / `UniFiHost` / `UniFiUseApiKey` | |
| `openWRTEnabled` / `openWRTHost` | bool / string | `OpenWrtEnabled` / `OpenWrtHost` | |
| `opnsenseEnabled` / `opnsenseHost` | bool / string | `OpnSenseEnabled` / `OpnSenseHost` | |
| `networkSliceHostsLive` `networkSliceServicesLive` `networkSliceAppsLive` | bool | `NetworkSliceHostsLive` … | |

`macos` holds the Mac-only keys under their `UserDefaults` names: `menuBarMode`, `menuBarFontDesign`,
`menuBarPinnedUnit`, `menuBarDecimals`, `menuBarUploadTextColor(Hex)`, `menuBarDownloadTextColor(Hex)`,
`mainWindowStyle` (`instrument` `quiet` `tiles` `classic`), and `instrumentSectionOrder`, `quietSectionOrder` and
`tilesSectionOrder` (section ids, as in `popoverSectionOrder`).
`windows` holds the Windows-only `AppSettings` properties under their own names: `MeterStyle`, `ShowArrows`,
`EnforceContrast`, `MeterSurface`, `ReadoutStyle`, `ShowFloatingWidget`, `HideTrayIcon`, `PopoverWidth`,
`ThemeId`, `AutomaticallyInstallUpdates`. Each app applies only its own block.

**Never exported** (machine state, consent, or trust decisions): window positions and sizes
(`popoverHeight`, `instrumentPopoverHeight`, `quietPopoverHeight`, `tilesPopoverHeight`, `PopoverHeight`, `PinnedLeft/Top`, floating widget position), `speedTestMLabConsentAccepted` /
`SpeedTestMLabConsent`, router TLS pins, `trafficTimerSession`, `dnsManualOverrideNetwork`, VPN DNS backups,
helper registration, update-check bookkeeping, first-launch flags, launch at login, `DnsAdapterId`.

### `adapters`

```json
{
  "platform": "macos",
  "items": [ { "id": "en0", "displayName": "Wi-Fi", "customName": "Office", "hidden": false } ],
  "order": ["en0", "en7"]
}
```

`items` lists every adapter that has a custom name, is hidden, or is in `order`. On import:

- Same platform: an item applies to the adapter with the same `id`.
- Other platform: it applies to the present adapter whose display name matches `displayName` (case-insensitive),
  if exactly one does. Items with no match are skipped and counted in the import summary.

### `dns`

```json
{
  "customPresets": [
    { "id": "…", "name": "Home Pi-hole", "servers": ["192.168.1.2"], "transport": null, "endpoint": null },
    { "id": "…", "name": "NextDNS", "servers": ["45.90.28.0"], "transport": "doh",
      "endpoint": "https://dns.nextdns.io/abc123" },
    { "id": "…", "name": "Quad9 TLS", "servers": ["9.9.9.9"], "transport": "dot", "endpoint": "dns.quad9.net" }
  ],
  "presetNames": { "cloudflare": "Work DNS" },
  "hiddenPresets": ["opendns"],
  "presetOrder": ["cloudflare", "…"],
  "autoSwitchEnabled": true,
  "rules": [ { "id": "…", "ssid": "Home", "bssid": null, "presetId": "…", "enabled": true } ],
  "fallbackPresetId": "cloudflare"
}
```

- `transport` is `null` (plain), `"doh"` (endpoint = the https URL) or `"dot"` (endpoint = the TLS server name).
  For encrypted presets `servers` are the bootstrap addresses.
- Built-in preset ids are the same on both platforms. Custom preset ids are opaque strings and are kept as they
  are, so rules, the fallback and VPN profiles that point at them keep working.
- Import: every custom preset is checked by the app's own validator (the same one the Add DNS panel uses) and
  skipped if it fails. A preset whose id exists locally is replaced; a new name that collides with a different
  local preset gets " (2)", " (3)" … appended. Rules are added or replaced by id. `presetNames`, `hiddenPresets`,
  `presetOrder`, `autoSwitchEnabled` and `fallbackPresetId` replace the local values. A rule or fallback that
  names a preset that exists in neither the file nor locally is dropped.
- After a DNS import every encrypted built-in counts as seen (`dnsSeenEncryptedBuiltIns` /
  `DnsSeenEncryptedBuiltIns`), so the app does not hide them again on the next launch.

### `vpn` (encrypted files only)

```json
{
  "profiles": [
    {
      "id": "UUID", "name": "Office", "kind": "openvpn",
      "configFileName": "office.ovpn",
      "servers": [ { "id": "UUID", "label": "Frankfurt", "host": "vpn.example", "port": 1194,
                     "transport": "udp", "configFileName": "office.ovpn" } ],
      "selectedServerIndex": 0,
      "requiresCredentials": true,
      "ikev2": null,
      "options": { "autoReconnect": false, "killSwitch": false, "connectOnLaunch": false,
                   "useProfileDNS": false, "dnsPresetId": null },
      "createdAt": "2026-11-02T09:00:00Z",
      "files": { "office.ovpn": "base64", "certs/ca.crt": "base64" },
      "credentials": { "username": "rob", "password": "…" }
    }
  ]
}
```

- `kind`: `openvpn`, `wireguard` or `ikev2`.
- `files`: every file in the profile's folder, by relative path with `/` separators. Readers refuse absolute
  paths, `..` segments, more than 2000 files and files over 5 MB, as the normal VPN import does.
- `ikev2`: `{ "server": "…", "remoteId": "…", "username": "…" }` for a profile NetFluss set up itself. A profile
  that only wraps a connection the system already had (Mac `nativeServiceName`, Windows entry not owned by
  NetFluss) is not exported, because that connection doesn't exist on the other computer.
- `credentials` is `null` when nothing is stored. Either field may be missing.
- `options.killSwitch` exists only on the Mac; Windows ignores it and writes `false`.
- Import adds each profile, or replaces the one with the same id (its files are replaced as a whole). Only one
  profile may keep `connectOnLaunch`; if a local profile already has it, the imported flag is cleared.
- OpenVPN configs still go through the helper's config policy when they connect, exactly like imported files.

### `credentials` (encrypted files only)

```json
{
  "routers": [ { "kind": "unifi", "account": "192.168.1.1", "username": "admin", "password": "…" } ],
  "clashApiSecret": "…"
}
```

- `kind`: `unifi` (username + password), `unifiApiKey` (`password` = the key), `openwrt` (username + password),
  `opnsense` (`username` = API key, `password` = API secret).
- `account` is the host the credential is stored under (`host[:port]`, or the gateway address when the router
  host is left empty). The import stores it under the same account.
- `clashApiSecret` is omitted when none is stored.

### `history`

```json
{
  "timeZone": "Europe/Berlin",
  "statistics": {
    "adapterDisplayNames": { "en0": "Wi-Fi" },
    "adapterHourly": { "2026-12-08-10": { "en0": { "downloadBytes": 123, "uploadBytes": 45 } } },
    "adapterDaily":  { "2026-12-08":    { "en0": { "downloadBytes": 123, "uploadBytes": 45 } } },
    "appHourly": { … }, "appDaily": { … },
    "nodeHourly": { … }, "nodeDaily": { … }
  },
  "speedTests": [ { "id": "UUID", "provider": "mlab", "startedAt": "…", "finishedAt": "…",
                    "downloadMbps": 512.3, "uploadMbps": 48.1, "latencyMs": 12.0, "jitterMs": 1.2,
                    "serverName": "…", "serverLocation": "…", "note": "…" } ]
}
```

- Bucket keys and maps are exactly those of `statistics.json` (local time of the writer, `yyyy-MM-dd-HH` and
  `yyyy-MM-dd`). Minute buckets are left out: they expire after three hours anyway. `timeZone` is the writer's
  IANA zone (Windows converts its zone id); readers don't shift buckets in version 1.
- Import merges: for every bucket and item the larger download value and the larger upload value win. Importing
  the same file twice changes nothing.
- App buckets are imported only from the same platform, because app names differ between macOS and Windows.
- Speed tests are merged by `id` and the newest 30 kept. Byte counts are unsigned 64-bit integers.
- `statistics.json` is backed up before an import changes it.
