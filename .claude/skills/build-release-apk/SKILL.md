---
name: build-release-apk
description: >
  Builds the Wi-Fi Switch for Omada Flutter app as a release APK and copies it to
  G:\My Drive\Misc, stamped with the current version (e.g. omada-wifi-1.0.0.apk),
  overwriting any existing file. Use this skill whenever the user wants to build a
  release APK, export the APK, ship the app, install it on their phone, or copy the
  build to Google Drive / G Drive / Misc folder.
---

# Build Release APK

## What this skill does

`tool/build_release_apk.ps1` does everything in one go:

1. Reads the version from `pubspec.yaml`, without the `+build` suffix.
2. Selects a JDK 17 or 21 for Gradle. Gradle 8.14 fails on the machine's default JDK 25, so the script picks one from SDKMAN or Android Studio's JBR, for this build only.
3. Runs `flutter build apk --release`.
4. Copies `build\app\outputs\flutter-apk\app-release.apk` to `G:\My Drive\Misc\omada-wifi-<version>.apk` with `-Force`.

This project has no flavors and no `--dart-define` config. All controller settings are entered in the app.

## Steps

### 1. Build and copy

Run it as a single-line PowerShell call. The build takes a few minutes, so use a long timeout of about 10 minutes.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tool\build_release_apk.ps1
```

Optional parameters:
- `-Bundle` builds the Google Play app bundle (`.aab`) instead, copied as `omada-wifi-<version>-b<build>.aab`. It needs the release key in `android\key.properties`, and the script stops if that file is missing. Use it when the user wants a Play Store or Play Console upload.
- `-Destination "<folder>"` copies somewhere other than `G:\My Drive\Misc`.
- `-SkipBuild` re-copies the last built APK.

If the script fails, stop and report the error output to the user:
- **Build error:** show the flutter error.
- **"Destination folder not found":** Google Drive for desktop isn't running, or isn't mounted as `G:`.

### 2. Confirm

Report to the user:
- the version number;
- the full destination path;
- the file size in MB, which the script prints.

On the phone, open the APK from the Google Drive app and allow "Install unknown apps" for Drive if Android asks. Signing comes from `android\key.properties` (the release key). Without it, the APK is signed with this PC's debug key and the script prints a warning. Android only installs an update over an app signed with the same key.
