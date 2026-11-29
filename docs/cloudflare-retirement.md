# Flight backend retirement, 2026-09-17

The direct-data app and screensaver have no Cloudflare runtime dependency.

Removed remotely:
- Worker `overhead-tracker-flight-api` (normal deletion, without force).
- Its flight and route KV caches.
- Access application `AirAbove private flight API`.
- Access policy `AirAbove approved test installations`.
- Service token `AirAbove Erik Mac private testing`.

Inventory found no other Workers or custom Worker domains, and no other local project references to the service. The Pages website has no functions or cache bindings and was left intact. Other DNS, hosting, downloads and account-level settings were untouched. Offline/old installations cannot be exhaustively inventoried; old proxy-dependent builds no longer work and require the direct-data build.

The separate backend repository at `/Users/erikferrari/dev/web/overhead-tracker-flight-api` retains source and pre-existing uncommitted changes. Active Wrangler configuration was moved to `docs/retired/wrangler.toml.example` with its token hash removed. `dev` and `deploy` now fail with a retirement message. Reinstating this backend would require deliberate resource provisioning and new credentials.
