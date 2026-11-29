# Privacy implementation and remaining disclosure checks

Checked 17 September 2026.

## Implemented

Resources/PrivacyInfo.xcprivacy is copied into the app, screensaver and shared core framework. It declares no tracking and no tracking domains. Required-reason categories:

- UserDefaults / CA92.1: local preferences. App uses its own standard domain; screensaver uses its own ScreenSaverDefaults module domain. No App Group or cross-app reading is claimed.
- FileTimestamp / C617.1: cache-file metadata for local expiry/eviction in the host's cache storage. These metadata are not transmitted. The standalone screensaver uses its host cache directory; validate host behaviour during the deferred installed-screensaver test.

The pinned package Swift sources have no additional UserDefaults, timestamp, boot-time, disk-capacity, or network calls identified. Cache file sizes are not disk-space capacity queries. Location access is covered by the existing location entitlement and usage description; it is not a required-reason API category.

References: [Apple API categories/reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype), [privacy disclosures](https://developer.apple.com/app-store/app-privacy-details/).

## Collection declarations are intentionally pending

The manifest currently omits NSPrivacyCollectedDataTypes. This is an API-use manifest, not a completed assertion of “Data Not Collected.” Do not submit it or select that label until the questions below are resolved. There is no analytics/ad SDK, but direct third-party requests are still relevant.

- Latitude/longitude are sent without rounding to the position providers. Apple's definition can classify these as precise location. A custom map location is not necessarily the user's location, but GPS mode can be.
- Providers receive IP address, request path and User-Agent. ADSB.lol states logs are kept for less than 30 days; contents and linkage need confirmation. Other provider retention is not verified. No account/advertising ID does not establish “not linked to you.”
- adsbdb receives callsigns; photo providers receive aircraft identifiers and image requests. These are not the user's own photos. Determine whether retained request history needs another disclosure category.
- Apple MapKit receives map/search requests. Review Apple's service treatment when completing the label.
- Apple's definition of collection concerns off-device access beyond servicing a request in real time. Do not infer a real-time-only exemption while retention remains unresolved.

After provider replies, add the evidenced data types, purposes, linkage and tracking flags to the manifest and use the same answers in App Store Connect. No speculative collection categories or unsupported anonymity claims have been inserted.

## In-app information

Resources/Privacy.txt describes actual flows and local controls; Settings exposes it offline alongside licences and credits. It is not yet the final published privacy policy. Still needed: developer contact email, final provider retention answers, public policy URL and App Store Connect answers. Signing/archive validation and public policy hosting are deferred as requested.

## Provider follow-up

Planespotters' public privacy policy was read in the browser (updated 2 September 2026). It describes website usage/IP logging and purpose-based retention, without a verified API-specific period. AirAbove loads no provider webpage, ad script or analytics script to display thumbnails. Browser visits via source links are separate. API log linkage/purposes still need clarification; the website policy alone does not justify adding advertising tracking declarations to this app.

Planespotters image retention now ends with the displaying tile; successful image binaries are excluded from the shared image cache. Only negative results may be cached there. This is stricter than merely disabling disk caching.

Contact verification: https://airabove.com returned HTTP 200 with a domain-for-sale page on 17 September 2026. Do not publish it as the support/privacy contact or treat it as a valid provider User-Agent contact. Await a developer-supplied email or owned public contact page.

## Contact and website follow-up

The developer identified erikferrari.com as the owned website. Its existing site configuration uses support@erikferrari.com, now used in provider User-Agent strings and in-app privacy information. No delivery test/email was sent. The invalid airabove.com contact has been removed from runtime requests.

AirAbove overview, support, privacy and credits pages have been prepared in /Users/erikferrari/dev/web/erikferrari-website at /apps/airabove and its /support, /privacy and /credits subpaths. These are not claimed live until website deployment is verified. Provider requests use the email contact, so they do not depend on deploying those pages. Earlier contact-email requests above are superseded by this existing site contact. Collection disclosures remain pending provider evidence.

## Website publication verified, 17 September 2026

The developer reported deployment. Normal-browser verification confirmed the AirAbove overview, support, privacy and credits pages load at https://www.erikferrari.com/apps/airabove and its /support, /privacy and /credits subpaths. Support displays support@erikferrari.com; privacy matches current direct-provider and local-cache behaviour; credits include MIT and airport attribution. Canonical URLs use erikferrari.com without www.

This supersedes earlier notes that the pages were unpublished. Command-line HTTP requests returned 403, while normal browser navigation worked. No email delivery was tested. Provider collection declarations remain pending; publishing the policy does not settle them.

## App Store questionnaire follow-up, 17 September 2026

See [working questionnaire answers](app-store-privacy-answers.md) for the current evidence matrix and exact outstanding provider questions. A newly reviewed adsb.fi privacy policy explicitly covers services and describes collection of IP/access information and submitted search areas. Wikimedia also documents automatic request information from third-party loads. Accordingly, the first questionnaire answer should be **Yes, data is collected**; Data Not Collected is not supported. Precise Location belongs in the working draft for the current unrounded-coordinate implementation. Final purposes, linkage, IP classification and API-specific provider practices still require evidence. No manifest collection declarations or App Store Connect answers were changed or published in this follow-up.
