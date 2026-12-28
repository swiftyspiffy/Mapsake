# Privacy Policy

<p align="center">
  <strong>English</strong> ·
  <a href="docs/bg/PRIVACY.md">Български</a> ·
  <a href="docs/de/PRIVACY.md">Deutsch</a> ·
  <a href="docs/es/PRIVACY.md">Español</a> ·
  <a href="docs/fi/PRIVACY.md">Suomi</a> ·
  <a href="docs/fr/PRIVACY.md">Français</a> ·
  <a href="docs/it/PRIVACY.md">Italiano</a> ·
  <a href="docs/ja/PRIVACY.md">日本語</a> ·
  <a href="docs/ko/PRIVACY.md">한국어</a> ·
  <a href="docs/pt/PRIVACY.md">Português (Brasil)</a> ·
  <a href="docs/ru/PRIVACY.md">Русский</a> ·
  <a href="docs/uk/PRIVACY.md">Українська</a> ·
  <a href="docs/zh-Hans/PRIVACY.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="SECURITY.md">Security</a>
</p>

**Your travel history stays yours.**

Last updated: December 28, 2026 · [mapsake.app/privacy](https://mapsake.app/privacy)

**The short version:** Mapsake is a local-first, privacy-first app. Your authoritative travel record is stored on your device and, when available, in your private iCloud database. Optional sharing, feedback, enrichment, import, and Remote AI Access features are off or user initiated and are described below. The app has no advertising SDK, does not require a Mapsake account, and does not sell your data.

## What the app stores, and where

Everything you create in the app - the places you mark as **visited**, **lived**, or **next**, along with dates, notes, trips, settings, and imported data - is stored locally on your device. When iCloud is available, Mapsake also synchronizes supported records through your private CloudKit database so your Apple devices can converge on the same record. Apple processes that data under Apple's terms.

Mapsake does not maintain a plaintext developer database containing every user's travel history. Device credentials and security preferences are stored using Apple platform storage such as Keychain and UserDefaults. Your device and iCloud remain the authoritative sources unless you deliberately use one of the optional sharing or service features below.

## Photos & location

If you choose to import places from your photo library, the app reads the location info saved with your photos to figure out where they were taken. This happens **on your device**. We never receive your photos or their locations. Turning those locations into place names may use Apple's own services under Apple's privacy terms.

## Optional Movement history

Starting with Mapsake 1.15, you can enable Movement separately on your iPhone or Apple Watch. With your location permission, it records precise location observations, routes, stops, timestamps, accuracy, and supported motion or step information, including while the app is in the background. Recording is off until you enable it. You can pause it and control capture quality and storage retention.

Movement history and private place names are stored on your device and synchronize through your existing private iCloud database when available. Watch recordings transfer to the paired iPhone and remain on Watch until the phone confirms a durable save. Mapsake sends these routes or private names to its developer servers only if you explicitly attach detailed Movement data to feedback. They stay out of Friends, public maps, widgets, and Remote AI Access. Maps use Apple services under Apple's terms; Movement resolves city labels from bundled geographic data.

If you choose automatic Atlas visits, meaningful stops can add or extend automatically created place records. Those Atlas records follow your existing sharing and AI-access settings. Turning automatic visits off leaves private Movement history available without creating new Atlas records.

Older history can retain simplified timed routes and statistics while removing some original samples. You can export a full Movement ZIP backup, export routes as GPX or a timeline as CSV, delete a period, or remove saved Movement history. Place-only exports omit Movement routes and private names. Deleting Movement preserves existing Atlas records; your own exported backups remain under your control.

## Describe with Apple Intelligence

Starting with Mapsake 1.15, you can describe changes in Record on compatible devices and supported languages. Apple’s on-device Foundation Models interpret your text, current list, date, app language, and any replies to clarification questions. Mapsake resolves place names from bundled data and shows a preview before you approve a change. Your saved atlas and photo library are not sent to the model.

Voice input starts when you choose the microphone. Mapsake requires on-device speech recognition, does not save recordings, and does not upload audio. It finishes a request after a pause and may listen again for an answer when your voice request needs clarification. Closing the screen, cancelling, or leaving the app stops listening. You can type instead. This feature does not enable Remote AI Access or contact a third-party AI provider.

## Remote AI Access

Remote AI Access is disabled by default. Before it can be enabled, Mapsake explains the data flow and asks for explicit permission. You must then create a one-time pairing code and use it to connect ChatGPT, Claude, or another compatible Model Context Protocol client.

While enabled, Mapsake creates a disposable read model containing the travel categories you selected. It encrypts that model on your device and stores the encrypted chunks in your iCloud public CloudKit database for up to 45 days, replacing older generations as the record changes. Relay metadata, encrypted requests, results, and connection grants remain only as needed to operate the connection, expire where practical, and are removed or invalidated when you turn access off or disconnect assistants.

For an authenticated request, the Mapsake relay decrypts the selected data in server memory only long enough to service that request, then sends the requested answer to the third-party AI provider you connected. Mapsake does not retain a second plaintext travel-history database. Once an answer reaches your chosen provider, that provider processes it under its own privacy terms. Passport chip data, passport images, original photos, and raw photo metadata are never included. Notes, photo counts and dates, passport stamps, edits, imports, and exports each have separate controls.

The relay requires source-filtered data from a compatible version of Mapsake; older versions cannot supply Remote AI Access data. Google-derived records, records that combine Google data with other sources, and records whose origin cannot be verified are excluded from AI answers, totals, edits, imports, and exports. Only eligible records contribute to AI totals, which can therefore be smaller than the totals in your app.

Remote writes are queued back to Mapsake and checked against the current authoritative record. Sensitive changes require an exact, fresh confirmation, imports show a native preview before saving, manual conflicts are preserved, and export PIN protection still applies. You can disable individual permissions, disconnect one client, disconnect every client, or turn Remote AI Access off from Settings.

## Optional network services

Mapsake can request optional Wikipedia, OEC, and Open-Meteo information after you enable those features. Those requests contain the country, city, coordinates, or other place needed to return the requested article, economic facts, or weather, but do not send your complete atlas or photo library. Each provider processes ordinary network information under its own terms.

The optional Frankfurter connection downloads a public currency rate table only when you refresh. Your amount, selected currencies, and travel data are not sent. You can disable this connection in Settings and continue using previously downloaded rates offline. Frankfurter receives ordinary network information, such as your IP address.

If you connect a self-hosted Immich server or a supported import provider, Mapsake contacts the service you selected only for the feature you requested. Access tokens and server credentials are kept in platform-protected storage where supported. Imported data is previewed and merged into the authoritative Mapsake record; the connected provider remains responsible for its own service and privacy practices.

Use HTTPS for Immich whenever possible. If you explicitly use HTTP with a private LAN address, loopback address, or a `.local` name that resolves to one of those addresses, your API key, photo locations, dates, and thumbnails travel without encryption. Only use HTTP on a network you trust. Mapsake never falls back from HTTPS to HTTP or follows redirects from an HTTP Immich server.

## Google Calendar and selected Google Drive photos

If you connect Google Calendar, Mapsake reads your calendar list so you can select calendars. It reads upcoming events from those calendars, including titles, locations, dates, status and your own attendance response, to suggest destinations for Next. It never creates, edits or deletes Google events.

If you connect Google Drive, Google's picker limits access to the photos you select. Mapsake reads location, capture time, camera and altitude metadata, without downloading images or listing your entire Drive. Although Google's selected-file permission permits changes to those files, Mapsake uses it only to read metadata.

Processing happens on your device. Event titles and event location text are transient; they are not stored in synchronization receipts or sent to developer servers. Tokens stay in device-only Keychain. Imported places, dates, photo counts, and hashed calendar receipts can be stored in your travel record and synchronized through your private iCloud database. Sharing and local exports follow their separate controls. Google-derived data is excluded from Remote AI Access as described above.

### Who receives Google data

Apple processes imported places, dates, photo counts and synchronization receipts for private iCloud synchronization. If you choose Friends, public links or exports, your chosen recipients receive the travel fields you approve for that feature. Optional network services receive only the place queries described above. If you send feedback, Mapsake support receives your message and the attachments or diagnostic categories you enable. Mapsake does not sell Google user data or disclose it to advertisers or data brokers.

### How Google data is protected

Google API and token requests use HTTPS to encrypt data in transit. Google credentials are stored in Apple's device-bound Keychain without iCloud Keychain synchronization. Calendar requests use an ephemeral network session without a persistent URL or cookie cache. Imported travel records and the Drive metadata cache use local app storage. The metadata cache is marked for exclusion from device backups. Private iCloud synchronization uses Apple's CloudKit access controls. Copies you choose to export or share remain under their recipients' control.

### Google data retention and deletion

For selected Drive photos with usable location data, Mapsake also keeps an on-device metadata cache containing the Drive file ID, latitude, longitude, and available capture time, camera make and model, and altitude. This cache lets Mapsake rebuild places and apply photo filters without reading the selected files again. It persists across app launches without an automatic expiration period. The raw cache is not synchronized to iCloud, and Mapsake marks the cache file as excluded from device backups.

Signing out of Google removes Mapsake's saved credential on that device and stops future access through that connection. It does not erase cached metadata, imported travel records, or synchronization receipts. You can also revoke Mapsake's access in your Google Account.

To clear the local photo metadata cache, including Drive entries, open Settings, Advanced, Image Database, then choose Force re-index. This clears the entire photo index and leaves your marked places intact; a later import can rebuild the index. Delete all data in Manage Data also clears that local cache and removes imported travel records. You can instead delete individual imported places. These actions do not delete your original Google files or events, caches on other devices, or copies you have exported or shared.

Calendar synchronization receipts and, in compatible source-tracking versions, AI origin receipts are kept with your private synchronized configuration without an automatic expiration period. Calendar receipts retain hashed source identifiers and snapshots of imported places and dates to remember import decisions. AI origin receipts use record identifiers, place hashes, and fingerprints to prevent Google-derived data from reaching AI clients. They do not contain original photos, raw Drive metadata, or event titles or location text. These receipts can remain after signing out, deleting places, or choosing Delete all data. Use Apple's app-data deletion controls in iCloud settings to remove remaining private iCloud records, and clear the corresponding data on your other devices. Existing backups, exports, and recipient copies remain under their owners' controls.

Mapsake's use and transfer of information received from Google APIs follows the Google API Services User Data Policy, including its Limited Use requirements. Mapsake does not use Google data for advertising or to train generalized AI models.

[Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy)

## Optional Yandex Disk import

If you connect Yandex Disk, Yandex handles sign-in and grants Mapsake read access to your entire Disk account. Mapsake only traverses the folder you select and its subfolders. It reads photo GPS and capture-date metadata and, when GPS is missing, temporarily downloads selected originals to read EXIF on your device. Downloads are bounded and processed one at a time. Temporary originals are removed after reading; no photos or tokens are sent to Mapsake’s developer servers.

Credentials are stored in device-bound Keychain storage. Account and resource identifiers, derived coordinates, dates, and scan progress may be kept locally to resume an interrupted import. Unknown capture dates remain unknown. You review the resulting places before merging them into your atlas, which follows your existing private iCloud and optional sharing settings. This import adds places, not photos to Photo Explorer. Disconnecting preserves imported places and manual edits. You can revoke access in your Yandex account and reconnect when authorization expires. Yandex processes network requests and account access under its own privacy terms.

## Friends and public sharing

Friends and cross-device synchronization use Apple CloudKit. Public maps and Maplight pages are separate opt-in features and expose only the lenses, statistics, approximate areas, or other fields shown in their sharing screen. They never include original photos. Public links can be revoked and may be configured to expire.

## In-app feedback

When you deliberately send feedback from Mapsake, our support service receives the category, message, optional contact address, app and device context, and only the attachments or diagnostic categories shown as enabled in the form. Diagnostic options can include logs, performance or thermal data, iCloud state, country resolution details, Friends state, or other material needed to reproduce the issue. Feedback uploads can resume after interruption. We use this information only for support, security, reliability, and product improvement, retain it only as long as reasonably needed for those purposes, and do not add it to a marketing list.

You can separately choose to attach detailed Movement data to feedback. This sends exact locations and timestamps for your selected period, plus device sources, transport estimates, accuracy, saved corrections, preferences and private place names to the developer. It is off by default, respects existing deletions, and asks for confirmation before sending. Photos and credentials are excluded.

## Maplight

Maplight turns photo locations into approximate illuminated origins. Before Maplight history is stored or synchronized, coordinates are reduced to an approximately 1 km geohash cell. Its private iCloud records contain only that approximate cell, the contributing source categories, and the earliest capture day. They never contain photo pixels or raw photo coordinates.

Removing a source photo does not remove a Maplight discovery. You can explicitly rebuild Maplight from sources currently available or erase its history. Friends sharing is off by default and sends totals only, never cells, dates, sources, or a footprint.

Public Maplight is a separate opt-in surface. When enabled, it publishes statistics and broader generalized cells without dates, sources, exact origins, photos, or private Maplight achievement history. The public page labels the result as generalized for privacy.

## This website

This site uses **Google Analytics** to understand page visits, referral and campaign sources, general device and browser information, approximate geography, and actions such as opening an App Store link. Google may process identifiers, cookies, and IP-address information according to its own terms. We use this information to evaluate and improve the website and do not combine it with a Mapsake travel atlas.

You can limit cookies in your browser, use a content blocker, or use Google's browser add-on for opting out of Google Analytics. Standard server logs may also briefly record requests such as IP address and timestamp for security and reliability.

The free Photo Map Maker and Photo Location Finder read selected image metadata in your browser. Photo files, filenames, coordinates, dates, camera details, visited-map selections, airport itineraries, and radius coordinates are not sent to Google Analytics. Visited-map selections are saved in that browser's local storage until you clear them.

## Website feedback

The text-only [website feedback form](https://mapsake.app/feedback) stores the category, message, optional contact address, submission time, and a source label of Website. It does not accept files or collect app logs, photo data, Maplight data, or other in-app diagnostics. Feedback is used to answer support requests, reproduce problems, and improve Mapsake. It is not added to a marketing list.

The form uses **Cloudflare Turnstile** to prevent automated spam. Cloudflare processes browser and network information needed to evaluate the challenge under its privacy terms. Mapsake verifies the short-lived response and uses an IP address temporarily for rate limiting, but does not store that address with the feedback record.

## Map search and tiles

The Map Radius Calculator sends location text to Mapsake only when you press Search. The server forwards that text to the OpenStreetMap Foundation's Nominatim service without forwarding your IP address, caches the returned place results for up to seven days, and does not include the query in Mapsake analytics. You can use map clicking or coordinates without place search.

The radius map loads map styles and tiles from OpenFreeMap. As with any remote tile service, the provider receives ordinary network request information such as IP address, user agent, and the tile areas requested. The other browser tools use geographic data bundled with this website and do not require a live tile provider.

## What we don't do

- No ads. No ad networks. No ad tracking.
- No selling or renting of your data - ever.
- No account required to use the core app.
- No behavioral analytics on your in-app travel data.
- No hidden sharing with third-party AI providers.

## Your control

You can export, back up, restore, and permanently delete Mapsake data from within the app. You can revoke public links, disconnect Friends, disable network enrichments, and revoke Remote AI Access. Deleting the app removes its local data from that device; private iCloud records and backups remain subject to your iCloud settings and Apple's retention controls. To request deletion of feedback or other data held by Mapsake support systems, contact us using the address below.

When Mapsake uses a service provider acting on its behalf, that provider is limited to the disclosed purpose and must protect the data consistently with this policy and applicable requirements. Services that you independently choose to connect, including a third-party AI assistant or a self-hosted server, also operate under their own terms. Mapsake never authorizes a connected service to use your travel data for advertising or unrelated profiling.

## Children

The app is not directed at children under 13 and does not knowingly collect personal information from them.

## Changes

If this policy changes, we'll update the date above and post the new version here. Material changes will be reflected in the app where appropriate.

## Browser-created shared maps

The Travel Map Maker keeps drafts in your browser. Choosing Share publishes the selected place names, locations, list statuses, map title, theme, and projection as a public snapshot. Anyone with the short link can view it or review it for import into Mapsake. The browser that creates the link keeps its unpublish key locally. Unpublishing disables the link and its import QR code; previously saved images or imported copies remain with their recipients. Place selections, titles and unpublish keys are not sent to analytics.

## Contact

[support page](https://mapsake.app/support)
