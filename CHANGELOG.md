# Changelog

## Unreleased

### Fixed

- Cached aircraft responses retain their HTTP cache age even when the provider's Date header is missing or malformed, preventing expired positions from appearing fresh.
- Screen saver settings now survive restarting System Settings. The full-screen host reloads preferences when animation starts.

### Changed

- Future builds support Apple silicon only, retaining the macOS 14 minimum.
- Build verification now checks every packaged executable's architecture and prevents generated workspace artifacts from entering source control. Existing local output and intentional debugger source are preserved.
