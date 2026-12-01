See @.spec/constitution.md

## Omada API

@docs/omada-api-reference.md

- For any question about the Omada controller, or any change to `lib/services/omada/`, use the reference above. Don't rediscover the API.
- **Questions about the user's live network** (clients, IP/MAC groups, ACLs, MAC filters, SSIDs, devices): run `dart run tool/omada_probe.dart --get "<path>"`. It reads credentials from `.env` and is read-only. Pass query parameters with `--query key=value`, never with `&` in the path. In Git Bash, prefix it with `MSYS_NO_PATHCONV=1`.
- **An endpoint the reference doesn't list:** look it up offline with `dart run tool/omada_spec.dart search <regex>` or `describe <operationId>`. Then confirm it on the controller with `--get`, and add it to the reference with its status marker.
- **Writes to the real controller** need the user's explicit OK first (reference §6).
- Background and the reasoning behind design decisions: `docs/omada-open-api.md`.
