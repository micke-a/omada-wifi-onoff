# Omada Open API — research notes

Research done on 2026-11-26 for turning SSIDs on and off on a TP-Link Omada OC200 hardware controller, both remotely through the TP-Link cloud and on the LAN. Items marked ✅ were checked against a live endpoint or the published spec. Items marked ⚠️ come from documentation or community reports and have not been tried on real hardware yet.

**Verified on the user's OC200 (controller 6.3.0.112, firmware 1.42.30) on 2026-11-26, LAN, read-only:** `/api/info` ✅, client-credentials token ✅, sites ✅, the v2 SSID list ✅ (it includes `ssidEnable`), and SSID detail ✅. The OC200 serves on **port 443** (`https://<ip>`), not 8043. `PATCH .../ssids/{id}/enable` ✅ was tested with off and then on for a family SSID. Both returned `errorCode 0`, read back correctly, and the APs followed.

## TL;DR

| | LAN (organization level) | Cloud (account level) |
|---|---|---|
| Controller version | Any with Open API (5.13+). Tested by the community on 6.2 and 6.3 | **v6.4.0+ only** (hardware pre-release from 2026-11-13). Cloud Access must be on |
| Credential | Created on the controller: Global View → Settings → Platform Integration → Open API → Add New Credential (Mode **Client**, Role **Administrator**) | **Account-level** credential created in the Omada Cloud Portal ⚠️ (the docs don't say which menu) |
| Token | `POST {lan}/openapi/authorize/token?grant_type=client_credentials` with body `{omadacId, client_id, client_secret}` | `POST {region}/authorize/account/token?type=get_tokens` with body `{client_id, client_secret}` ✅ (endpoint live; a bad credential returns `-52602`) |
| Discover the controller | `GET {lan}/api/info` (internal, no auth) ✅ returns `controllerVer`, `omadacId`, or the Omada ID shown on the credential's View page | `GET {region}/v1/organizations?page=1&pageSize=100` returns `deviceId`, `omadacId`, `serverHost`, `online`, `orgVersion` |
| Resource prefix | `{lan}/openapi` | `{serverHost}/v1/cloudaccess/{deviceId}/openapi` |
| TLS | Self-signed certificate. The app pins its fingerprint the first time it connects (trust on first use) | Public CA |

Every resource call sends `Authorization: AccessToken=<accessToken>`. API keys (6.4+) would use `Bearer AK-…` instead, but this app doesn't use them.

Calling the cloud host directly with an on-prem controller's omadacId (`{region}/openapi/v1/{omadacId}/...`) fails with **`-7131 Controller ID not exist`**. That form only works for Cloud-Based Controllers. The plan in the original spec (`https://tplinkcloud.com/openapi/...` against an OC200) therefore doesn't work.

## Regions

| Region | Northbound API host |
|---|---|
| Europe | `https://euw1-omada-northbound.tplinkcloud.com` |
| US | `https://use1-omada-northbound.tplinkcloud.com` |
| Singapore / APAC | `https://aps1-omada-northbound.tplinkcloud.com` |

After you get a token, always use the `serverHost` that the organization listing returns.

## SSID endpoints

| Purpose | Request |
|---|---|
| Sites | `GET /v1/{omadacId}/sites?page=1&pageSize=100` |
| SSIDs (paged, 6.3+; includes `ssidEnable`) ✅ | `GET /v2/{omadacId}/sites/{siteId}/wireless-network/ssids?page=1&pageSize=100` |
| SSIDs (grouped by WLAN, older) | `GET /v1/{omadacId}/sites/{siteId}/wireless-network/ssids?type=1` |
| SSID detail (includes `ssidEnable` **and the Wi-Fi passphrase in plaintext**, so avoid it and never log it) | `GET /v1/{omadacId}/sites/{siteId}/wireless-network/ssids/{ssidId}` |
| **Turn an SSID on or off** | `PATCH /v1/{omadacId}/sites/{siteId}/wireless-network/ssids/{ssidId}/enable` with body `{"ssidEnable": false}` |

Details on the enable switch:
- It is a site-wide SSID switch, added around controller 6.3 ⚠️. Its operationId is `updateSsidEnableStatusBySite_1`.
- It needs the "Site Settings Manager Modify" or "Network Config Page Modify" privilege.
- The response is `{"errorCode":0,"msg":"..."}`.

### Approaches that look right but aren't

- **`update-basic-config`** (`PATCH .../ssids/{id}/basic-config`, or the legacy `.../wlans/{wlanId}/ssids/{id}/update-basic-config`) has **no** enable field.
  - Setting `broadcast:false` there only *hides* the SSID; devices that know it can still join.
  - It also needs the full SSID body (name, band, security, pskSetting…).
- `PUT`/`PATCH .../ssids/{ssidId}` returns HTTP 405.
- WLAN schedules and per-AP SSID overrides work, but they are indirect and less reliable.

## Errors

Business errors usually come back as HTTP 200 with a non-zero `errorCode`. Some come back as HTTP 401 instead.

| Code | Meaning |
|---|---|
| -1005 | Operation forbidden (role too low) |
| -1200 | Cloud relay can't reach the controller (Cloud Access off, or controller below 6.4) |
| -7131 | Controller ID not on this server |
| -7132 / HTTP 429 | Rate limited (10 requests/s) |
| -33000 | Site does not exist |
| -44106 | Bad client ID or secret |
| -44112 / -44113 | Access token expired / invalid |
| -44121 | No permission for the organization |
| -52600…-52606 | Account credential errors (-52602 = expired or doesn't exist) |

## Token lifetimes

- Access token: 7200 s.
- Refresh token: 14 days. In cloud mode a refresh token can be used only once.

The app doesn't use refresh tokens. It holds the client secret, so when a token expires (or the controller returns `-44112`/`-44113`) it simply requests a new one.

## Operational notes

- **Re-provisioning:** every SSID change is pushed to all APs, and Wi-Fi drops briefly. On the user's OC200 (EAP772 and EAP725-Wall) the controller state changed at once, while the access points took about 1 minute to start broadcasting again after "on", and 2–4 minutes to stop after "off" (measured with Windows Wi-Fi scans, which are cached). The app sends each write **once**, never retries it, and then reads the SSID back after about 5 s and 20 s to confirm.
- **Losing your own connection:** if you turn off the SSID your phone is using while connected over the LAN, the phone loses the controller. You can only turn it back on through the cloud, i.e. on controller 6.4+.
- **Flutter web:** CORS blocks browser calls to the cloud host. Mobile and desktop apps are not affected.
- **Securing the secret:** TP-Link recommends against putting client secrets in client apps. Here, each user enters their own credential and it is stored in Keychain/Keystore through `flutter_secure_storage`.

## Clients, IP groups and ACLs (per-device internet access)

Researched on 2026-11-28 from the public spec and the Organization Level Access Guide, then checked read-only on the user's OC200. The endpoints, request bodies and enums are in **[`omada-api-reference.md`](omada-api-reference.md)** (sections 4 and 5).

Findings:
- **Gateway ACLs** on the TL-R605 are the only kind that can match LAN→WAN (internet) traffic. Switch and EAP ACLs can't tell internet traffic from LAN traffic.
- **No ACL kind accepts a MAC group as its source**, so per-device rules need **IP groups** plus **fixed IPs** (DHCP reservations).
- A gateway ACL can only be turned on or off with a full `PUT` of the rule. The batch and custom ACL endpoints are Omada Pro only.
- **MAC groups**, researched the same day, are the preferred route:
  - They're referenced by **gateway MAC filtering** (`/mac-filter` for the site setting, with `filterMode` and `direction`, and `/mac-filters` for the allow and deny entries).
  - MAC filtering can be restricted to LAN→WAN, so devices are blocked from the internet by MAC, whatever their VLAN or IP.
  - Entries have no status flag: a group is off while a deny entry references it.
  - A MAC group can also back an **SSID MAC filter**, which keeps the devices off that Wi-Fi network entirely.
  - ✅R MAC filtering is currently off, with empty lists. Whether the TL-R605 firmware supports it (-33628) is only known on the first write.

### Caveats for the per-device internet plan
- **Private / random MACs:** phones use a per-network private MAC, which is normally stable, but some Android and iOS modes rotate it. A rotated MAC gets a new DHCP lease, escapes the reservation, and so escapes the IP group. For kids' devices, turn off rotating private addresses for the home SSID.
- **Established connections:** whether an enabled drop rule cuts *existing* connections (an ongoing stream, for example) or only new ones depends on `stateMode`/`states` and the gateway's connection tracking. Still to verify.
- **Apply time:** the gateway gets re-provisioned on each change. This is expected to take seconds, unlike the minutes APs take for SSID changes. Still to verify.
- **IPv6:** ✅ IPv6 is off on both LAN networks (`Default` and `Kids LAN`), so IPv4 rules cover all traffic. If IPv6 is ever turned on, each rule needs an IPv6 twin.
- **Overlap with the Kids LAN:** `sourceType: 0` (network) with the `Kids LAN` network ID would block a whole VLAN with no IP groups at all. That's a coarser option already available.

### Alternatives considered
- **Client block/unblock** (`POST /clients/{mac}/block`): one call per device with no setup. But it kicks the device off the network entirely, LAN included, and is enforced at the APs for wireless clients. It's useful as a "hard off", but it isn't "internet off".
- **Turning SSIDs off** (the current app): all or nothing per network.
- **Network-wide ACL** for `Kids LAN`: one rule, no fixed IPs, but you can't control devices individually.

## Probe CLI

More recipes, including `--get` and the offline spec lookup `tool/omada_spec.dart`, are in [`omada-api-reference.md`](omada-api-reference.md#1-how-to-make-calls).

```sh
# LAN, read-only
# settings come from .env (see .env.example)
dart run tool/omada_probe.dart --mode lan
# any read-only endpoint, printed as JSON
dart run tool/omada_probe.dart --get "/v1/{omadacId}/sites/{siteId}/clients"
# toggle a test SSID
... --toggle "Guest" --state off
# cloud (6.4+)
dart run tool/omada_probe.dart --mode cloud --region eu
```

## Sources

- Official docs: https://omada-northbound-docs.tplinkcloud.com (machine-readable index at `/llms.txt`)
  - Account Level Access Guide: https://omada-northbound-docs.tplinkcloud.com/api/markdowns/account-level-access-guide/content.md
  - Organization Level Access Guide: https://omada-northbound-docs.tplinkcloud.com/api/markdowns/organization-level-access-guide/content.md
- Swagger spec: https://use1-omada-northbound.tplinkcloud.com/v3/api-docs/00%20All (clients, `profiles/groups` and `acls/*` operations; see the operationIds `getGridActiveClients`, `getGridAllClients`, `getGroupProfiles`, `createGroupProfile`, `modifyGroupProfile`, `getOsgAclList`, `createOsgAcl`, `modifyOsgAcl`, `modifyAclIndex` and `modifyClientIpSetting`)
- ACL protocol codes (ALL = 256): Organization Level Access Guide §7.5.1
- FAQ, "How to Access and Use Open API in Omada Controller": https://support.omadanetworks.com/us/document/139218/
- 6.3 AP Groups article (documents the SSID enable switch): https://support.omadanetworks.com/us/document/127532/
- Open-source code using `/enable`: https://github.com/realtydev/omada-mcp (tested on OC200 with controller 6.3.0.45)
- Hardware controller reached via Cloud Access only answers at its own address before 6.4: https://github.com/mariomsamy/omada-mcp/pull/14
- Go SDK generated from the spec: https://github.com/Tohaker/omada-go-sdk
- OC200 firmware 1.42.25 (controller 6.3.0.111) release notes: https://static.tp-link.com/upload/firmware/2026/202610/20261016/Release%20Note%20OC200(UN)_v1_1.42.25%20Build%2020261013.pdf
- 6.4.0 hardware pre-release thread: https://community.tp-link.com/en/business/forum/topic/245226
