# Feature 002: Internet access groups

> Draft from the API research of 2026-11-28. The API details are in [`docs/omada-api-reference.md`](../../docs/omada-api-reference.md) (group profiles, gateway MAC filtering, ACLs, recipes).

## Intent

Turn internet access on and off for groups of devices (for example "Alex Devices", "Sam Devices", "TVs") without turning off a whole Wi-Fi network. Local traffic, such as casting or printing, keeps working.

## Approach

> **Superseded (2026-11-28):** `GET S/capacity` reports `macFilter: false` on the TL-R605 v1, so gateway MAC filtering isn't available. The current design, MAC groups enforced through a shadow IP group plus a gateway ACL, is in [`002-internet-access-groups-plan.md`](002-internet-access-groups-plan.md). The original idea is kept below for reference.

### Original idea: MAC groups + gateway MAC filtering

- Each access group is an Omada **MAC group** (group profile type 2). A MAC group identifies the device itself, so it keeps working when the device changes VLAN or DHCP lease, and it needs no DHCP reservations.
- MAC groups **can't** be the source of a gateway ACL. They can be referenced by **gateway MAC filtering** on the TL-R605.
- One-time setup:
  - **Site:** `PATCH /mac-filter` with `{enable: true, filterMode: 1 (deny), direction: lanToWan}`.
  - **Group off:** a deny entry exists, `POST /mac-filters` with `{type: 1, macGroupIds: [id]}`.
  - **Group on:** no entry exists, so `DELETE /mac-filters/{id}`.
- **Fallback:** IP groups + gateway ACLs. The ACL is `PUT` with `status` flipped, and every device needs a reserved IP. Use this if the TL-R605 firmware rejects MAC filtering (-33628), or if MAC filtering turns out to block too much.

## Scope

In scope:
- An "Internet" tab listing the access groups, each with a switch. Switch on means internet allowed, which means no deny entry for the group.
- Turning a group off or on by creating or deleting its deny entry. Each change is sent once and read back.
- Managing a group's devices:
  - pick from the client list: online clients from `GET /clients`, plus offline ones from `GET /insight/clients`;
  - `PATCH` the MAC group with its full `macAddressList`.
- Creating and deleting an access group, i.e. its MAC group.
- Turning on site MAC filtering (deny, LAN→WAN) the first time it's needed, after a clear confirmation.

Out of scope for v1:
- Schedules. MAC filters have no time range; schedules would need the ACL fallback with `timeRangeId`.
- SSID MAC filters, which take devices off that Wi-Fi network entirely.
- Allow-list mode.

## Acceptance

- The app lists the access groups and shows whether each one has internet.
- Switching a group off blocks internet for all its devices within the measured apply time, on both `Default` and `Kids LAN`. LAN access keeps working.
- Devices can be added to or removed from a group from the client list, using their aliases. No reservation is needed.
- No write is retried automatically, and every write is confirmed by reading it back.

## Steps (rough)

1. **Write test, with your OK.** Use one MAC group containing a single test device:
   - turn on MAC filtering (deny, LAN→WAN);
   - create the deny entry and measure how long until internet is blocked, including whether a connection that is already running gets cut, and confirm the LAN still works;
   - delete the entry and measure recovery;
   - check whether an empty deny list with filtering left on has any side effects;
   - decide between the two toggle styles: create/delete an entry, or `PATCH` its `macGroupIds`.
2. Add API, model and fake support: `OmadaClient`, `OmadaGroup` (IP and MAC), `MacFilterEntry`, plus `FakeOmada` routes.
3. Build the UI: the group list with switches, group detail with a device picker, and the one-time setup prompt.

## Open questions

- **Private Wi-Fi addresses:** most phones use a stable private MAC per network, which works. Rotating modes (some iOS and Android settings) break MAC matching. Switch rotation off for the home SSIDs on the kids' devices.
- A device in two groups is blocked if either group is off. Is that acceptable?
- Naming: the deny entry's `name` equals the group name, which links the two without storing anything in the app.
- Does the account-level cloud credential (6.4) allow these writes? Check with the probe once the controller is on 6.4.
