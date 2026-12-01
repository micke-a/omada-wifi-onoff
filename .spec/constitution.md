# Project: Wi-Fi Switch for Omada (omada_wifi_onoff)

> The constitution is the stable spec for this project. Edit it when stack, data model, or design decisions change. New features describe deltas; the constitution describes the current state.

A small app that turns Wi-Fi networks (SSIDs) on and off on a TP-Link Omada controller (OC200). It works on the local network, and through the Omada cloud so Wi-Fi can be turned back on when away from home. API research is in [`docs/omada-open-api.md`](../docs/omada-open-api.md).

## Stack decisions

- Main framework: Flutter (3.41.x stable, Dart 3.11.x)
- Platforms: Android + iOS. iOS scaffolding is present, but verifying an iOS build requires macOS. **No web**, because CORS blocks the Omada cloud API from browsers.
- Bundle / package ID: `me.mikael.omada_wifi_onoff`
- State management: Riverpod (`flutter_riverpod` ^3.3.1). `ProviderScope(retry: null)`, so errors are shown to the user instead of being retried silently.
- Navigation: `go_router` ^17.2.2
- HTTP: `dio` ^5.9.2, wrapped by `lib/services/omada/` (envelope parsing, token handling, request pacing). That folder has **no Flutter imports**, so `tool/omada_probe.dart` can use it too.
- Local storage: `flutter_secure_storage` ^11. A single JSON blob holds the settings, client secrets included.
- Auth: Omada Open API **client credentials**.
  - LAN: organization-level credential created on the controller.
  - Cloud: account-level credential from the Cloud Portal, controller 6.4+.
  - The app requests a new token when the old one expires; it doesn't use refresh tokens.
- Env config: none. All configuration is entered in the app.

## Android targets

- compileSdk: 36
- targetSdk: 36
- minSdk: 24
- `INTERNET` permission is declared in the main manifest.
- Backup is off: `allowBackup="false"` plus `res/xml/data_extraction_rules.xml`, because restored secure-storage data can't be decrypted.
- Release signing: `android/key.properties` (gitignored; see `key.properties.example`). Without it, builds fall back to the debug key.

## Data model

AppSettings (`lib/models/app_settings.dart`):
* `mode`: `auto` | `cloud` | `lan`. Auto uses the LAN if the controller answers within 2 s, otherwise the cloud.
* `cloud`: CloudProfile `{region, clientId, clientSecret, org}`, where `org` is an OmadaOrg `{deviceId, omadacId, serverHost, version}`
* `lan`: LanProfile `{baseUrl, omadacId, clientId, clientSecret, certSha256}`
* `siteId`, `siteName`

Error log (`lib/models/error_report.dart`, `lib/providers/diagnostics.dart`):
* `ErrorReport {time, source, message, detail}`. The last 50 are kept in secure storage under `omada_error_log_v1`.
* All errors go through `errorReporterProvider`:
  - `ErrorLogObserver` reports failing providers under their `name:`;
  - screens report caught failures;
  - `main.dart` reports uncaught Flutter and platform errors.
* Text is passed through `sanitizeForReport` (PSKs, tokens and 32-hex IDs are masked), and reports never include SSID names.
* Nothing leaves the device. `extraErrorSinksProvider` (an `ErrorSink` list, empty by default) is the hook for future telemetry or email.

Clients and groups (`lib/models/omada_groups.dart`, no Flutter imports; providers in `lib/providers/groups.dart`):
* `OmadaClient {mac, name, ip, reservedIp, active, wireless, ssid, networkName, lastSeen}`. It comes from the v2 client list with `scope: 0` (online and offline), falling back to the v1 online list, with DHCP reservation IPs merged in.
* `OmadaGroup {id, name, type: ip|mac, ips: [IpEntry], macs: [MacEntry], builtIn}`. Other group types are skipped, and `IPGroup_Any` counts as built-in.
* `membershipOf(client)`: MAC groups match by MAC. IP groups match the client's `effectiveIp`: the reserved IP, else the current IP **only while the client is online** (an offline client's last IP may belong to another device by now). A /32 entry is removable, while a wider range only matches.
* `GroupEditor`:
  - re-reads the group before every write;
  - sends one `PATCH` with the full list, or a `POST`/`DELETE`, and never retries it;
  - reads the groups back to confirm.
  Omada doesn't allow empty groups, so removing the last entry deletes the group, after confirmation.

Internet access (`lib/models/omada_acl.dart`, `lib/providers/internet.dart`):
* The TL-R605 v1 can't filter by MAC (`GET S/capacity` returns `macFilter: false`), and gateway ACLs only take IP groups. So every MAC group with internet control has a **shadow IP group** (`WS-internet <name>`, the members' `effectiveIp`s as /32 entries without duplicates, or a `0.0.0.0/32` placeholder) and a **gateway ACL**:
  - LAN→WAN, drop, all protocols, to `IPGroup_Any`;
  - its description is tagged `WiFiSwitch block internet for MAC group <id>`.
* ACL `status` true means internet is off. `InternetState` is worked out from the controller (the ACL list plus groups), so every phone sees the same state. Capacity `firewall: false` disables the feature.
* `InternetController`:
  - **off:** re-sync the shadow group, then enable the rule, creating both on first use;
  - **on:** a full `PUT` of the rule with `status: false`;
  - **`syncAddresses`:** re-sync only;
  - **`removeControl`:** delete the ACL, then the shadow group. A failed shadow delete is only logged, since internet is already back.
  - **First switch-off** reuses an unreferenced shadow group with the expected name; if creating the ACL fails, a shadow group it just created is deleted again.
  Each write is sent once, and the ACLs are read back afterwards. `GroupLocks` (`groupLocksProvider`) allows one change per group at a time across `GroupEditor` and `InternetController`. If a membership change succeeds but the follow-up re-sync fails, the snackbar says so and points to Home's "Update block".
* Shadow groups are hidden in every list, chip and picker. Deleting a MAC group, or its last entry, removes its rule first. Adding devices to, or removing them from, a blocked group re-syncs the shadow group.

Omada models (`lib/models/omada_models.dart`, no Flutter imports): `OmadaOrg`, `OmadaSite`, `OmadaSsid {id, name, enabled, band, broadcast, guest, wlanName}`, `ControllerInfo`.

Data sources:
* Omada Open API (`/openapi/v1/{omadacId}/...`), reached either at the LAN controller URL or through `{serverHost}/v1/cloudaccess/{deviceId}`.
* Settings live in platform secure storage.

## Screen inventory

The app shell is a `StatefulShellRoute.indexedStack` with a bottom `NavigationBar`, ordered **About · Home · Clients · Groups · Config**. Each tab keeps its state. It is defined in `lib/router/app_router.dart`.

* `/about`, `AboutScreen`:
  - The app logo, name and version (via `package_info_plus`).
  - Info cards: controller version (LAN `/api/info` or the cloud org's version), route, site, mode, and an Error log tile.
  - Notes on AP timing, and a disclaimer that the app isn't affiliated with TP-Link.
* `/about/errors`, `ErrorLogScreen`: recorded errors, newest first, with expandable details and per-entry Copy. **Copy report** copies app, platform and controller versions, mode and route, plus all entries. A Clear button empties the log. Home's error view and the toggle-failure snackbar link here ("Details").
* `/home`, `HomeScreen`, the initial tab. It has two sections, **Internet access** (`InternetSection`, a card per MAC group) and **Wi-Fi networks**:
  - **Internet card:** a switch where on means internet allowed. When internet is off, the card is shown in the error container color with "Internet off". It also shows device and online counts and member names.
  - **Warnings on the card:** devices with no known IP, devices that have never connected, devices without a fixed IP, and devices with a random (locally administered) MAC, which can change and slip out of the group. Address drift while blocked shows an "Update block" button.
  - **Switching off** asks for confirmation, and the first time it explains what will be created on the router. Switching on doesn't ask.
  - With no MAC groups, the section shows a "Choose devices" empty state.
  - The app bar reads "Home", with "Site: X · via local network" or "via Omada cloud" below it.
  - An outlined card per SSID with a Switch, inside a `Scrollbar`, with pull to refresh.
  - Turning an SSID off asks for confirmation, with an extra warning when on the LAN.
  - While a change is pending, the card shows a spinner. The confirmation notes that the APs take a few minutes to apply the change.
  - Redirects to `/config` until the settings are configured.
* `/clients`, `ClientsScreen`. A device in a blocked group shows a "No internet" badge, and its blocked group chips show `public_off` in error colors:
  - Known clients, online first. Offline clients are hidden unless "Show offline" is on. There's a search box for name, IP or MAC.
  - Each card has a checkbox and shows name, IP ("reserved" when it has a DHCP reservation), SSID or network, and MAC, with a "random MAC" marker (tap for how to turn the private address off) when `isRandomMac` is true. Group detail entries and the add-to-MAC-group confirmation note random MACs too. Membership chips show each IP or MAC group the client is in: tap a chip to open the group, or its ✕ to remove the client (after confirmation).
  - With clients selected, **Add to group** opens a picker of existing MAC and IP groups, plus "New MAC group…" and "New IP group…", followed by a confirmation. IP groups skip clients without a known IP and warn about clients without a reservation.
* `/groups`, `GroupsScreen`: MAC groups and IP groups in two sections. Built-in groups (`IPGroup_Any`, which is 0.0.0.0/0 and exists so ACL rules can say "any address") are hidden here and in the Clients chips, but stay in `groupListProvider` for future ACL use. **New group** sends you to Clients to pick members.
* `/groups/:type/:id`, `GroupDetailScreen`: the group's entries, matched to client aliases, each with a remove button. There's also a Delete group button and an **Add clients** shortcut to the Clients tab.
* `/config`, `SetupScreen`:
  - The app bar reads "Config", with "Controller connection" below it.
  - Mode selector (Auto / Cloud / LAN).
  - Cloud card: region, client ID and secret, then Connect, which lists the organizations to pick from.
  - LAN card: URL, Omada ID (auto-detected), client ID and secret, then Test, which also pins the certificate.
  - Site picker, then Save, which goes to `/home`.

## Omada API rules (do not regress)

* Toggle with `PATCH .../sites/{siteId}/wireless-network/ssids/{ssidId}/enable` and body `{"ssidEnable": bool}`. Don't use `update-basic-config`/`broadcast`: hiding an SSID does not disable it.
* Send a write **once**; never retry it automatically. Confirm by reading the SSID back.
* Only GETs are retried on rate limiting (`-7132`/429). Requests are serialized at least 150 ms apart.
* Treat every non-zero `errorCode` as an error, whatever the HTTP status.
* A gateway ACL is changed with a full `PUT` that sends only the body fields: never a partial update, and never `id` or `index`. The create response has no ID, so find the rule again by its description tag.
* Omada rejects empty IP and MAC groups (-1001): delete the group instead, or use the placeholder for shadow groups.

## References

* **Omada API reference** (endpoints, bodies, enums, recipes, how to query the controller): [`docs/omada-api-reference.md`](../docs/omada-api-reference.md)
* Omada API research notes and sources: [`docs/omada-open-api.md`](../docs/omada-open-api.md)
* Probe CLI: `dart run tool/omada_probe.dart --help`; read-only queries with `--get <path>`
* Spec lookup: `dart run tool/omada_spec.dart search|describe <pattern>`
* Feature plans: [`.spec/features/`](features/)
* Google Play publishing: [`google-play-plan.md`](google-play-plan.md). Privacy policy: [`docs/privacy-policy.md`](../docs/privacy-policy.md)

## Testing

- Unit and widget tests (`flutter test`) run against `test/helpers/fake_omada.dart`. It is an in-memory Omada controller behind a fake Dio `HttpClientAdapter` and covers the LAN and cloud paths. Override `omadaConnectorProvider`, `keyValueStoreProvider` and `toggleConfirmDelaysProvider`, using `fakeOverrides()` in `test/helpers/test_settings.dart`.
- Widget tests set `GoogleFonts.config.allowRuntimeFetching = false`.
- The integration test (`integration_test/app_test.dart`) checks that the app boots. It needs an emulator or device: `flutter test integration_test/`.
- Before toggling a real SSID, check the controller with the probe CLI.

## UI design

- Design system: Material 3 (`useMaterial3: true`)
- Theme file: [`lib/core/app_theme.dart`](../lib/core/app_theme.dart), which defines `lightTheme()` and `darkTheme()`
- Font: Inter, via `google_fonts`
- Seed color: `Color(0xFF2563EB)` (blue)
- Dark mode: follows the system setting
- App icon: generated by `tool/generate_icons.dart`. It's a stop sign with a Wi-Fi symbol: a red octagon (red-600) with a thin white inner ring and white Wi-Fi arcs, on a blue-900 to navy gradient. The octagon spans 78% of the full-bleed icon and 55% of the adaptive canvas, so its corners stay inside the 0.306 safe circle. The monochrome layer is the octagon silhouette with the ring and Wi-Fi cut out. Android uses an adaptive icon with a separate background layer, a foreground sized to the safe zone with `adaptive_icon_foreground_inset: 0`, and a monochrome layer. iOS and legacy Android use the full-bleed `app_icon.png`.
- Release install: `tool/build_release_apk.ps1` (also the `build-release-apk` skill) copies the APK to `G:\My Drive\Misc`.
