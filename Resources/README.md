# Airline logo assets

The shared asset catalogue is compiled into `AirAboveUI.framework` and retained in both host bundles. It provides overrides for QFA, JST, ANZ, SIA and TGW; other ICAO codes use the existing AirlineLogos package. Assets are displayed in original colours, aspect-fit on a white badge, without cropping or recolouring.

See `airline-logo-sources.json` for the original file pages, download URLs, authors and licence metadata retrieved on 2026-09-17. The three vector assets come from Commons pages that classify them as public-domain logos. QFA uses the existing AirlineLogos package’s red kangaroo tail PNG instead of the text-only Commons wordmark. Trademark rights remain with their owners; these assets identify the aircraft operator and do not imply endorsement. The application's source licence does not grant rights to airline trademarks.

The JST, ANZ and SIA SVG originals are preserved in the asset catalogue with vector representation enabled. Recheck the source page and current branding when replacing an asset. Do not substitute an unrelated airline or subsidiary solely because its callsign shares a prefix.

## Airline names

`iata_airlines.csv` is copied unchanged from `Sources/IataUtils/iata_airlines.csv` in the pinned [iata-utils revision](https://github.com/cyberkallen/iata-utils/tree/47d40bb6d8482c51920dbf90ee15eefe6ac3a88a). The upstream manifest references a nonexistent `generated/` subdirectory, so relying on its resource bundle omits the database from clean builds. The shared UI framework and both host targets bundle this copy directly. The existing IataUtils notice in ThirdPartyNotices.txt applies. `scripts/check.sh` verifies the Thai Airways entry in the app, standalone saver and embedded saver; `SharedUITests` checks the framework's copy.

Scoot override: TGW maps to Scoot / TR after the July 2017 merger. The bundled AirlineTGW image uses `SCO.png` from the existing pinned AirlineLogos package because its TGW image still depicts Tigerair. Runtime identity corrections apply after package and disk-cache loading. Source: https://cdn.flyscoot.com/prod/legacy/images/brand-merger/EN_20170615_PressRelease.pdf
