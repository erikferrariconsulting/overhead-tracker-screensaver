# AirAbove: free app, direct data, macOS 27 SDK

Status: client transition implemented locally on 2026-09-17. SDK 27 builds and 40 tests pass. Public distribution, installed-host validation, and backend retirement remain pending; infrastructure is unchanged.

## Implementation evidence

- `scripts/check.sh` passed with Xcode 27.0 (27A266a), macOS SDK 27.0, on macOS 27.0 (26A428).
- 40 core tests passed, including direct HTTP decoding, route lookup, coalescing, cancellation, backoff, Retry-After, geofencing, and expiry.
- Release app and embedded screensaver build for arm64 and x86_64. Mach-O build commands confirm SDK 27.0 and minimum OS 14.0 for both app architectures.
- Native app UI displayed live aircraft, direct routes, updated refresh settings, and attribution on macOS 27.
- The standalone `.saver` loaded and displayed live aircraft in a local AppKit harness; start/stop/restart behaved correctly. This does not replace testing inside Apple's installed screensaver host and sandbox.
- Private proxy/authentication consumers have been removed from Core, App, Screensaver, and Tests. Existing credential files and backend services remain untouched.
- Unsigned development artifacts are staged in `build/free-direct-sdk27/`. These are not public release artifacts.
- Remaining gates are tracked in `docs/free-release-checklist.md`.


## Decisions

- AirAbove is free to use. No account, payment, licence activation, tester token, or Cloudflare Access credential is required by the new client.
- Both app and screensaver fetch flight data directly from providers using one shared implementation.
- Build with the macOS 27 SDK. Retain the current macOS 14 deployment target unless testing establishes a concrete incompatibility. Free distribution does not imply an open-source licensing change.
- Keep the existing map, flight cards, settings, and installation flow for this transition. Software downloads and automatic updates are outside this change.

## Starting state and constraints (before implementation)

- `Screensaver/FlightFeedClient.swift` fetches the Worker's normalized `/v1/flights` response for the app.
- `Screensaver/AirAboveScreensaverView.swift` separately builds and executes a raw URL request and decodes `ProxyFlightResponse`. Updating FlightFeedClient alone will not migrate the screensaver. The separate path currently bypasses its authentication helper as well.
- `Core/RouteLookup.swift` tries the Worker first and already falls back to direct adsbdb calls. Its hydration controller already caches and coalesces requests.
- Artwork already downloads from Wikimedia Commons and caches locally. Airport data is loaded from a package; its remote fetch method is a no-op.
- Current settings default to an 8-second refresh. App and screensaver have separate settings and sandbox contexts. Do not assume shared files or a singleton coordinate separate processes.
- Existing uncommitted changes affect authentication, routes, README, and request tests. Preserve them and reconcile deliberately during implementation.
- At planning time, `/Applications/Xcode27RC.app` reported Xcode 27.0, build 27A266a, and includes `macosx27.0`. The default developer directory pointed to CommandLineTools, so ordinary xcodebuild commands failed. Implementation used the same Xcode build now at `/Applications/Xcode.app`. Use an explicit DEVELOPER_DIR for reproducible builds.
- The deployed Worker's full implementation has not been inspected. The older API spec and neighboring tracker server are references, not proof of deployed normalization behavior.

## 1. Establish the SDK baseline

Build all app, core, screensaver, and test targets under Xcode 27 before networking changes. Keep `SDKROOT = macosx`; select Xcode 27 explicitly and assert the resolved SDK is 27.x in release checks. Record the exact toolchain version in build documentation and CI, where available.

Resolve compiler errors, framework deprecations, package incompatibilities, and signing issues. Do not combine this with an unnecessary Swift language-mode migration. Verify the actual ScreenSaver host on macOS 27, including configuration sheets, MapKit, wake/sleep, preview, and installation. Retest on macOS 14 and retain Universal support if the existing product supports it.

Exit: baseline builds and core tests pass with SDK 27; actual host compatibility is established or documented as a release blocker.

## 2. Select the direct provider contract

Use adsb.lol as the initial candidate for live positions and existing adsbdb support for routes. Before locking the release, verify current endpoints, response fixtures, attribution obligations, and permitted public-client usage. Evaluate airplanes.live as an optional fallback only after its current access conditions are confirmed.

ADSB.lol documents public API access, but its API repository states rate limits are dynamic and describes possible future feeder-key requirements. Free access is therefore a dependency, not a lifetime guarantee. Do not embed a shared secret or promise unlimited data availability.

Start with one live-position provider. Do not race several providers on every refresh. If an approved fallback is necessary, use bounded failover and provider cooldowns; never use rotation to evade a provider's limits.

Exit: documented provider contract, sanitized representative fixtures, source attribution, and acceptable usage model.

## 3. Put fetching and normalization in Core

Introduce a shared flight-data service with injected transport, provider adapter, clock, and cache policy. Return existing `Flight` values plus freshness and source metadata so rendering stays stable.

Decode provider payloads locally. Preserve callsigns, registration, aircraft type, position, heading, altitude, speed, squawk, and category. Handle numeric altitude versus the `ground` sentinel, missing fields, invalid coordinates, stale positions, duplicates, and non-aircraft records. Compute distance from the current chosen location, enforce the selected radius, and reuse phase logic where valid. Establish expected results from fixtures and existing behavior before replacing proxy normalization.

Route both app and screensaver through this service, removing the screensaver's raw URLSession decoding path. Preserve cancellation and request sequencing so older responses cannot replace newer location results. Remove proxy models and request helpers only after their consumers are migrated.

Exit: both hosts produce equivalent flight presentation from the same fixtures, with no Worker dependency for positions.

## 4. Control traffic and failure behavior

Proposed starting policy, adjustable to provider requirements:

- Refresh every 15 seconds while actively displaying; clamp previously saved faster settings to the supported minimum.
- One in-flight position request per location/radius within a process; coalesce views and displays rather than starting independent pollers.
- Cancel or suspend work when the screensaver stops, the machine sleeps, or the app is not displaying live content. Resume with one refresh, without a burst.
- Respect Retry-After; use capped exponential backoff with jitter for transient errors. Treat authentication and invalid-request errors distinctly.
- Keep the last good result for at most 60 seconds with a visible last-updated/stale indication. After that, show unavailable state rather than pretending old positions are live. An empty successful result means no nearby flights, not an outage.
- Bound optional artwork and route requests separately. Account for app and screensaver running together and multiple processes behind one public IP. Start with conservative independent budgets; add interprocess coordination only if measured traffic requires it.

Use an in-memory live-position cache initially. Keep existing artwork disk caches with bounded retention. Avoid a background daemon, login item, or replacement proxy.

Exit: offline, timeout, rate-limit, sleep/wake, and multi-display tests show bounded traffic and honest freshness.

## 5. Remove private-access requirements and finish enrichment

Make `AdsbdbRouteLookupClient` the route source and retain focused hydration, in-flight deduplication, and bounded hit/miss caching. Keep provider failures separate from confirmed route misses. Missing routes or photos must never block aircraft display.

Remove Worker URLs, bearer-token loading, Access headers, and private-token setup instructions from the new release. Leave unrelated user credential files untouched. Add concise provider attribution and explain that direct requests disclose the user's IP and selected map area to those providers. Stop logging exact coordinates and raw payloads in normal release logging.

Update product copy to free access. Audit website or billing repositories separately before claiming payment flows were removed; none were identified in the files reviewed here. Keep the website as a static download/help page if one is needed.

Exit: a clean installation works without any AirAbove credentials, and network inspection shows no calls to AirAbove flight or route endpoints.

## 6. Validate, release, then retire infrastructure

Automated coverage: provider decoding and normalization; geofence and units; empty/malformed responses; HTTP failures and Retry-After; cancellation; stale expiry; cache/coalescing; missing enrichment; location changes during requests. Use deterministic fixtures rather than live services for routine tests.

Manual coverage: clean app launch, clean screensaver install, GPS denial/custom location, preview and full-screen host, multiple monitors, concurrent app and screensaver, long sessions, sleep/wake, network loss/recovery, macOS 14 and 27. Verify supported architectures and sandbox networking in the actual installed host.

Create a signed and notarized release. Audit the current installer, which strips extended attributes, and replace that workaround with a verified normal installation path before public release. Reconcile bundle naming in installer/build documentation. Test the downloaded artifact on a clean machine.

Publish the direct-data build to existing testers first, then publicly after acceptance. Preserve the private backend during the migration window for older installations. Inventory all consumers before retiring Worker routes, Access policies, service credentials, domains, or paid services; the neighboring tracker has other products that may depend on backend infrastructure. Do not shut down shared services as part of this repository change.

Rollback: retain a known-good signed artifact and backend configuration through the tester window. The public free build must remain recoverable without silently falling back to a private endpoint that users cannot access.

Exit: public release passes clean-install and runtime checks; backend retirement is separately scheduled after dependent clients are accounted for.

## Suggested implementation slices

1. Xcode 27 baseline and build documentation.
2. Provider adapter, local normalization, fixtures, and shared service.
3. App/screensaver integration, traffic policy, and freshness UI.
4. Direct routes, credential removal, attribution, and free onboarding documentation.
5. Host compatibility, signed distribution, tester release, and retirement inventory.

## Sources checked on 2026-09-17

- ADSB.lol public API: https://www.adsb.lol/docs/open-data/api/
- ADSB.lol rate-limit and future access notes: https://github.com/adsblol/api/blob/main/README.md
- adsbdb: https://www.adsbdb.com/
- Apple SDK and system requirements: https://developer.apple.com/xcode/system-requirements
- Xcode 27 release notes: https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes

Local Xcode version and SDK availability were verified directly. Provider selection and public rollout still require the contract checks above.
