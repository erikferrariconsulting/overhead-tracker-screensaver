# App Store privacy questionnaire working answers

Reviewed 17 September 2026. Applies to the current direct-provider app and screensaver. This is an evidence worksheet, not a published declaration. No App Store Connect answers have been submitted.

## Answers supported now

- Privacy Policy URL: https://www.erikferrari.com/apps/airabove/privacy
- Does the app or its third-party partners collect data? **Yes.** Providers retain request information; the real-time-only exception cannot describe the full app.
- AirAbove itself has no account, analytics SDK, advertisements, advertising identifiers, purchase flows, or uploads of the user's photos, contacts or files.
- Downloaded aircraft photos are not the user's Photos or Videos data category.
- Local preferences and caches alone are not off-device collection.
- App Functionality is a supported purpose for radar coordinates and operational/security requests. It is not yet verified as the only provider purpose.
- No tracking implementation was found in the app. Provider website advertising is not evidence that native API calls perform advertising tracking. Do not conflate aircraft tracking with Apple's advertising/data-broker definition of tracking.

## Data type assessment

| Data | Evidence | Questionnaire treatment |
| --- | --- | --- |
| Precise location | GPS/custom coordinates are sent unrounded to ADSB.lol and adsb.fi. adsb.fi's policy includes submitted search areas. | Include Precise Location in the working draft. App Functionality applies. Confirm API retention, additional purposes and linkage before publishing. |
| IP address and request metadata | ADSB.lol retains logs under 30 days. adsb.fi explicitly collects IP, access time, device/browser information and queries/areas. Wikimedia describes automatic request collection, including third-party loads. | Apple classifies IP by its use, not automatically as Device ID. Establish whether the relevant uses are diagnostics, identification, coarse geolocation or other usage data. |
| Aircraft lookup/request history | Callsigns go to adsbdb, registration/hex to Planespotters, aircraft searches to Commons. These describe aircraft, but IP-linked request history can describe app use. | Do not declare user Search History merely because automatic aircraft searches occur. Confirm retained fields and purposes; Other Usage Data or diagnostics may apply. |
| MapKit | Map regions and user-entered location searches go through Apple's framework. | Follow Apple's Apple-framework guidance; do not automatically mirror every Apple service practice into the app label. The app does not retain map searches on an AirAbove server. |
| Support email | User may separately email support. No in-app support form or automatic diagnostic attachment. | Assess Apple's optional-support criteria against the actual flow. No automatic collection of an email address from ordinary app use. |

## Unresolved answers

Do not assert Not Linked to You based solely on the absence of an account. We have not verified provider-side anonymization. Conversely, do not invent a stable device ID that the app never sends.

Do not publish final per-type purposes/linkage/tracking answers or add speculative collected-data entries to PrivacyInfo.xcprivacy until the remaining provider facts are established. The absence of collected-data entries in the existing manifest does not mean Data Not Collected.

## Provider evidence

- Apple: https://developer.apple.com/app-store/app-privacy-details/ . Collection depends on access beyond servicing a request. IP categories depend on use; linkage requires assessment of partner practices.
- ADSB.lol: https://www.adsb.lol/privacy-license/ . Temporary logs retained less than 30 days. Log fields, redaction and purpose breakdown unspecified.
- adsb.fi: https://adsb.fi/privacy . Version 1.0, 15 June 2023; scope includes services. Describes IP, access metadata and submitted search areas; operation, improvement and security purposes. No specific API log retention schedule or anonymization guarantee identified.
- Wikimedia: https://foundation.wikimedia.org/wiki/Policy:Privacy_policy . Covers information loaded by third-party sites/tools and automatic request information. Describes operational and usage-analysis purposes; determine application to Commons API/image delivery rather than importing browser-only cookie/script behavior.
- adsbdb: https://github.com/mrjackwills/adsbdb . API documentation alone does not establish deployed log retention or linkage.
- Planespotters: prior audit read the public website policy. API-specific retention/use remains unresolved; this pass could not retrieve the policy through the web tool.

## Exact clarification to request

For the API and image endpoints accessed by AirAbove, please confirm:

1. Which request fields are retained: full URL/query (including coordinates or aircraft identifiers), IP address, time, User-Agent, cookies or other IDs?
2. Retention period, and whether IP/location is removed, truncated or anonymized before storage.
3. Whether retained fields are linked together or to accounts/devices/other datasets.
4. Uses: service delivery/security, diagnostics, audience/usage analytics, personalization, marketing, targeted advertising, ad measurement or data-broker sharing.
5. Whether CDN/hosting providers retain or independently use the same information.

This wording is a draft only. No provider has been contacted in this task.

## Completion sequence

Obtain the missing API-specific facts; finalize data types/purposes/linkage/tracking; align the manifest and public/in-app policy; validate the archive's manifest; then publish the same answers in App Store Connect. Rounding radar requests could reduce precise-coordinate disclosure, but would be a separate implementation change and would not remove IP/log collection.
