# Feature 002: Internet access for MAC groups (plan)

> Design from 2026-11-28. API details are in [`docs/omada-api-reference.md`](../../docs/omada-api-reference.md). This plan replaces the "gateway MAC filtering" approach in the setup draft. Status: **built (v1), 2026-11-28; testing on the real router is pending (done manually by the user).** One change from the design below: address drift while blocked shows an **"Update block"** button instead of re-syncing automatically, so every router write comes from a tap. Switching internet off and changing membership still re-sync.

## Finding that shapes the design

`GET S/capacity` on the user's site returns `macFilter: false` and `firewall: true`. The TL-R605 v1 (firmware 1.3.2) **can't do gateway MAC filtering**, but it does support gateway ACLs. ACLs can't use MAC groups as their source; they need IP groups.

## Approach: the MAC group is what you manage, an IP group is what the router enforces

You only ever manage **MAC groups**. For each MAC group with internet control, the app keeps two objects on the controller, so any phone running the app sees the same state:

| Object | Content | How it's linked |
|---|---|---|
| A **shadow IP group** named `<group> · internet` | The current IPs of the group's devices, as /32 entries: the reserved IP if there is one, otherwise the current IP | It's the gateway ACL's `sourceIds` |
| A **gateway ACL** | LAN→WAN, drop, all protocols, destination `IPGroup_Any` | `description` = `Wi-Fi Switch internet block [mac:<macGroupId>]` |

- **Internet off:** `status: true` on the ACL. **Internet on:** `status: false`. Each toggle is a full `PUT` of the ACL, sent once and read back.
- **State** is worked out from the controller on every refresh:
  - `blocked(group)` means an ACL exists whose tag carries the group's ID and whose status is true;
  - `controlled(group)` means that ACL exists at all.
- **Before switching internet off,** the app re-syncs the shadow IP group from the group's members, so devices that changed IP are included. Then it enables the ACL. That's two writes, in that order.
- **While a group is off,** each refresh re-syncs the shadow group if its IPs have drifted, for example when a device moved VLAN and got a new IP, and shows "Updated addresses for Alex devices". This is the one automatic write, and it only happens while a group is off.
- **Empty groups:** IP groups can't be empty, so a shadow group with no known IPs holds the placeholder `0.0.0.0/32`, which matches nothing.
- **Fixed IPs:** when a device without a DHCP reservation joins a controlled group, the app offers to reserve its current IP (`update-ipSetting`), ticked by default. A reservation keeps the IP stable within its VLAN.
- **Setting up internet control** happens on the first switch-off, after one explanation dialog: create the shadow IP group, then create the ACL disabled, then enable it.
- **Removing internet control:** a menu action deletes the ACL, then the shadow group.
- **Deleting a MAC group** that has internet control deletes its ACL and shadow group first. The confirmation says the devices get internet back.
- Shadow IP groups are hidden from the Groups list and from client chips. They're identified by being the `sourceIds` of a tagged ACL, not by their name.

### Known limitation: the VLAN window
A device that moves to another VLAN while its group is off gets a new IP there. It has internet until the next re-sync, which happens when the app is opened or refreshed. Ways to close that window, to discuss:
1. Keep kids' devices on one SSID or VLAN. An SSID MAC filter on the main SSID could even enforce this.
2. Accept it: the app re-syncs whenever it's opened.
3. A future gateway that supports MAC filtering (`capacity.macFilter: true`) removes the problem. The app could use MAC filtering there and the ACL path otherwise.

## UX

**Home** becomes two sections:
1. **Internet access:** one card per MAC group.
   - Each card shows the group name, a "3 devices · 2 online" line, the members' names, and a switch where on means internet allowed.
   - **When off:** the card is tinted with the error container color and shows a `public_off` icon with the text "Internet off".
   - **While applying:** a spinner replaces the switch, with "Applying on the router…".
   - **Warnings on the card,** each tappable: "1 device has no fixed IP" (tap to reserve it), and "1 device has no known IP" (not covered).
   - **With no MAC groups yet:** an empty state, "Group devices to control their internet", with a "Choose devices" button that opens Clients.
2. **Wi-Fi networks:** the existing SSID switches, unchanged.

**Turning internet off** shows a confirmation that names the devices ("Alex iPad, Alex laptop and 1 more lose internet. Your local network, printing and casting keep working."). Turning it **on** needs no confirmation, as with SSIDs. A snackbar follows each change.

**Clients:**
- A blocked group's chip shows a `public_off` icon in error colors.
- A client in any blocked group shows a "No internet" badge, with the reason on tap ("Alex devices is off").
- Adding devices to a blocked group warns that they lose internet right away.

**Groups:**
- MAC group tiles show the internet state (a `public` or `public_off` icon).
- The detail screen has a header card with the internet switch and status, the shadow group's IPs under "What the router blocks", and a "Remove internet control" menu item.

## Implementation steps
1. **Write test with a device you pick (not this PC, which needs internet for the session):**
   - create a shadow IP group and a disabled ACL;
   - enable it, and you check on the device that internet stops and LAN still works;
   - time how long it takes to apply, and check whether open connections (for example a video already playing) are cut;
   - disable it and time the recovery;
   - delete both.
2. **Models and API:** `GatewayAcl` covering every field the full `PUT` needs, plus `listGatewayAcls`, `createGatewayAcl`, `updateGatewayAcl`, `deleteAcl`, `getSiteCapacity` and `reserveClientIp`.
3. **Providers:**
   - `internetControlProvider` builds `{macGroupId → InternetRule(acl, shadowGroup, blocked, drift)}` from the ACLs and groups;
   - `InternetController.setAllowed(group, bool)`, `sync(group)` and `remove(group)` run with pending state, one write per step, and a read-back after each.
4. **Fake and tests:** the `FakeOmada` ACL routes. Tests cover the toggle order (sync, then enable), the auto re-sync only while blocked, the placeholder entry, delete cascades, and a capacity of `firewall: false` hiding the feature.
5. **UI:** the Home section, the Clients badge and chip, the Groups header card, the confirmation copy, and the empty state.
6. **Docs:** the constitution's data model and screens, and reference §5 recipes.

## Open questions for the user
- Do you accept the VLAN window, or should kids' devices be kept on one SSID?
- Should the app re-sync automatically while a group is off? This plan proposes yes, with a snackbar.
- Should Home show Internet access first? This plan proposes yes, since it's the day-to-day control.
- Which device should the write test use?
