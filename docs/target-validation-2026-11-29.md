# Target and packaging validation

Follow-up for #12, 29 November 2026.

## Implemented structure

The structural fixes merged in #15 are retained:

- AirAboveUI owns shared presentation, settings UI, artwork and reference sources.
  Ip2LocationIataIcao, IataUtils and AirlineLogos are declared and linked there.
- The app no longer compiles the ScreenSaverView subclass or the shared UI sources
  a second time, and does not directly link ScreenSaver.framework. Core's use of
  ScreenSaverDefaults remains an intentional transitive framework dependency.
- Each independently runnable host embeds core and UI with CodeSignOnCopy and
  RemoveHeadersOnCopy. Package resources are copied into the app, standalone saver
  and embedded saver, and checked independently.
- Packages use exact revisions and target configurations enable complete strict
  concurrency checking. Core, UI and tests use the AirAbove namespace.

The shipped app ID `com.erikferrari.airabove.app` and saver ID
`com.airabove.screensaver` deliberately remain stable to preserve installations and
preferences. Framework copies inside the embedded saver are required because that
bundle is copied out for standalone installation. Removing those copies would
break its dependencies.

## Regression prevention

`scripts/check-project.py` validates the project graph before the build:

- Shared source ownership, including a single owner for the saver subclass and
  LocationManager.
- Required package declarations and links on the target that imports them.
- Exact package revision/version requirements, stable target bundle IDs and complete
  strict concurrency settings.
- Both host framework links and self-contained embedding, with signing and header
  removal enabled. Direct app linkage to ScreenSaver.framework is rejected.

`scripts/check.sh` also inspects built products: all nine Mach-O binaries must be
arm64-only, no framework Headers directories may ship, and otool must show no
direct ScreenSaver.framework dependency in the app executable. Existing resource
checks and native smoke loading verify independently runnable packaging.

## Verification

The current project passes. Ten isolated in-memory project regressions were
rejected: duplicate sources, floating pins, malformed revision, missing package
declarations, missing header stripping, legacy core identity, disabled concurrency,
missing saver embedding, missing app UI linkage and direct app ScreenSaver linkage.
The real project was not modified for those negative checks.

Fresh full verification passes 112 XCTest tests, Release compilation, arm64,
header/link and resource packaging checks. No runtime feature or native version
metadata changes are required by this follow-up. This does not claim completion
of the separate companion GPS, installed-host full-screen or supported-runtime release gates.
