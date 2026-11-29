# Changelog

## Unreleased

### Fixed

- Screen saver previews retain sample cards, map positions and statistics at every supported radar range, including 1 NM. Projection rejects invalid snapshot/viewport dimensions.
- Cache migration preserves fresh legacy data when a matching binary entry is expired or corrupt, and counts each migrated file once against its size budget.
- GPS callers share one pending native request even across repeated authorization notifications. Invalid coordinates are rejected, and timed-out requests stop before callers can retry.
- Cached aircraft responses retain their HTTP cache age even when the provider's Date header is missing or malformed, preventing expired positions from appearing fresh.
- Screen saver settings now survive restarting System Settings. The full-screen host reloads preferences when animation starts.

### Changed

- Screen saver setup now requires an explicitly chosen fixed location; automatic GPS remains available in the companion app. Legacy saver GPS settings prompt for setup instead of using default coordinates.
- Build checks enforce shared target ownership, pinned packages, stable bundle identities, stripped framework headers and independent host packaging.
- Future builds support Apple silicon only, retaining the macOS 14 minimum.
- Build verification now checks every packaged executable's architecture and prevents generated workspace artifacts from entering source control. Existing local output and intentional debugger source are preserved.
