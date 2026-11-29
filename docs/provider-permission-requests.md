# Permission requests prepared for review

These are drafts only. Nothing has been sent. Use the provider's official contact channel and retain replies. Do not assert approvals that have not been received.

## Planespotters.net (optional clarification; API terms now verified)

Subject: Permission for standard thumbnails in free AirAbove Mac app/screensaver

I am preparing AirAbove, a free Mac App Store app with a companion macOS screensaver. Each Mac queries your public photo API using aircraft registration or hex identifiers and displays standard API thumbnails with visible photographer credit and a link to the original photo page. Photos are cached only in memory; HTTP disk caching is disabled. There is no AirAbove photo proxy or photo redistribution endpoint.

Your public API terms support free applications. We have added thumbnail source links, a visible QR link in the non-interactive screensaver, and retention only while displaying each image. Please clarify whether any additional requirements apply to this implementation. Please also clarify whether requests or IP addresses are retained, their retention period, and whether they are used beyond service operation/security, so our privacy disclosures are accurate.

## adsb.fi

Subject: Free AirAbove app/screensaver and personal-use API terms

AirAbove is a free Mac app/screensaver for individuals viewing aircraft near a selected location. Each Mac accesses the public v3 radius endpoint directly only when ADSB.lol fails. Requests are spaced at least 15 seconds apart per process, with Retry-After/backoff. Multiple independent hosts may share an IP. The app links to adsb.fi and states the personal, non-commercial restriction.

Does free Mac App Store distribution of this client fit your terms? Are additional restrictions or a specific attribution placement required? Please also confirm what request/location/IP information is retained and for how long, and whether any is used beyond service operation/security.

## adsbdb and route-data rights holder

Subject: Permission for AirAbove route display and short-lived local caching

AirAbove is a free Mac app/screensaver. It calls your public callsign endpoint to display origin and destination for nearby aircraft. Lookups are paced at one per second per process. Successful results are reused in memory for up to 24 hours and stored in a local 2 MB cache keyed by callsign/date, expiring at the next UTC midnight. Missing routes remain in memory for five minutes. There is no central route service, bulk database export or bundled route database.

Your README identifies restrictions on the route data credited to David Taylor and Jim Mason. Could you confirm permission for this specific display and caching use, or direct us to the rights holder who can grant it? Please specify required credits and any cache restrictions. Please also clarify request/IP log retention and use for our privacy disclosures.

## Forked packages and airline artwork

Confirm which Swift wrapper additions are owned by the AirAbove developer and may be distributed. For airline-logos, obtain the upstream collection's licence/provenance and per-image rights basis, including the Qantas PNG. Do not apply a new licence to third-party artwork without authority. If provenance cannot be established, replace the affected collection with assets having documented permission or use airline names without logos.
