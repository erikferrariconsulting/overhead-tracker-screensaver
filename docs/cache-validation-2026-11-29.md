# Cache and cleanup validation

Follow-up for #9 and #13, 29 November 2026.

## Migration fix

Cache pruning previously discarded a valid legacy JSON entry whenever the matching
binary path existed, without checking its header or expiry. If the binary file was
expired or corrupt, both copies could disappear during preparation. The new test
reproduced four failures before the fix, covering both file creation orders and
expired/corrupt binary envelopes.

Pruning now reads the binary's 16-byte header before preferring it. A valid,
unexpired binary still wins over the legacy fallback. Otherwise the valid legacy
entry is migrated atomically with its original expiry and access date. Retained
files are keyed by destination URL so a migrated file is counted once even when
the same directory scan visits both its source and destination.

Regression tests cover both creation orders, expired/corrupt binary entries, a
budget exactly equal to the migrated file size, and preserving a valid current
binary over a simultaneous fresh legacy record.

## Cache behavior (#9)

The implementation merged in #15 retains same-UTC-day disk routes after the
five-minute in-memory refresh period, restores them after restart, uses them on
refresh failures and expires them at UTC midnight. RouteLookupTests exercise those
paths, including transient failure versus confirmed missing routes.

Confirmed Commons photo misses persist for 15 minutes, including across cache
instances. Temporary HTTP/decoding/image-download failures do not become confirmed
misses. The fetcher's four-request cap returns before adding a cooldown, so skipped
cards are not penalized. SharedUITests verifies persisted misses and clearing;
the fetcher paths were inspected to distinguish admission from actual failure.

## Cleanup acceptance (#13)

The earlier implementation already provides:

- Raw binary cache envelopes and binary property-list artwork metadata, avoiding
  double base64 expansion. Pruning reads headers rather than full cached images.
- Commons parsing and eager image decoding outside UI work, with plain-text HTML
  metadata extraction rather than WebKit rendering.
- Shared reference databases, escaped CSV quote handling, background preparation
  and removal of per-launch airline JSON rewrites and unused helpers.
- Shared Privacy, Licences & credits and clear-cache controls in both settings
  presentations, accessible labels/native segmented pickers and Escape dismissal.
- Resolution-independent airport rendering, paused app timing and card rotation
  that avoids trail rebuilding and unnecessary route hydration.
- Installer failure cleanup via defer, without deleting existing user downloads.

The fresh review checked these against the ticket's individual findings, with
existing cache, shared UI, CSV, preview, packaging and native smoke tests as
supporting evidence. Historical implementation details remain in
[audit-fixes-2026-11-29.md](audit-fixes-2026-11-29.md).

These checks do not replace the remaining installed-host GPS, sustained
full-screen, sleep/wake, multiple-display or macOS 14 runtime release gates.

Fresh `scripts/check.sh` verification passes 112 tests with zero failures, the
Release build, resource packaging and arm64-only inspection of all nine Mach-O
binaries. The two added tests exercise migration recovery and current-entry
precedence without touching user caches.
