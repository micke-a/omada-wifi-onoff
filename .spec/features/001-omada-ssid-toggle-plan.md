# Plan 001 — Omada SSID toggle

Implementation plan for [`001-omada-ssid-toggle-setup.md`](001-omada-ssid-toggle-setup.md), grounded in [`../constitution.md`](../constitution.md). The research behind it is in [`docs/omada-open-api.md`](../../docs/omada-open-api.md).

## Context

The original spec assumed that `https://tplinkcloud.com/openapi/...` and `update-basic-config` would reach and toggle an OC200. Research showed two problems:
- The cloud relay for hardware controllers is the account-level `/v1/cloudaccess/{deviceId}` API, which needs controller 6.4+.
- The real on/off switch is `PATCH .../ssids/{id}/enable`.

The user is on 6.3. LAN mode works today, and cloud mode will work once the controller is on 6.4.

### Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Bootstrap | `flutter create --org me.mikael`, then copy files from the template | Package and bundle IDs come out right, and the template's theme, router, lints and spec are reused |
| Auth | Client credentials, re-requested on expiry | Works on 6.3 LAN and on 6.4 cloud. No single-use refresh-token bookkeeping |
| Toggle endpoint | `/enable` with `{ssidEnable}` | Real disable. Doesn't need the full SSID body |
| Write safety | One attempt, then read back after 5 s and 20 s | APs re-provision for about 30 s, and a duplicate write would cause a second outage |
| LAN TLS | Accept a self-signed cert for the configured host only, and pin its SHA-256 on first use | Self-signed controller cert, without blanket trust |
| Route | Auto: LAN if `/api/info` answers within 2 s, else cloud | Fast at home, still works away |
| Secrets | `flutter_secure_storage` | Keychain / Keystore |

## Steps (as executed)

1. **Bootstrap.** Ran `git init` and `flutter create`. Copied the theme, lints, `.gitignore`, `CLAUDE.md`, `.spec/` and the icon from the template. Removed the sample Item feature and dotenv. Added the `INTERNET` permission and the iOS `NSLocalNetworkUsageDescription`.
2. **API layer** (`lib/services/omada/`):
   - `omada_target.dart`: regions, Cloud and LAN targets.
   - `omada_http.dart`: envelope parsing, pacing, re-auth, GET-only rate-limit retries.
   - `omada_auth.dart`: LAN and cloud token providers.
   - `omada_transport.dart`: Dio factory and certificate pinning.
   - `omada_api.dart`: sites, SSIDs (v2 with v1 fallback, plus detail calls), enable, organizations, `/api/info`.
   - `omada_connection.dart`: connector.
3. **Probe CLI.** `tool/omada_probe.dart`.
4. **State.**
   - `models/app_settings.dart`, `repositories/settings_repository.dart`, `repositories/omada_repository.dart` (route selection).
   - `providers/providers.dart`: settings, connection, SSID list, toggle controller.
5. **UI.** `screens/setup_screen.dart`, `screens/home_screen.dart`, and the router redirect to `/setup`.
6. **Tests.**
   - `test/helpers/fake_omada.dart`, an in-memory controller.
   - API tests: envelope, targets, LAN and cloud flows, re-auth, rate limiting.
   - Provider tests: route selection, toggle confirmed / mismatch / error.
   - Widget tests for the home and setup screens.

## Critical files

- `lib/services/omada/*`, `lib/models/*`, `lib/repositories/*`, `lib/providers/providers.dart`, `lib/screens/*`, `lib/router/app_router.dart`, `lib/main.dart`
- `tool/omada_probe.dart`, `docs/omada-open-api.md`, `test/**`

## End-to-end verification gate

1. `flutter pub get` runs cleanly.
2. `flutter analyze` reports 0 issues.
3. `flutter test` passes.
4. `flutter build apk --debug` succeeds.
5. Probe against the real OC200 on the LAN, read-only first. Then toggle a test or guest SSID off and back on.
6. In the app on a device in LAN mode: setup, then the list, then toggle the test SSID.
7. Once the controller is on 6.4: probe with `--mode cloud`, then toggle an SSID from the app over mobile data.
