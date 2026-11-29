# Distribution licensing audit

Checked 17 September 2026. This is an evidence inventory, not a claim that all distribution rights are cleared. Free download and public API access are not blanket permissions. The screensaver installer remains in the app; review acceptance remains a risk, not a confirmed prohibition for this implementation.

| Component | Evidence | Assessment and action |
| --- | --- | --- |
| ADSB.lol positions | [API documentation](https://www.adsb.lol/docs/open-data/api/) explicitly identifies ODbL 1.0 and public access | Attribution and licence link already visible; added bundled notice. Do not conflate the feeder CC0 contribution terms with the API's ODbL terms. No bundled flight database. Review ODbL obligations again if publishing a derived database. |
| adsb.fi fallback | [Provider terms](https://github.com/adsbfi/opendata#terms) restrict use to personal, non-commercial activity and require a homepage link | Attribution present in Settings. Confirm the free App Store/screensaver use case with the operator. Personal use by end users is an argument, not documented permission for every distribution context. |
| adsbdb routes | [README](https://github.com/mrjackwills/adsbdb#readme) credits David Taylor and Jim Mason and restricts copying/publishing/incorporation into databases without permission | Unconfirmed: public API access supports a plausible live-lookup use case, but the published wording does not explicitly resolve display or caching permission. This is not a finding that live display is prohibited. Clarification should cover live display, transient memory reuse and the existing 2 MB cache expiring at UTC midnight. MIT covers server software, not an override of these route-data conditions. Removing persistence alone would not settle display permission. |
| Planespotters thumbnails | [API terms](https://www.planespotters.net/photo/api) read in the browser on 17 September 2026 | Free applications expressly supported. Added thumbnail links, display-lifetime-only image retention and an obvious screensaver QR link. Existing direct downloads and author credits retained. User-Agent contact needs replacement: airabove.com returned a domain-for-sale page during verification. A developer-supplied working email/contact URL is required. |
| Commons photos | Per-photo API licence/author metadata and source page | Hardened fallback to recognised CC BY, CC BY-SA, CC0 or public-domain metadata. Reject unknown licence and missing creator for attribution licences. Source links retain access to licence details. Bumped cache key so previous weaker validation is not reused. These checks do not independently establish ownership of every upload. |
| Airport data | Pinned ip2location-iata-icao README: CC BY-SA 4.0 | Added required attribution and licence URI in bundled notices. CSV unchanged; YSWS supplement identified. The licence applies to dataset adaptations, not unrelated app code. Swift wrapper code has no separate explicit licence in this fork, so ownership/licensing of additions needs confirmation. |
| IATA Utilities | Pinned LICENSE: MIT, Ben Tomlin, 2018; README credits Open Travel Data under CC BY 4.0 | Full MIT notice bundled, plus OPTD attribution/link. Package resources include generated/iata_airlines.csv; not every upstream data file is shipped. |
| AirlineLogos package/Qantas PNG | Pinned fork has README but no licence file or per-image permission inventory | Unresolved. Confirm ownership/permission for wrapper code and provenance/rights of bundled images. Airline trademark identification does not establish copyright permission for the whole collection. |
| JST/ANZ/SIA vectors | File pages and captured metadata in Resources/airline-logo-sources.json | Commons classifies these as public-domain logos; trademark rights remain. Bundled source links added. |

## What changed

Resources/ThirdPartyNotices.txt ships with app and screensaver and is accessible in Settings. It preserves MIT text, airport attribution, source URLs and data credits. No provider was removed or silently disabled. No permission request has been sent.

## Remaining decisions before distribution

1. Keep adsbdb recorded as unconfirmed as agreed. Clarify adsb.fi distribution context. Planespotters now has a documented free-application terms basis; complete the identified implementation and contact checks.
2. Resolve the airline-logo collection and fork-wrapper ownership/licensing. Being hosted on GitHub is not a licence.
3. Retain provider replies and licence evidence with the release record. Recheck if monetisation, cache retention, hosting, or distribution changes.
4. Complete provider retention answers for privacy disclosures; see privacy-audit.md.

Draft correspondence is in provider-permission-requests.md. Signing, uploading and App Store listing work are deliberately deferred.

## Route-data status agreed with developer

Permission is recorded as **unconfirmed**, not cleared and not a confirmed prohibition. The developer acknowledged this status on 17 September 2026. This acknowledgement does not change runtime behaviour: route disk caching remains enabled. Memory-only caching was recommended but has not been separately implemented or treated as permission from the rights holder.

## Follow-up evidence

- Planespotters API documentation was accessible in a normal browser. Earlier command-line access failures did not mean the terms were unavailable. Current API image examples include cdn.planespotters.net, now accepted without modifying returned URLs.
- Its [privacy policy](https://www.planespotters.net/legal/privacypolicy), updated 2 September 2026, discusses usage/IP logs but does not establish a specific API retention period. Website advertising services must not automatically be attributed to the native API client.
- GitHub repository metadata identifies sexym0nk3y/airline-logos as the parent/source of the pinned cyberkallen fork. Neither advertises a licence. Provenance is better documented, but permission status remains unconfirmed. No replacement branding was introduced.
- Need real-host validation of QR readability at screensaver sizes before release. If an original-photo link cannot be made usable, do not display that provider's photo in that surface.

## Contact and website follow-up

The developer identified erikferrari.com as the owned website. Its existing site configuration uses support@erikferrari.com, now used in provider User-Agent strings and in-app privacy information. No delivery test/email was sent. The invalid airabove.com contact has been removed from runtime requests.

AirAbove overview, support, privacy and credits pages have been prepared in /Users/erikferrari/dev/web/erikferrari-website at /apps/airabove and its /support, /privacy and /credits subpaths. These are not claimed live until website deployment is verified. Provider requests use the email contact, so they do not depend on deploying those pages. Earlier contact-email requests above are superseded by this existing site contact. Collection disclosures remain pending provider evidence.
