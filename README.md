# Wi-Fi Switch for Omada

A Flutter app for Android and iOS that turns individual Wi-Fi networks (SSIDs) on and off on a TP-Link Omada controller such as the OC200. It reaches the controller on the **local network**, or through the **Omada cloud** so you can turn Wi-Fi back on when you're away from home.

## Requirements

| Mode | Controller | Credential |
|---|---|---|
| LAN | Open API available. 6.3+ is needed for the SSID on/off switch | Organization-level credential created on the controller (see below) |
| Cloud | **v6.4.0 or later**, with **Cloud Access** enabled | **Account-level** Open API credential from the Omada Cloud Portal |

Turning an SSID on or off makes the controller re-provision every access point, so Wi-Fi drops briefly. The controller changes at once, but the access points can take a few minutes to follow.

## 1. Create an Open API credential on the controller (LAN)

1. Open the controller web UI, for example `https://192.168.0.2` for an OC200.
2. Go to **Global View → Settings → Platform Integration → Open API**.
3. Click **Add New Credential** and set:
   - **Name**: for example `omada-wifi-app`
   - **Mode**: **Client** (client credentials)
   - **Role**: **Administrator**. Toggling needs write access; Viewer only allows reading.
   - **Site Privileges**: all sites, or the site(s) you want to control
   - **Validity Period**: permanent, or a date you're happy with
4. Save, and **copy the Client Secret straight away**. It's only shown once.
5. Click **View** on the new credential and note the:
   - **Client ID**
   - **Omada ID** (omadacId). Optional, because the probe and app detect it.
   - **Interface Access Address**, the controller URL. An OC200 uses port 443, for example `https://192.168.0.2`. Software controllers usually use `:8043`.

The computer or phone you use must be on the same LAN as the controller, or on a VPN that reaches it.

## 2. Configure the probe with `.env`

`tool/omada_probe.dart` is a command-line check that you can run before using the app. It reads its settings from command-line flags, then environment variables, then a `.env` file in the project root. `.env` is gitignored, so never commit it.

Copy the example file:

```powershell
Copy-Item .env.example .env
```

Then fill it in:

```ini
OMADA_URL=https://192.168.0.2          # Interface Access Address
OMADA_CLIENT_ID=<client id>
OMADA_CLIENT_SECRET=<client secret>
OMADA_OMADAC_ID=                         # optional; auto-detected when empty
```

## 3. Probe the controller

**Read-only.** This prints the controller version, checks that a token can be obtained, and lists the sites and every SSID with its on/off state:

```powershell
dart run tool/omada_probe.dart --mode lan
```

**Toggle test.** Use a guest or test SSID, never the network this machine is on:

```powershell
dart run tool/omada_probe.dart --mode lan --toggle "Guest" --state off
```
```powershell
dart run tool/omada_probe.dart --mode lan --toggle "Guest" --state on
```

**Cloud.** This only works once the controller is on 6.4+ and you use an account-level credential:

```powershell
dart run tool/omada_probe.dart --mode cloud --region eu
```

**Any read-only endpoint.** This prints the `result` as JSON:

```powershell
dart run tool/omada_probe.dart --get "/v1/{omadacId}/sites/{siteId}/clients"
```

To find an endpoint, look it up in the official spec offline with `dart run tool/omada_spec.dart search acl` and `... describe createOsgAcl`. The endpoints already researched are in [`docs/omada-api-reference.md`](docs/omada-api-reference.md).

Run `dart run tool/omada_probe.dart --help` to see every option.

## 4. Use the app

On first launch the app opens **Controller setup**:

1. Choose a mode:
   - **Auto**: uses the LAN when the controller answers, otherwise the cloud.
   - **Cloud**
   - **LAN**
2. **Local network**: enter the URL, Client ID and secret. Tap the search icon to detect the Omada ID, then **Test**. The first successful test pins the controller's self-signed TLS certificate.
3. **Omada cloud** (6.4+): choose the region, enter the account-level Client ID and secret, tap **Connect**, then pick your controller.
4. Pick the **site**, then tap **Save**.

The app stores credentials in the platform's secure storage (Keychain or Keystore). It doesn't use `.env`.

## Develop

```powershell
flutter pub get
```
```powershell
flutter test
```
```powershell
flutter run
```

### Install on your phone through Google Drive

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tooluild_release_apk.ps1
```

This builds the release APK and copies it to `G:\My Drive\Misc\omada-wifi-<version>.apk`. Pass `-Destination` to copy somewhere else, or `-Bundle` to build the Google Play `.aab`. Release signing uses `android/key.properties` (see `android/key.properties.example`). Without it, builds are debug-signed. For the full Play Store checklist, see [`.spec/google-play-plan.md`](.spec/google-play-plan.md). Open the file from the Drive app on the phone to install it. In Claude Code you can just ask it to build the release APK, which uses the `build-release-apk` skill.

### App icon

The logo comes from `tool/generate_icons.dart`, which writes `assets/icon/*.png` and `logo.svg`. To change it, edit the generator, then regenerate the platform icons:

```powershell
dart run tool/generate_icons.dart
```
```powershell
dart run flutter_launcher_icons
```

The adaptive foreground is pre-sized to Android's safe zone and uses `adaptive_icon_foreground_inset: 0`, so the icon fills the launcher shape.

Android builds need JDK 17 or 21. Gradle 8.14 doesn't run on JDK 25. Either point `JAVA_HOME` at JDK 21 or run `flutter config --jdk-dir <jdk21>`.

- **Stack and conventions:** [`.spec/constitution.md`](.spec/constitution.md)
- **API research:** [`docs/omada-open-api.md`](docs/omada-open-api.md)
