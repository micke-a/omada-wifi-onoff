# Omada Open API reference (for this project)

A working reference for every Omada endpoint this project uses or has researched. Use it to answer questions and run calls **without rediscovering the API**. The background and the reasoning behind decisions are in [`omada-open-api.md`](omada-open-api.md).

Status markers:
- ✅R: verified read-only on the user's controller.
- ✅W: a write verified on the user's controller.
- 📄: taken from the official spec only and not yet tried.

Verified against an OC200 running controller 6.3.0.112, on the LAN, between 2026-11-26 and 2026-11-28.

## 1. How to make calls

### Query the user's controller (read-only)
The probe reads its credentials from `.env`, which is gitignored and holds `OMADA_URL`, `OMADA_CLIENT_ID` and `OMADA_CLIENT_SECRET`. It gets a token, picks the first site, and prints the `result` of each `--get` as redacted JSON on stdout.
```powershell
dart run tool/omada_probe.dart --get "/v1/{omadacId}/sites/{siteId}/clients"
```
- `{omadacId}` and `{siteId}` are filled in automatically. `--get` can be repeated, and `--site <name|id>` picks a different site.
- The path must start with `/v1/`, `/v2/` or `/v3/`. A leading `/openapi` is accepted.
- **Git Bash** rewrites arguments that start with `/`, so prefix the command with `MSYS_NO_PATHCONV=1`, or drop the leading slash (`v1/...`). PowerShell needs neither.
- Paging is added automatically (`page=1`, `pageSize=1000`), and endpoints that aren't paged ignore it. Pass other query parameters with `--query key=value`, which can be repeated. **Don't put `&` in the path**: on Windows `dart` is a `.bat` wrapper, and cmd treats `&` as a command separator.
- **Only GETs.** Some reads are POSTs, for example the v2 client list. Those, and all writes, need code or an explicit one-off script, and writes need the user's OK (section 6).
- Output can contain client names, MACs and IPs. Don't copy it into committed files.

### Find any other endpoint (offline)
```powershell
dart run tool/omada_spec.dart search "acls/osg"
```
```powershell
dart run tool/omada_spec.dart describe createOsgAcl
```
- `search` matches a regex against path, summary and operationId. `describe` takes an operationId or a path regex, and prints the parameters, request body, response schema and documented error codes.
- The tool caches TP-Link's public spec (1868 paths) in `.dart_tool/`. Add `--refresh` to download it again.
- The spec describes the **newest** controller. Confirm an endpoint on the user's controller with `--get` before building on it.

### In app code
`lib/services/omada/` has no Flutter imports. `OmadaConnector.lan()` or `.cloud()` gives an `OmadaConnection`, whose `.api` is an `OmadaApi`. That has typed calls (`listSites`, `listSsids`, `setSsidEnabled`, `listClients` (v2 `scope: 0`), `listDhcpReservations`, `listGroups`, `createGroup`, `updateGroup`, `deleteGroup`), and `api.http.get/post/patch/send()` for anything else. Pass full URLs of the form `'${api.target.apiBase}/v1/${api.target.omadacId}/sites/$siteId/...'`. Test new calls by adding routes to `test/helpers/fake_omada.dart`.

## 2. Connecting

| | LAN (organization-level credential) | Cloud (account-level credential, controller **6.4+**) |
|---|---|---|
| Controller info, no auth | `GET {lan}/api/info` returns `controllerVer`, `omadacId` ✅R | `GET {region}/v1/organizations?page=1&pageSize=100` (after the token) returns `deviceId`, `omadacId`, `serverHost`, `orgVersion`, `online` 📄 |
| Token | `POST {lan}/openapi/authorize/token?grant_type=client_credentials` with body `{omadacId, client_id, client_secret}` ✅R | `POST {region}/authorize/account/token?type=get_tokens` with body `{client_id, client_secret}` (endpoint is live) |
| `apiBase` | `{lan}/openapi`. The OC200 is on **port 443**, not 8043 | `{serverHost}/v1/cloudaccess/{deviceId}/openapi` |

- Regions: `https://{euw1|use1|aps1}-omada-northbound.tplinkcloud.com`.
- Header: `Authorization: AccessToken=<accessToken>`. Tokens last 7200 s. Request a new one on -44112/-44113 rather than refreshing.
- The LAN certificate is self-signed. The app pins its SHA-256 the first time it connects.
- Every path below is relative to `apiBase`, and **S** stands for `/v1/{omadacId}/sites/{siteId}`.

## 3. Rules for every call
- The response envelope is `{errorCode, msg, result}`. Treat **any non-zero `errorCode` as an error**, even with HTTP 200; some auth errors come as 401.
- Lists are paged. Send `?page=1&pageSize=N` (up to 1000); the response has `result.totalRows` and `result.data[]`. Some lists (group profiles, time ranges) return a plain array in `result`.
- The rate limit is 10 requests/s, and the controller returns -7132 or HTTP 429 above it. Space requests at least 150 ms apart, and retry **only GETs**.
- **Writes are sent once and never retried automatically.** Confirm each one by reading it back, because every write re-provisions devices.
- Updates that use `PUT`, and `PATCH` on group profiles, need the **full object**. Read it, change it, send the whole thing back.
- Never log Wi-Fi passphrases. SSID detail returns `securityKey` in plaintext, and `redactBody()` masks it.

## 4. Endpoint catalog

### Sites and devices
| Call | Status | Notes |
|---|---|---|
| `GET /v1/{omadacId}/sites?page=1&pageSize=100` | ✅R | `siteId`, `name`. The user's only site has `siteId` `Default` |
| `GET S/devices?page=1&pageSize=100` | ✅R | `type` is `gateway`, `switch` or `ap`; also `model`, `mac`, `name` |
| `GET S/lan-networks?page=1&pageSize=100` | ✅R | `id`, `name`, `vlan`, `purpose`, `lanNetworkIpv6Config.enable` |

### SSIDs (Wi-Fi on/off, which the app uses today)
| Call | Status | Notes |
|---|---|---|
| `GET /v2/{omadacId}/sites/{siteId}/wireless-network/ssids?page=1&pageSize=100` | ✅R | `ssidId`/`id`, `name`, `ssidEnable`, `band`, `broadcast`, `guest` |
| `GET S/wireless-network/ssids?type=1` | 📄 | Older layout grouped by WLAN; the app falls back to it on 404/405/-1600 |
| `GET S/wireless-network/ssids/{ssidId}` | ✅R | Detail. **Contains the PSK** |
| `PATCH S/wireless-network/ssids/{ssidId}/enable` with body `{"ssidEnable": bool}` | ✅W | The real on/off switch. Controller state changes at once; the APs follow in about 1–4 min |
| ~~`update-basic-config` `broadcast:false`~~ | | Only hides the SSID. Don't use it |

### Clients
| Call | Status | Notes |
|---|---|---|
| `GET S/clients?page=1&pageSize=1000` | ✅R | Online clients only. Fields below |
| `POST /v2/{omadacId}/sites/{siteId}/clients` with body `{page, pageSize, scope, searchKey?, filters?}` | ✅R (POST read) | `scope`: 0 all, 1 online (default), 2 offline, 3 blocked. `filters` accepts `wireless`, `ssid[]`, `network[]`, `deviceType[]` and more |
| `GET S/insight/clients?page=1&pageSize=1000` | ✅R | Known clients, offline included: `mac`, `name`, `block`, `lastSeen`, `wireless` |
| `GET S/clients/{mac}` | 📄 | Detail for one client |
| `PATCH S/clients/{mac}/name` | 📄 | Rename (sets the alias) |
| `POST S/clients/{mac}/block`, `/unblock` | 📄 | Removes the client from the whole network, not only from the internet. -41002 not found, -41003 limit reached |
| `POST S/clients/{mac}/disconnect`, `/reconnect` | 📄 | |
| `PATCH /v1/{omadacId}/network/sites/{siteId}/cmd/clients/{mac}/update-ipSetting` with body `{useFixedAddr, netId, ip}` | 📄 | Fixed IP, which is a DHCP reservation |

Client fields:
- **Identity:** `mac`, `name` (the alias, set on every client here), `hostName`, `vendor`, `deviceType`, `deviceCategory`, `ip`.
- **Connection:** `wireless`, `ssid`, `connectType` (0 wireless guest, 1 wireless, 2 wired), `connectDevType` (`ap`/`switch`/`gateway`), `apName`, `vid`, `networkName`.
- **State:** `active`, `blocked`, `lastSeen` (ms), `uptime` (s), `trafficDown`/`trafficUp` (bytes).
- MACs are written `AA-BB-CC-DD-EE-FF`.

### DHCP reservations (fixed IPs)
| Call | Status | Notes |
|---|---|---|
| `GET S/setting/service/dhcp?page=1&pageSize=1000` | ✅R | `mac`, `ip`, `netId`, `netName`, `clientName`, `status`. 32 exist on the user's site |
| `POST S/setting/service/dhcp` | 📄 | Create |
| `PATCH S/setting/service/dhcp/{mac}`, `DELETE ...` | 📄 | Modify, delete |
| `GET S/networks/server-for-reservation` | 📄 | Networks that support reservations, and their DHCP servers |

### Group profiles (IP, MAC and other groups)
| Call | Status | Notes |
|---|---|---|
| `GET S/profiles/groups` | ✅R | All groups. `result` is a plain array of `{groupId, name, type, count, buildIn, ipList[], macAddressList[], ...}` |
| `GET S/profiles/groups/{groupType}` | ✅R | Groups of one type |
| `POST S/profiles/groups` with body `{name, type: 0, ipList: [{ip, mask: 32, description?}]}` | ✅W | Returns `result.id`, which matches the listed `groupId`. -33702 duplicate name; -33706/-33708/-33724 limits reached |
| `PATCH S/profiles/groups/{groupType}/{groupId}` | ✅W | Needs `name` and `type` plus the **whole** `ipList`; adding and removing entries both verified. An empty list is rejected with **-1001** "The ipList of group should not be empty", so delete the group instead. -33729 means the built-in group can't be edited |
| `DELETE S/profiles/groups/{groupType}/{groupId}` | ✅W | |

- Group types: 0 IP, 1 IP-Port, 2 MAC, 3 IPv6, 4 IPv6-Port, 5 Country, 7 Domain.
- Built-in groups on the user's site: `IPGroup_Any` (0.0.0.0/0, meaning "anything"), `IPv6Group_Any` and `DomainGroup_Any`.

**MAC groups (type 2):**
| Call | Status | Notes |
|---|---|---|
| `GET S/profiles/groups/2` | ✅R | Each item is `{groupId, name, type: 2, count, macAddressList: [{ruleId, name, macAddress}]}` |
| `POST S/profiles/groups` with body `{name, type: 2, macAddressList: [{name, macAddress: "AA-BB-CC-DD-EE-FF"}]}` | ✅W | Returns `result.id`. -33707 means "this MAC list already exists" (the same set of MACs is already a group) |
| `PATCH S/profiles/groups/2/{groupId}` with body `{name, type: 2, macAddressList: [...]}` | ✅W | Send the **whole** list. Entries **without `ruleId`** work for both adding and removing. An empty list is rejected with **-1001** "Param [macAddressList] should not be empty". -33749 means duplicate MACs |
| `DELETE S/profiles/groups/2/{groupId}` | ✅W | Deleting an unused group works. Whether it fails while a MAC filter or SSID uses the group is still to verify |

- Client MACs from `GET S/clients` already use the `AA-BB-CC-DD-EE-FF` format, so they can go straight into `macAddress`. Use the client's alias for `name`.
- A MAC group **follows the device across VLANs and DHCP changes**, unlike an IP group. It can't be used as an ACL source. Its consumers are **gateway MAC filtering** and **SSID MAC filters**, listed below, plus SSID multicast settings, which aren't relevant here.

### Gateway MAC filtering (internet on/off by MAC)
Enforced on the TL-R605, for clients whose traffic the gateway routes. ✅R Both `Default` and `Kids LAN` have the gateway as their interface and DHCP server, so the gateway sees the real client MACs. A layer-3 switch routing a VLAN would hide them.

| Call | Status | Notes |
|---|---|---|
| `GET S/mac-filter` | ✅R | **Not supported on the user's TL-R605 v1** (`GET S/capacity` returns `macFilter: false`). The general setting. Returns `{enable: false}` (off; the user has never set it up) |
| `PATCH S/mac-filter` with body `{enable, filterMode, direction}` | 📄 | `filterMode`: 0 allow, 1 deny. The mode applies to the whole site. `direction`: `{lanToWan: true, lanToLan: false, wanInIds: [], vpnInIds: []}` limits the filter to internet traffic. -33628 means the gateway firmware doesn't support MAC filtering (the TL-R605 runs 1.3.2 Build 20251030, so unknown until the first write) |
| `GET S/mac-filters/deny` | ✅R (empty) | The `deny` list. Paged; items are `{id, name, filterMode, type, macAddresses[{macAddress, name}], macGroupIds[]}` |
| `GET S/mac-filters/allow` | ✅R (empty) | The `allow` list, same item shape |
| `POST S/mac-filters` with body `{name, filterMode: 1, type: 1, macGroupIds: ["<MAC group id>"]}` | 📄 | `type` 1 refers to MAC groups; `type` 0 lists `macAddresses` inline. -33629 MAC limit reached, -33777 duplicate name |
| `PATCH S/mac-filters/{filterId}` | 📄 | Full body, as for create |
| `DELETE S/mac-filters/{filterId}` | 📄 | |

**Entries have no on/off status.** A group is blocked while a deny entry references it. To toggle a group, either create and delete its entry, or keep one entry per group and `PATCH` its `macGroupIds`, which is likely invalid once the list is empty (to verify).

### SSID MAC filter (Wi-Fi association by MAC)
| Call | Status | Notes |
|---|---|---|
| SSID detail `GET S/wireless-network/ssids/{ssidId}`, field `macFilter` | ✅R | `{macFilterEnable: false}` on the user's SSIDs |
| `PATCH S/wireless-network/ssids/{ssidId}/mac-filter` with body `{macFilterEnable, policy, macFilterId}` | 📄 | `policy`: 0 deny list, 1 allow list. `macFilterId` is **one** MAC group ID. Re-provisions the APs, which takes minutes, like SSID on/off |

This keeps listed devices off that Wi-Fi network entirely (no LAN access either), and only for wireless devices.

### ACLs
| Call | Status | Notes |
|---|---|---|
| `GET S/acls/osg-acls?page=1&pageSize=1000` | ✅R (empty) | **Gateway** ACLs, enforced on the TL-R605. The only kind that can target LAN→WAN, i.e. internet traffic |
| `POST S/acls/osg-acls` | 📄 | Create (body below) |
| `PUT S/acls/osg-acls/{aclId}` | 📄 | Modify, with the **full** body. This is also how a rule is enabled or disabled |
| `GET/POST S/acls/osw-acls`, `PUT .../{aclId}` | ✅R (empty) | Switch ACLs, enforced at switch ports and VLANs. Extra fields: `bindingType`, `etherType` |
| `GET/POST S/acls/eap-acls`, `PUT .../{aclId}` | ✅R (empty) | AP ACLs, for wireless traffic only. No direction field |
| `DELETE S/acls/{aclId}` | 📄 | Works for any kind |
| `POST S/acls/modifyIndex` with body `{type: "gateway"\|"switch"\|"eap", indexes: {aclId: index}}` | 📄 | Order matters: the first matching rule wins |
| `GET S/acls/osg-config-mode` | ✅R | `{mode: 0}`, meaning profiles. Mode 1 (custom) is Pro only |
| `osg-custom-acls`, `gateway-acls/batch-edit`, `gateway-acls/batch-delete` | | **Omada Pro only** (-44119). Not available on the OC200 |

Gateway ACL body:
```json
{
  "description": "Block internet: TVs",
  "status": true,
  "policy": 0,
  "protocols": [256],
  "sourceType": 1, "sourceIds": ["<IP group groupId>"],
  "destinationType": 1, "destinationIds": ["<IPGroup_Any groupId>"],
  "direction": {"lanToWan": true, "lanToLan": false, "wanInIds": [], "vpnInIds": []},
  "stateMode": 0,
  "syslog": false,
  "timeRangeId": "<optional, from time-range-profiles>"
}
```
- `status`: true means the rule is active.
- `policy`: 0 drops, 1 allows.
- `protocols`: 256 means ALL. Others: 1 ICMP, 6 TCP, 17 UDP (Access Guide §7.5.1).
- `sourceType`: 0 network (a LAN network `id`), 1 IP Group, 2 IP-Port Group, 4 SSID, 6 IPv6 Group, 7 IPv6-Port Group, 8 Country, 9 Country Group. Add 11 to negate: 11 !Network, 12 !IP Group, 13 !IP-Port Group, 14 !IPv6 Group, 15 !IPv6-Port Group.
- `destinationType`: 0, 1, 2, 6 and 7 as for the source, plus 10 Domain Group and the negated forms 11–15.
- `stateMode`: 0 auto, 1 manual. Manual uses `states: {stateNew, established, related, invalid}`.
- **No ACL kind accepts a MAC group as its source.** ACL rules per device therefore need IP groups, which need fixed IPs (DHCP reservations). To block by MAC, use gateway MAC filtering (above) instead.

### Schedules
| Call | Status | Notes |
|---|---|---|
| `GET S/time-range-profiles` | ✅R | `profileId`, `name`, `dayMode`, `timeList`. One exists on the user's site |
| `POST S/time-range-profiles`, `PUT/DELETE S/time-range-profile/{profileId}` | 📄 | Note the singular `profile` in the path of the last two |

## 5. Recipes

**List clients, offline included, with their reserved IPs.** Call `POST /v2/.../clients` with `{"page":1,"pageSize":1000,"scope":0}`, or `GET S/insight/clients`. Then join on `mac` with `GET S/setting/service/dhcp`.

**Find which SSID or network a client is on.** Use `GET S/clients` and read the `ssid` field for wireless clients, or `networkName`/`vid` for wired ones.

**Add a device to an IP group:**
1. Make sure it has a reservation: if the device has no reservation, create one with `update-ipSetting`, setting `useFixedAddr: true` and using its current `ip` and `netId`.
2. `GET S/profiles/groups/0` and find the group.
3. Append `{ip, mask: 32, description: <client name>}` to `ipList`.
4. `PATCH S/profiles/groups/0/{groupId}` with `{name, type: 0, ipList}`.
5. Read the group back.

**Turn a group's internet on or off:**
1. `GET S/acls/osg-acls` and find the rule by `description` or `id`.
2. `PUT S/acls/osg-acls/{id}` with every field of the rule and `status` flipped. Send this once.
3. Read the rule back.

**Turn a MAC group's internet off or on (gateway MAC filtering):**
1. One-time setup: `PATCH S/mac-filter` with `{enable: true, filterMode: 1, direction: {lanToWan: true, lanToLan: false, wanInIds: [], vpnInIds: []}}`. While the deny list is empty, this blocks nothing.
2. Off: `POST S/mac-filters` with `{name: "<group name>", filterMode: 1, type: 1, macGroupIds: [groupId]}`.
3. On: `GET S/mac-filters/deny`, find the entry, then `DELETE S/mac-filters/{id}`.
4. Read the deny list back after each change. Send every write once.

**Add a device to a MAC group:**
1. Take `mac` and `name` from `GET S/clients`.
2. `GET S/profiles/groups/2` and find the group.
3. Append `{name, macAddress}` to `macAddressList`.
4. `PATCH S/profiles/groups/2/{groupId}` with `{name, type: 2, macAddressList}`.
5. Read the group back.

No DHCP reservation is needed.

**Create an access group (IP group variant):**
1. Create the IP group (`POST S/profiles/groups`) and note `result.id`.
2. Find the `groupId` of `IPGroup_Any`.
3. `POST S/acls/osg-acls` with the body above and `status: false`, so the group starts with internet allowed.

## 6. Safety
- Ask the user before any write to the real controller: an SSID toggle, a group or ACL change, a reservation, or a block. Name what will change and what it will disrupt.
- Turning off the SSID the phone is on, while connected over the LAN, loses the controller until the change is undone through the cloud.
- An enabled drop rule on `Kids LAN` (sourceType 0) or `IPGroup_Any` would cut internet for everyone on it.

## 7. The user's site
Non-secret facts that are useful for answers:
- **Hardware:** OC200 controller (6.3.0.112), TL-R605 gateway, SG3428 and TL-SG2008P switches, EAP772 and EAP725-Wall APs.
- **LAN networks:** `Default` (VLAN 1) and `Kids LAN` (VLAN 2). IPv6 is off on both.
- **Clients on 2026-11-28:** 27 online (20 wireless, 7 wired) and 54 known. 32 DHCP reservations.
- **Not created yet:** no custom IP or MAC groups, and no ACLs. Gateway MAC filtering is off with empty lists, and SSID MAC filters are off. One time-range profile exists.
- **Gateway:** TL-R605 v1.0 on firmware 1.3.2 Build 20251030. It is the interface and DHCP server for both LANs.
- `GET S/specification`, the site limits, returns `null` on 6.3.
- ✅R `GET S/capacity` lists what the gateway supports: `macFilter: false` (**no gateway MAC filtering** on the TL-R605 v1), `firewall: true` (gateway ACLs), `ipMacBinding: true`, `clientRateLimit: true`, `customAcl: false`, `urlCategory: false`. Check it before relying on a gateway feature.
- **Group writes verified on 2026-11-28:** an IP and a MAC group were each created with one online client, grown to two entries, shrunk back to one, refused when emptied (-1001) and deleted. This was done through `OmadaApi`, and both groups were removed afterwards.
- Credentials, the Omada ID and IP addresses live only in `.env`; never put them in the repo.
