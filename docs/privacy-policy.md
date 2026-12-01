# Privacy policy: Wi-Fi Switch for Omada

_Last updated: 28 November 2026_

This app turns Wi-Fi networks, and internet access for groups of devices, on and off on a TP-Link Omada network controller that **you** own or manage. The developer doesn't operate any server for the app and doesn't receive any of your data.

## What the app stores

The app stores the information you enter in its settings **only on your device**, encrypted with the platform's secure storage (Android Keystore or iOS Keychain):

- the controller address, Omada ID, site, and cloud region;
- your Omada Open API client ID and client secret;
- the fingerprint of your controller's TLS certificate;
- a log of the last 50 errors, so you can copy it into a message if you want to report a problem. Passphrases, tokens, IDs and network names are removed from the log; the names of your device groups can appear in it. It is never sent anywhere automatically, and you can clear it under About → Error log.

Android backup and device-to-device transfer are disabled for this data. Uninstalling the app deletes it on Android.

## What the app sends, and to whom

When you use the app, it talks directly to:

- **your own Omada controller** on your local network; or
- **TP-Link's Omada cloud** (`*.tplinkcloud.com`), if you set up cloud access. This relays commands to your controller.

These requests carry your client ID and secret, to obtain access tokens, and the commands you choose:

- listing sites, Wi-Fi networks, the devices known to your controller (their names, MAC and IP addresses), DHCP reservations, IP and MAC groups, and firewall rules;
- turning Wi-Fi networks on or off;
- creating, changing and deleting IP and MAC groups, and the firewall rules the app uses to switch a group's internet access.

The device list is only shown in the app and kept in memory while it runs; it isn't stored on your phone or sent anywhere else. All traffic uses HTTPS. TP-Link's handling of data that reaches its cloud is covered by TP-Link's own privacy policy.

## What the app does not do

- It doesn't collect analytics, crash reports, or usage data.
- It doesn't show ads or include advertising or tracking SDKs.
- It doesn't share data with the developer or any other third party.
- It doesn't access your location, contacts, camera, or files.

## Deleting your data

The app has no account and the developer holds no data about you, so there is nothing to request deletion of. To remove everything the app stored, clear its storage in Android settings or uninstall it. Groups and firewall rules the app created live on your own controller; remove them in the app (Groups → a group → Remove internet rule from router) or in the controller.

## Children

The app is a network-administration tool and isn't directed at children.

## Changes

If this policy changes, the updated version will be published at this address with a new date.

## Contact

Questions about this policy: mail.micke+omadaapp@gmail.com

---
Omada and TP-Link are trademarks of TP-Link. This app is not affiliated with or endorsed by TP-Link.
