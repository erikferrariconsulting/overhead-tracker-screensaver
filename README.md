# AirAbove macOS App and Screensaver

AirAbove is free to use. It shows nearby aircraft on a MapKit map with flight cards, routes, aircraft photos, and session statistics. No account, subscription, AirAbove API token, or Cloudflare Access credential is required.

## Data and privacy

The app and screensaver download aircraft positions directly from [ADSB.lol](https://www.adsb.lol/docs/open-data/api/) with [adsb.fi](https://adsb.fi) as a failure fallback, and look up routes directly with [adsbdb](https://www.adsbdb.com/). Neither uses the AirAbove flight proxy. The active source is shown on the map. adsb.fi is restricted to personal, non-commercial use. ADSB.lol aircraft data is attributed under [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Airport and airline reference data comes from bundled Swift packages; aircraft photos use Planespotters.net standard thumbnails first, with exact-aircraft Wikimedia Commons matches as fallback. Photographer credits link to the original photo. Generic aircraft-type pictures are not used. Planespotters thumbnails stay in memory for up to an hour; confirmed misses retry after 15 minutes. Maps and location search use Apple's services.

Providers receive your IP address and the information needed for each request: the selected map coordinates/radius, callsign, or aircraft artwork search. AirAbove does not send these requests through its own server or log coordinates and raw flight responses in its normal fetching path. Live positions are cached in memory; artwork is cached locally. Provider coverage, availability, and access policies can change. Free to use does not change this repository's source licensing.

The default live refresh is 15 seconds, configurable from 15 to 60 seconds. Faster saved settings migrate to the supported range. A shared service coalesces requests across windows/displays in each process and limits location changes to the same request budget. Separate app and screensaver processes have independent budgets. There is no background daemon. Position fetching stops when the app is inactive or the screensaver stops, and on sleep.

Rate limits respect Retry-After and use backoff. Feed freshness follows the provider response time. Each aircraft position expires independently after 60 seconds, so an old position cannot expire fresh traffic or suppress its route lookups. Missing routes or artwork do not block the live map. A successful empty response means no nearby aircraft; a failed response is displayed as unavailable.

## Requirements

- A Mac with Apple silicon running macOS 14.0 or newer. macOS 27 is the current build/test host.
- Xcode 27 with the macOS 27 SDK to build.
- Internet access for live data and maps.

The deployment target remains macOS 14. SDK 27 does not make macOS 27 the minimum OS. Releases contain arm64 code only. Intel Macs are not supported. Runtime compatibility on older macOS versions still needs release testing.

## Build and verify

```bash
./scripts/check.sh
```

This verifies that the selected SDK is 27.x, runs the core tests, and builds the app plus its embedded screensaver in Release for Apple silicon, and rejects any shipped Mach-O binary that is not arm64-only. Artifacts are under `build/sdk27/Build/Products/Release/`. Local checks disable signing and do not produce a public distribution artifact.

Workspace hygiene is checked before building. Run `./scripts/check-workspace.sh`
for that check alone. Build output belongs in the ignored root `build/` directory
(including `build/releases/` for local archives/exports), or outside the checkout
using `AIRABOVE_DERIVED_DATA`. `.DS_Store`, DerivedData, Swift package output and
root `debug_runner` binaries must stay out of Git. Existing local artifacts are
left in place; the check never deletes them. The tracked `debug_runner.swift` is
source, not a generated binary, and is retained along with fixtures and build inputs.

Run `python3 scripts/check-project.py` to check Xcode target structure alone.
The full check runs this first, then verifies the packaged frameworks have no
headers and the app executable does not directly link ScreenSaver.framework.
Shared UI sources compile only in AirAboveUI, which owns their package dependencies.
Both independently runnable hosts embed their own core/UI frameworks and resources.
Those nested framework copies are intentional: installing the saver copies it out
of the app. Shipped app/saver bundle IDs stay stable to preserve installation and
preference identity; package revisions remain exact and strict concurrency stays enabled.
The [target and packaging validation report](docs/target-validation-2026-11-29.md)
records the guarded invariants and isolated regression checks.

By default the script selects `/Applications/Xcode.app/Contents/Developer`, even if the system's xcode-select points to CommandLineTools. Override the toolchain or build directory when needed:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
AIRABOVE_DERIVED_DATA=/tmp/airabove-sdk27 ./scripts/check.sh
```

For a single debug app build:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild build -project AirAbove.xcodeproj -scheme AirAboveApp \
  -configuration Debug -derivedDataPath build/sdk27 CODE_SIGNING_ALLOWED=NO
```

Use the `AirAboveApp` scheme for the companion app, `AirAbove` for the screensaver, and `AirAboveCore` for core tests. Build settings use `SDKROOT = macosx`; the verification script checks the actual resolved SDK rather than hard-coding a framework path.

`Core/` owns models, validated preferences, location requests, network clients, and disk caches. `SharedUI/` builds the single `AirAboveUI.framework` used by both hosts, including shared resources and reference data. `Screensaver/` contains only the native screensaver host; `App/` contains the companion window and installer. Package requirements use exact revisions and all targets enable strict concurrency checking.

After building, run the optional native smoke check in a logged-in graphical session:

```bash
./scripts/smoke-saver.sh build/sdk27/Build/Products/Release
```

It loads the standalone saver with isolated test preferences, renders previews and settings into the products directory’s `Smoke/` folder, checks native sheet closure/recreation, and exercises stop/restart. It does not replace testing in Apple's installed ScreenSaver host.

Set `AIRABOVE_SMOKE_RADIUS_NM=1` to check the minimum-range preview. Sample aircraft
have map coordinates and stay inside the selected range. The [presentation validation
report](docs/presentation-validation-2026-11-29.md) records the preview and projection
regressions, aircraft classification checks and native before/after results.


## Install and configure

For a signed release, open AirAbove, select Settings, choose your location/range, and use the Install tab to install the embedded `AirAbove.saver` through macOS System Settings. Alternatively open the built `AirAbove.saver` directly. The installer stages a fresh copy in its own Downloads subdirectory, preserves quarantine/signing metadata, and never deletes an existing download. Public releases require Developer ID signing and notarization.

The app and screensaver keep settings in their respective host preference domains. The companion app supports GPS and custom coordinates. The screen saver uses a fixed location chosen in Screen Saver Options; search for a place or enter coordinates and press OK. Old GPS-mode saver preferences show a location-required message and blank options fields until you choose a location. Cancel preserves those preferences, and no default Sydney feed is started. Existing custom saver locations are retained. Do not assume app settings are shared across sandbox containers. Once configured, Preview uses clearly labelled sample aircraft and the running saver fetches live positions.

Existing private tester token files are no longer read and are left untouched. Older proxy-dependent builds require replacement; the backend retirement is recorded in [the retirement notes](docs/cloudflare-retirement.md). This client change does not modify infrastructure.

## Release status

The direct-data transition and [29 November audit fixes](docs/audit-fixes-2026-11-29.md) are implemented for code review. See the [transition plan](docs/superpowers/plans/2026-09-17-free-direct-data-transition.md) and [release checklist](docs/free-release-checklist.md) for validation and remaining distribution checks. Historical backend changes are recorded separately in [the retirement notes](docs/cloudflare-retirement.md).

The [installed-host validation report](docs/installed-host-validation-2026-11-29.md) records the settings persistence fix, local signing evidence and remaining runtime checks. See the [changelog](CHANGELOG.md) for the current unreleased changes. The earlier notarized universal build predates the Apple silicon-only policy. The [fixed-location validation report](docs/fixed-location-validation-2026-11-29.md) records the newer local arm64 notarized candidate and installed controls; it has not been published as a release.

The [provider validation report](docs/provider-validation-2026-11-29.md) records airline cancellation checks and the HTTP cache-age fix, including rejection of expired responses when the provider's Date header is missing or malformed.

The [location and settings validation report](docs/location-validation-2026-11-29.md) covers the companion app's coalesced GPS requests, invalid-result rejection and timeout cleanup. The saver deliberately uses a fixed location because its Apple-provided sandboxed host cannot inherit the app's GPS permission.

Airline badges prefer bundled artwork for Qantas, Jetstar, Air New Zealand, Singapore Airlines and Scoot, with the existing AirlineLogos package as fallback. Source and licence metadata are recorded in [Resources](Resources/README.md). Logos retain their original colours and proportions on a light badge.

## Local caches

Downloaded Commons artwork uses a 100 MB disk budget with expiry and least-recently-used eviction. Photo memory caching uses NSCache with a 64 MB cost budget and 256-entry count limit. Disk-loaded photos use the same memory cache. Artwork file I/O and serialization run on a dedicated actor; original image bytes are stored without main-thread PNG encoding. Known legacy artwork cache folders are removed on first use. All photo transfers disable HTTP caching, so Planespotters images are held only while displayed and Commons persistence stays within the disk budget; bundled airline logos are not written to disk.

Successful route lookups persist in a separate 2 MB disk cache, keyed by callsign and UTC date and expiring at the next UTC midnight. Confirmed route misses remain memory-only for five minutes; transport errors are not persisted. Both settings layouts show artwork disk usage and offer Clear downloaded images. Cache envelopes store raw bytes with small expiry headers, and typed artwork metadata uses binary storage. Older JSON cache entries migrate automatically without extending their expiry. Confirmed Commons misses retry after 15 minutes; temporary failures remain retryable. Images currently visible may remain until the card changes. Clearing cancels this process's pending artwork requests, removes legacy shared HTTP-cache responses, and preserves preferences, bundled assets and routes.

Caches remain process-local in memory. Disk locations follow each host's cache directory; cross-process sharing and coordinated eviction are not guaranteed. Live aircraft positions retain their 15-second reuse and 60-second expiry rules. The disk-cache actor exposes hit/miss counters for diagnostics.

The [cache validation report](docs/cache-validation-2026-11-29.md) records route persistence, photo miss caching and legacy migration recovery. A valid legacy entry survives an expired or corrupt binary counterpart without extending its expiry or counting its destination twice against the cache budget.

Airport weather appears beside the session summary. It selects the nearest reporting airport within 150 km from up to 16 nearby airport identifiers, using NOAA Aviation Weather Center METAR observations. Temperature is Celsius, wind is knots, and visibility is kilometres. Requests refresh every ten minutes; reports older than 90 minutes are marked stale and reports older than three hours are excluded. The card identifies the station and local observation time.

Airline cards supplement bundled names and flight codes with adsbdb online airline lookups. Verified local corrections take precedence. Successful identities are cached for seven days, with an offline fallback retained for up to 30 days; failed requests keep the existing display. Lookups are paced and coalesced across cards. Airline logos remain bundled separately.
