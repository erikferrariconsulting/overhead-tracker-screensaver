# Location and settings validation

Follow-up for #7 and #8, 29 November 2026.

## Settings (#7)

The merged implementation observes `radarConfiguration` in MainView instead of
every settings publication. Query changes cancel superseded work and debounce for
300 ms. Map-style edits refresh the snapshot separately; timer intervals are read
by the active timer loop without restarting GPS. Coordinate input commits only
after validation, and screen saver drafts apply only on OK.

Settings tests cover invalid persisted coordinates, non-finite edits, clamped
radius/refresh/rotation intervals, duplicate publication and preserving the query
configuration during timer edits. Installed-host evidence for disabled OK on an
invalid coordinate, draft Cancel, persistence and reopening is recorded in
[installed-host-validation-2026-11-29.md](installed-host-validation-2026-11-29.md).

## Location requests (#8)

The shared main-actor LocationManager already coalesces callbacks and clears its
waiter list before delivery, preserving reentrant requests. Two additional
regressions were reproduced before this fix:

- Repeated authorized-state notifications called the native request method twice
  for the same pending group of callers.
- An out-of-range, NaN or infinite coordinate at the end of a location batch
  replaced an earlier valid result and was published to callers.

The manager now records whether the native request has started, validates both
coordinate and horizontal accuracy, and chooses the last valid result. A batch
with no usable result completes all waiters with nil. It never substitutes the
default map coordinates for a failed GPS result.

Completion also stops the native one-shot operation, including after the
15-second timeout. Cancellation occurs before delivering callbacks so a caller
that starts another request cannot have that new request cancelled by cleanup.
Apple documents `stopUpdatingLocation()` as the way to cancel a pending
[`requestLocation()`](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestlocation()).

## Verification

The two original new regressions failed with 15 assertions on merged main before
the production fix. Four added tests cover repeated authorization, valid/invalid
location batches, invalid-only delivery and the real 15-second timeout. The timeout
test verifies all coalesced callbacks complete once, native cancellation precedes
callbacks, an unrequested late result is ignored and the next request can start.
Existing denied, overlapping and reentrant request tests remain passing.

Fresh `scripts/check.sh` verification passes 110 tests, including settings and
location regressions. All location tests use a stub CLLocationManager; they neither
request permission nor transmit device coordinates. Stub samples use public test
coordinates. This is not validation of GPS authorization or sandbox behavior in
Apple's installed screensaver host. The later [fixed-location policy and installed validation](fixed-location-validation-2026-11-29.md) resolve #2 by keeping GPS in the companion app.
