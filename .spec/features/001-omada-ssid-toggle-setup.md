# Feature 001 — Omada SSID toggle

## Intent

Make it easy to turn individual Wi-Fi networks on an Omada OC200 on and off from a phone. It should work away from home through the Omada cloud, so Wi-Fi that was switched off can be switched back on without being on the LAN.

## Scope

In scope:
- Connecting to the cloud (account-level credential, controller 6.4+) and to the LAN (controller credential, self-signed TLS with a pinned certificate)
- Auto route selection: LAN first, then cloud
- Listing a site's SSIDs with their enable state, and toggling them with read-back confirmation
- `tool/omada_probe.dart` for checking the API against real hardware

Out of scope:
- Flutter web, which CORS blocks
- Authorization Code or API key modes
- Per-AP overrides, schedules, home-screen widgets and shortcuts

## Acceptance

- On a fresh install the app shows setup. After a successful test, picking a site, and saving, it shows the SSID list.
- Turning an SSID off asks for confirmation. The app sends exactly one PATCH to `/enable` and confirms the new state by reading it back.
- Away from home on mobile data, with cloud configured and the controller on 6.4+, an SSID can be turned back on.

## Steps (rough)

1. Bootstrap from `../flutter-template`
2. Omada API layer and probe CLI
3. Settings, route selection, providers
4. Setup and home screens
5. Tests and docs

## Open questions

- Where exactly in the Cloud Portal the account-level credential is created. This is not documented, so check it once on 6.4.
- Whether `/api/info` reports `omadacId` on the user's OC200 build. If it doesn't, the Omada ID is entered by hand.
