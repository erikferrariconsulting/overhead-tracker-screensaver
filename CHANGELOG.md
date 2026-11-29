# Changelog

## Unreleased

### Fixed

- Screen saver settings now survive restarting System Settings. The full-screen host reloads preferences when animation starts.

### Changed

- Future builds support Apple silicon only, retaining the macOS 14 minimum.
- Build verification now checks every packaged executable's architecture and prevents generated workspace artifacts from entering source control. Existing local output and intentional debugger source are preserved.
