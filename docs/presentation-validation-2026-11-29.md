# Presentation validation

Follow-up for #3 and #10, 29 November 2026.

## Aircraft classification (#3)

Classification uses the aircraft's coordinates and an ASCII numeric suffix after
AM, not the default Sydney home coordinates. Tests cover a matching Australian
aircraft, missing coordinates, malformed callsigns, Unicode digits, foreign
aircraft across continents and non-finite coordinates. FlightCardView uses that
shared result for the medical label, color and route presentation.

This retains the existing approximate Australian bounding region; it does not add
a new country-boundary or emergency-operator registry.

## Rendering and preview (#10)

The merged implementation guards zero-sized snapshots, debounces resizing,
cancels superseded snapshots and rejects late completions. Aircraft, connectors
and trails share the background image's centered aspect-fill projection. The
image is clipped to the viewport. On macOS MapKit selects snapshot display scale;
the iOS-only scale option is not used.

The adsb.fi attribution is a Link with no disabled hit-testing ancestor in the app
root. Preview calls updateStats, while retaining the explicit sample-data label.

One incomplete preview case was reproduced in the native harness: at 1 NM, both
fixed-distance sample flights were outside range, giving zero aircraft and no card.
The samples also lacked coordinates, so they could not produce map markers.

Samples are now generated near the configured home, scaled to its selected range,
with valid latitude/longitude and measured distances. Pole and dateline handling
keeps them valid. They remain fictional preview data and do not query GPS or live
positions. Invalid home coordinates produce no samples rather than invalid data.

Projection also rejects non-finite or non-positive source/viewport dimensions.
The invalid-geometry regression failed before this guard, including NaN outputs.

## Verification

- Unit checks cover centered aspect-fill cropping in portrait, landscape and square
  viewports, plus invalid dimensions.
- Preview tests cover 15 home/range combinations, including both poles, the
  dateline, 1 NM and 100 NM. Both samples remain inside range with coordinates and
  populated statistics. Invalid homes are rejected.
- `AIRABOVE_SMOKE_RADIUS_NM=1` reproduces the minimum-range case in the native
  harness. XCTest isolates preferences, so this does not change user settings.
- All 116 XCTest tests pass. Separate installed-host GPS, sustained full-screen,
  sleep/wake, multi-display and macOS 14 runtime checks remain release gates.

Native before/after inspection at 1 NM confirmed the old preview showed zero
aircraft and no card, while the new preview shows two aircraft, a populated card,
map markers and its connector. Normal-size and 400-by-240 previews were inspected.
The default-range smoke run also passes, including resize, sheet recreation and
stop/restart. Release packaging, all nine arm64 binaries, stripped headers and
independent host resources pass the full check.

The shared preview builder makes the actual host sample data testable, rather than
testing an unrelated fixture with different distances or missing map positions.
