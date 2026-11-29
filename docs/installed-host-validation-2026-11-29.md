# Installed-host validation, 29 November 2026

Environment: Apple Silicon, macOS 27.2.1 (26B131), Xcode 27.2 / SDK 27.2, one display.

## Findings and fix

In Apple's installed legacy screensaver host, pressing OK updated the current
process but quitting and reopening System Settings reverted the location mode,
refresh interval and map style. Reproduction did not require reinstalling the
module. The separate full-screen process also retained its initialized settings.

The configuration close path now synchronizes `ScreenSaverDefaults` once. Ordinary
app `UserDefaults` are unaffected. Animation startup reloads persisted values so a
long-lived full-screen host sees settings saved by the preview process.

The installed intermediate candidate passed the original persistence reproduction:
Custom Coords (-33.8, 151.2), 20-second refresh and Standard map survived quitting
and reopening System Settings. These are public test coordinates.

`testLongLivedHostReloadsSettingsSavedByAnotherHost` covers the cached-host case.
The complete suite passes 100 tests, with zero failures. The universal hardened
Release archive builds for arm64 and x86_64.

## Installed UI checks

- The notarized module loads in the System Settings preview.
- Cancel discards draft changes; OK applies changes; the sheet can reopen.
- Latitude 91 disables OK; valid coordinates enable it.
- The bundled Privacy document opens and closes.
- Startup diagnostics in Apple's full-screen process show reference preparation
  completes. The automation launch exits before a sustained full-screen session
  can be assessed, so this is not a full-screen visual or long-session pass.

## Signing

Merged-main and follow-up candidates were exported using Xcode automatic
Developer ID signing and submitted to Apple's notarization service. The exported
app is stapled and Gatekeeper reports `accepted`, `Notarized Developer ID`.
App and embedded screensaver signatures are independently verified.
Artifacts remain local under the ignored `build/releases/` directory. Nothing
has been published as a GitHub release or submitted to the App Store.

Final candidate: `build/releases/HostFinal-notarized/AirAbove.app`, archived at
`build/releases/AirAbove-host-final.xcarchive`. The installed module's executable
matches that candidate. The final candidate passes deep/strict signature checks,
staple validation and Gatekeeper. ZIP: `build/releases/AirAbove-host-fix-notarized.zip`.

An initial Apple Development build was rejected by the installed host's system
policy. No security setting was weakened. Developer ID notarization resolved it.

## Still unverified

- macOS 14 runtime on Apple silicon: no suitable environment is available.
  Intel support and its runtime test gate were subsequently dropped. The universal
  candidate above is historical; future releases contain arm64 code only.
- Multiple displays: this machine has one display.
- Sustained full-screen rendering, sleep/wake, long sessions,
  and network loss/recovery in the installed Apple host.
- Clean download/install on another machine and offline assessment of an extracted
  standalone saver. The enclosing app's stapled ticket validates; stapling the
  nested saver separately is not supported by the local stapler invocation.

The original screen saver preference backup was restored using
`ScreenSaverDefaults`. After the user unlocked the desktop, Automatic was restored
and visibly selected in System Settings. The start delay remains 20 minutes.
A fresh preference export exactly matches the original backup.

## Manual regression procedure

1. Install the notarized saver, select it in Wallpaper > Screen Saver, open Options.
2. Choose Custom Coords, enter the public coordinates above, choose Standard,
   set refresh to 20 seconds, then OK.
3. Quit System Settings completely. Reopen it and open AirAbove Options.
4. Confirm all four values remain. Cancel a different draft and confirm it is discarded.
5. Start the screen saver and confirm the live feed uses the saved location.
6. Restore the user's original preferences and screen saver selection.

The later [fixed-location validation](fixed-location-validation-2026-11-29.md) supersedes the host GPS requirement and documents the sandbox preference backup limitation.
