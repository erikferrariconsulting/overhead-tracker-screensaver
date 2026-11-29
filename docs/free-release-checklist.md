# Free direct-data release checklist

## Implemented

- Shared direct ADSB.lol normalization, request coalescing, per-process provider budget, cancellation, Retry-After, and capped backoff.
- Both app and screensaver use the same service; selected radius is respected.
- Direct adsbdb routes with bounded route cache, cancellable paced lookups and provider cooldown. Visible cards resolve before prefetch; loading, temporary failure and confirmed missing routes are distinct. No Worker or private credentials in runtime paths.
- Visible source, update time, stale indication, and position expiry. Empty results and failures are distinct.
- 15-second default and minimum refresh; lifecycle suspension and cancellation.
- macOS 27 SDK verification script, SDK-relative Cocoa framework reference, macOS 14 deployment target retained.
- Normal installer metadata preserved; existing downloads never deleted.

- Planespotters exact-aircraft thumbnails with visible linked photographer credits; exact-aircraft Commons fallback only. Generic photos removed.
- Responsive flight cards, 720 × 560 app minimum, and scaled cards for small screensaver previews.

## Verified locally on 2026-09-17

- `scripts/check.sh`: 66 tests passed; Release build succeeded for arm64 and x86_64.
- Xcode 27.0 build 27A266a, SDK 27.0; binary minimum OS remains 14.0.
- App UI on macOS 27 displayed live aircraft and direct routes, with source attribution and 15-second refresh controls.
- Standalone screensaver loaded and displayed live data in an AppKit harness, then stopped and restarted successfully. The installed Apple screensaver host was not replaced or tested.
- Live Planespotters thumbnails and linked credits verified in the native app. Layout tests cover laptop, minimum app size, large displays, and small previews.
- No private Worker endpoint or authentication helper remains in runtime/test sources.
- `git diff --check` passed. Build warnings are limited to skipped AppIntents metadata extraction for targets without AppIntents.

## Before public distribution

- Test macOS 14 runtime on Apple silicon. A successful build does not establish runtime compatibility. Intel support and its test gate have been dropped.
- Verify installed macOS ScreenSaver host: options sheet, preview, full screen, multiple displays, settings persistence, long sessions, sleep/wake, concurrent companion app, and network loss/recovery.
- Verify clean download/install with Developer ID signing, hardened runtime, notarization, and Gatekeeper. The unsigned local verification build is not a release artifact.
- Confirm current provider access and attribution terms at release time. ADSB.lol currently documents public access, dynamic limits, and possible future feeder-key requirements. Do not advertise unlimited or guaranteed availability.
- Confirm Planespotters API distribution terms before public release. The API documentation page blocked automated access; standard thumbnails, photographer credit, original-photo links, and memory-only caching are implemented.
- Review existing artwork attribution and package licences for distribution.
- Audit the website/payment repositories separately. No website or billing changes were made here.
- Give existing testers the new signed build before ending access to the old private one.
- The private Cloudflare flight backend was retired on 2026-09-17. Older proxy-dependent builds must be replaced; see `cloudflare-retirement.md`.

## Provider references checked 2026-09-17

- https://www.adsb.lol/docs/open-data/api/
- https://github.com/adsblol/api/blob/main/README.md
- https://www.adsb.lol/privacy-license/
- https://www.adsbdb.com/

A direct `/v2/point/{lat}/{lon}/{radius}` request returned HTTP 200 without credentials during development. adsb.fi is the secondary position provider, using its public v3 radius endpoint only after primary failure. Each provider has separate cooldowns and Retry-After handling. Empty primary results do not trigger fallback. adsb.fi requires personal, non-commercial use and linked attribution; free distribution alone does not establish permitted use. Review https://github.com/adsbfi/opendata before distribution.

## Licensing and privacy preparation, 17 September 2026

- Added required-reason API manifests to app, screensaver and shared framework; verified their presence in built products, including the embedded screensaver.
- Added offline Privacy and Licences & credits sheets in Settings, preserving full MIT text and airport-data attribution.
- Commons fallback now rejects unsupported licence metadata; previous photo validation cache keys are bypassed.
- Licensing audit: docs/licensing-audit.md. Provider permission drafts: docs/provider-permission-requests.md. Nothing sent.
- Privacy API declarations are complete for identified calls, but collection declarations and final policy contact/hosting remain pending provider retention answers. See docs/privacy-audit.md. Do not claim Data Not Collected.
- Installer retained. App Store acceptance remains uncertain; no distribution split was made.
- Signing, App Store Connect and runtime matrix checks remain deferred.

## Planespotters follow-up

- API terms read successfully in a normal browser; free applications are explicitly covered subject to their conditions.
- Thumbnail links and a visible screensaver QR link implemented. Images retained only by displaying tiles, not the shared photo cache.
- Added support for the documented CDN hostname while preserving returned URLs.
- 66 tests and universal build pass; generated QR round-trip preserves the exact photo URL. On-device scanning in the installed screensaver remains part of deferred host validation.
- Replace the placeholder User-Agent contact URL: airabove.com currently resolves to a domain-for-sale page.

## Contact and website follow-up

The developer identified erikferrari.com as the owned website. Its existing site configuration uses support@erikferrari.com, now used in provider User-Agent strings and in-app privacy information. No delivery test/email was sent. The invalid airabove.com contact has been removed from runtime requests.

AirAbove overview, support, privacy and credits pages have been prepared in /Users/erikferrari/dev/web/erikferrari-website at /apps/airabove and its /support, /privacy and /credits subpaths. These are not claimed live until website deployment is verified. Provider requests use the email contact, so they do not depend on deploying those pages. Earlier contact-email requests above are superseded by this existing site contact. Collection disclosures remain pending provider evidence.

## Website publication verified, 17 September 2026

The developer reported deployment. Normal-browser verification confirmed the AirAbove overview, support, privacy and credits pages load at https://www.erikferrari.com/apps/airabove and its /support, /privacy and /credits subpaths. Support displays support@erikferrari.com; privacy matches current direct-provider and local-cache behaviour; credits include MIT and airport attribution. Canonical URLs use erikferrari.com without www.

This supersedes earlier notes that the pages were unpublished. Command-line HTTP requests returned 403, while normal browser navigation worked. No email delivery was tested. Provider collection declarations remain pending; publishing the policy does not settle them.

## Signed archive preparation, 17 September 2026

- Added MARKETING_VERSION=1.0 and CURRENT_PROJECT_VERSION=1 to app, screensaver and core configurations; app previously emitted neither version field.
- Universal signed archive succeeded at build/releases/AirAbove-1.0-1.xcarchive.
- Verified app and embedded screensaver signatures independently with codesign --verify --deep --strict. Both report version 1.0/build 1.
- Initial local App Store export failed because distribution signing certificates and the app's Mac App Store provisioning profile were absent. An automatic-provisioning export was then attempted; see follow-up result.
- Nothing uploaded. Local archive success is not App Store validation or approval. Final privacy collection declarations remain pending.

Automatic provisioning follow-up: App Store export succeeded with -allowProvisioningUpdates. Xcode resolved distribution signing assets. The signed package and export records are saved under build/releases/AppStore-1.0-1/. pkgutil verified the Apple-issued installer certificate chain. This is a local App Store export, not an upload or server-side App Store Connect validation. The next release steps are final privacy declarations, supported-runtime checks and upload/validation when authorised.


## Audit follow-up, 29 November 2026

The local implementation and current validation are recorded in [audit-fixes-2026-11-29.md](audit-fixes-2026-11-29.md). The follow-up fixes the GPS/settings/concurrency/cache/rendering findings and extracts shared UI into its own framework. Fresh Xcode 27.2 / SDK 27.2 verification passes 99 tests and universal Release builds, including independent resources for every host. A standalone native smoke check renders previews/options, verifies configuration-window recreation, and exercises stop/restart.

This evidence supplements the historical September results above. Subsequent [installed-host validation](installed-host-validation-2026-11-29.md) verified OK/Cancel, settings persistence across restart and local Developer ID notarization/Gatekeeper. Sustained installed-host full-screen behavior, the supported-runtime matrix, distribution, and final privacy/provider checks remain release gates. These changes have not been published as a signed release.

## Apple silicon support policy, 29 November 2026

Future releases support Apple silicon only (arm64), with the macOS 14 deployment target retained. Intel runtime testing is no longer a release gate. Earlier universal artifacts and validation entries are historical and do not describe the current support policy. `scripts/check.sh` verifies the architecture of every shipped Mach-O binary, including embedded frameworks and the saver.

Fresh verification passed 100 tests and the Release build. Architecture inspection confirmed all six Mach-O binaries in the app (including its embedded saver) and all three in the standalone saver contain only arm64. The earlier notarized universal ZIP remains a historical artifact. A subsequent arm64 fixed-location candidate was signed, notarized and installed locally; see the [fixed-location validation](fixed-location-validation-2026-11-29.md). It has not been published as a release.

Issue #2 uses the [fixed-location policy](fixed-location-validation-2026-11-29.md): GPS is available in the companion app; the saver requires an explicitly saved location.
