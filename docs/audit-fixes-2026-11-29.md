# Local audit fixes, 29 November 2026

This change contains the earlier direct-data transition and the audit fixes as one reviewable implementation. It has not been published as a signed release. Historical local verification is recorded below; a PR does not establish installed-host compatibility or distribution approval.

## Implementation

| Ticket | Result |
| --- | --- |
| #2 | The saver requires an explicitly saved fixed location and no longer requests GPS. Legacy GPS preferences show location instructions and blank coordinate fields. GPS remains in the companion app. See the [installed fixed-location validation](fixed-location-validation-2026-11-29.md). |
| #3 | Ambulance classification checks the aircraft's coordinates and an ASCII `AM` callsign suffix. Missing coordinates and matching callsigns outside Australia no longer receive the NSW label. |
| #4 | Screensaver preferences use the actual `com.airabove.screensaver` module ID. Known settings migrate from the old domain only when absent from the current domain. Tests use injected or unique isolated suites. |
| #5 | Configure-sheet dismissal explicitly ends, closes, clears, and reloads the sheet. ARC owns the window; `isReleasedWhenClosed` is false. Direct window closure also clears and reloads. |
| #6 | Airline pacing uses the injected clock, exits on cancellation, cancels transport when its last consumer leaves, and retains requests needed by other consumers. Cancellation does not create a failure cooldown. |
| #7 | Invalid coordinates are rejected before persistence. Coordinate text commits on Return, Apply, or closing the app drawer; the draft sheet saves only on OK. Query changes are debounced; map-style and timer changes no longer restart GPS and all fetching. Clamping publishes once and does not call synchronous `synchronize()`. Persisted numeric ranges are validated. |
| #8 | Location requests share one driver operation and retain all pending completions. Delegate callbacks and completion delivery run on the main actor without extra queued tasks. The [location validation follow-up](location-validation-2026-11-29.md) prevents repeated authorization notifications from starting duplicate operations, rejects invalid coordinates/accuracy, and cancels the native request before callbacks on completion or the 15-second timeout. Reentrant requests survive cleanup. |
| #9 | Same-day disk routes survive the five-minute in-memory refresh deadline and expire at UTC midnight. Failed refreshes can return the retained route. Confirmed Commons misses persist for 15 minutes; transport failures do not become confirmed misses. The existing concurrency-cap early return already avoided the reported skipped-card cooldown. |
| #10 | Screensaver snapshots guard empty dimensions, debounce resizing, cancel superseded work, and reject late completions. Overlay projection uses the same aspect-fill transform as the background. Preview populates stats; the [presentation validation follow-up](presentation-validation-2026-11-29.md) generates coordinate-bearing samples inside every supported range, including 1 NM, and rejects invalid projection dimensions. The adsb.fi attribution is interactive. macOS MapKit selects display scale itself; the options `scale` property is iOS-only. |
| #11 | Non-finite weather values and integer-overflow-sized measurements cannot trap formatting. HTTP Date translates provider timestamps onto the local clock. The [provider validation follow-up](provider-validation-2026-11-29.md) preserves HTTP Age even when Date is missing or malformed, using it as a minimum age without double counting local elapsed time. |
| #12 | `AirAboveUI.framework` owns shared presentation, reference databases, artwork, settings UI, feed adapter, and their resources. App and saver link that module instead of compiling six shared sources twice. The app no longer compiles the screensaver subclass or directly links ScreenSaver.framework. Package revisions are exact, concurrency checking is enabled, and embedded headers are stripped. Core/test bundle IDs use the AirAbove namespace. The [target validation follow-up](target-validation-2026-11-29.md) enforces these boundaries before building and checks built header removal and direct app linkage. Shipped app/saver IDs remain stable. |
| #13 | Disk envelopes use raw bytes with a 16-byte expiry header; pruning reads headers rather than decoding complete images. Typed photo metadata uses binary property lists. Existing JSON caches migrate once; the [cache validation follow-up](cache-validation-2026-11-29.md) preserves valid legacy data when the binary counterpart is expired or corrupt and counts migrated destinations once against the budget. Commons parsing and eager ImageIO decoding run away from UI work, without WebKit HTML rendering. Bundled reference data preloads on a worker, handles escaped CSV quotes, and no longer rewrites the airline JSON cache each launch. Shared legal/cache controls, accessible native pickers, button labels, Escape dismissal, resolution-independent airport drawing, paused app timing, and failed-installer cleanup are implemented. Rotation skips trail rebuilding and avoids restarting hydration for an already-resolved card. Small previews use centered scaled cards and compact/hide supporting panels when necessary. |
| #14 | Verified that build output, `debug_runner` binaries, and `.DS_Store` files are ignored and untracked. A read-only workspace guard now enforces index/ignore coverage before building. Intentional `debug_runner.swift` source and existing local artifacts are retained. |

The app and saver retain their shipped bundle IDs to avoid changing installation identity. Core and UI frameworks are embedded in each independently runnable host. The saver embedded in the app must remain self-contained when copied out by the installer, so those nested framework copies are intentional.

## Verification

Toolchain: Xcode 27.2 (27B52), macOS SDK 27.2; deployment target remains macOS 14.

```bash
AIRABOVE_DERIVED_DATA=/tmp/airabove-audit-clean-20261129 ./scripts/check.sh
./scripts/smoke-saver.sh /tmp/airabove-audit-clean-20261129/Build/Products/Release
```

- Fresh-directory verification passed 99 XCTest tests and built Release app, core, UI framework, and saver for arm64 and x86_64.
- Packaging checks verify manifests, legal notices, airline databases, curated logos, both package-resource bundles, and the shared UI framework in the app, standalone saver, and embedded saver. UI framework headers are absent from installed copies.
- Regression coverage includes invalid weather, clock skew and cached HTTP age, settings validation/publication, cancellation/coalescing, overlapping and denied location requests, route restart/midnight/failure handling, binary-cache migration and size, Commons negative caching, CSV escaping, preview stats, and map projection.
- The native smoke harness loads the standalone saver, renders normal and small previews plus the options sheet, checks sheet reuse/recreation after native closure, and exercises stop/restart. It links XCTest to isolate preferences and uses custom coordinates, so it does not request GPS permission or modify real settings. Preview imagery/weather may use live providers.
- Native preview inspection caught and fixed supporting-panel overlap, light-mode callsign contrast, and small-preview card centering.
- Swift strict-concurrency checks pass without concurrency warnings. The build reports only skipped AppIntents metadata extraction for targets that do not use AppIntents.
- `git diff --check` and shell syntax checks passed.

## Remaining release validation

These are release gates, not claims covered by the local harness:

The later [installed-host validation report](installed-host-validation-2026-11-29.md) supersedes the options-sheet and signing gaps below with recorded local results. Sustained full-screen behavior, multiple displays, macOS 14 runtime and distribution checks remain unverified.

- Apple’s installed ScreenSaver host: actual OK/Cancel interactions, multiple displays, sleep/wake, network recovery, and long sessions. The smoke harness tests native sheet closure/recreation, not simulated button presses or Apple's host sandbox.
- Supported macOS 14 runtime testing on Apple silicon. Intel support was subsequently dropped; historical universal build results above do not establish runtime compatibility.
- Signing, notarization, Gatekeeper, App Store upload/validation, provider-access checks, and privacy disclosures listed in `free-release-checklist.md`.

GitHub issues remain open until the corresponding work is committed and reviewed. Public distribution and infrastructure changes are outside this local fix pass.
