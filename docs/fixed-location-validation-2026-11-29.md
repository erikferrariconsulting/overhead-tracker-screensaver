# Screen saver fixed location validation

Issue #2, 29 November 2026.

The screen saver now requires an explicitly saved custom location. Automatic GPS remains available in the companion app. This implements the fallback permitted by #2, rather than claiming that GPS works inside Apple's host.

On this Mac, Apple's sandboxed legacyScreenSaver.appex has neither the location entitlement nor location usage descriptions. Plug-in metadata cannot grant those capabilities to the host. The saver no longer creates a LocationManager and its location usage descriptions have been removed. See Apple's [authorization requirements](https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services) and [location entitlement](https://developer.apple.com/documentation/BundleResources/Entitlements/com.apple.security.personal-information.location).

Default and legacy GPS preferences produce a CHOOSE A LOCATION state before snapshots or feed requests start. The options sheet omits GPS, starts legacy GPS coordinates blank and disables OK until valid coordinates are supplied. Existing custom locations remain usable. Cancel preserves saved preferences. The companion app retains its GPS controls.

## Verification

- `scripts/check.sh` passed all 119 tests, Release builds, resource checks and all nine arm64 Mach-O checks. Three regression tests cover the saver query gate, legacy GPS draft/Cancel behavior and companion GPS preservation.
- Native smoke checks cover unconfigured live startup and configured previews/options.
- A fresh Developer ID archive was notarized and stapled. Deep signature verification, Gatekeeper assessment and staple validation passed. This is a local candidate, not a published release.
- Installed through Finder into Apple's host on macOS 27.2.1 with one display. Native options verified fixed-location copy, no GPS picker, disabled OK for blank coordinates, Cancel, explicit coordinate save and persistence on reopening.
- Reinstalled over a legacy GPS configuration and verified blank coordinates, disabled OK and preservation of unrelated settings. The current candidate was left installed. Original Automatic screen saver selection and the 20-minute delay were restored.
- Apple's host stores separate sandbox preferences. Command-line preference backup alone does not cover them. The original visible GPS mode, refresh interval and map style were restored through the legacy options UI before installing the candidate again; test-only command-line preferences were also restored.

This supersedes earlier installed-host GPS release gates. Companion GPS authorization, sustained full-screen sessions, sleep/wake, multiple displays and macOS 14 runtime remain separate validation limits.
