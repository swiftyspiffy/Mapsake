<p align="center">
  <img src="Mapsake/Mapsake/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="96">
</p>

<h1 align="center">Mapsake</h1>

<p align="center">
  <strong>Turn your photos into a private travel map.</strong><br>
  Mapsake is a free, open-source travel tracker for iPhone, iPad and Mac.<br>
  Photo matching runs on your device.<br>
  No ads, subscriptions or sign-up.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6775122085?ct=github&amp;mt=8&amp;pt=119223713"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="Download on the App Store" width="220"></a>
</p>

<p align="center">
  <a href="https://mapsake.app">Website</a> · <a href="#features">Features</a> · <a href="#build-from-source">Build from source</a>
</p>

<p align="center">
  <a href="screenshots/atlas.png"><img src="screenshots/atlas.png" alt="Atlas · Globe with countries by travel status" width="30%"></a>
  <a href="screenshots/passport.png"><img src="screenshots/passport.png" alt="Passport · Passport with country and continent totals" width="30%"></a>
  <a href="screenshots/rewind.png"><img src="screenshots/rewind.png" alt="Rewind · Timeline of visits on a world map" width="30%"></a>
</p>

<p align="center"><em>Sample trips in Mapsake. Select a screenshot to enlarge it.</em></p>

<p align="center">
  <strong><a href="https://mapsake.app/rewind">Watch Rewind</a> · <a href="https://mapsake.app/tools/travel-map-maker">Try the map maker</a></strong>
</p>

<p align="center">
  <strong>English</strong> ·
  <a href="docs/bg/README.md">Български</a> ·
  <a href="docs/de/README.md">Deutsch</a> ·
  <a href="docs/es/README.md">Español</a> ·
  <a href="docs/fi/README.md">Suomi</a> ·
  <a href="docs/fr/README.md">Français</a> ·
  <a href="docs/it/README.md">Italiano</a> ·
  <a href="docs/ja/README.md">日本語</a> ·
  <a href="docs/ko/README.md">한국어</a> ·
  <a href="docs/pt/README.md">Português (Brasil)</a> ·
  <a href="docs/ru/README.md">Русский</a> ·
  <a href="docs/uk/README.md">Українська</a> ·
  <a href="docs/zh-Hans/README.md">简体中文</a>
</p>

<p align="center">
  <a href="PRIVACY.md">Privacy</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="SECURITY.md">Security</a>
</p>

## Features

Start with one place. Search for a country, region, city or airport in Atlas, or drop a pin anywhere. Choose a travel status, then add dates and notes if you like. You can record each return visit separately. You can start without an account or access to your photos.

| Mapsake | Features |
| --- | --- |
| 🌍 **Atlas** | Explore a globe or a flat map. Save your favorite filters, layers and zoom levels. |
| 🛂 **Passport** | Collect stamps, track countries and continents, and share a travel card. |
| ⏪ **Rewind** | Replay dated visits on a timeline and export a video. |
| 📷 **Maplight** | Turn photo locations into a map of the areas you’ve explored. |
| 🧭 **Movement** | Record routes and stops on iPhone or Apple Watch when you choose. |
| 📥 **[Imports](#bring-your-travel-history)** | Review places from geotagged photos, calendars, trip files and spreadsheets before saving. |
| 📝 **Destination lists** | Group saved places into lists in Next, then turn a list into a draft trip. |
| 📅 **Lived calendar** | Compare recorded and planned days by country and see how another stay would change your total. |
| 🗓️ **Trip planning** | Build a day-by-day itinerary with stops, notes, estimated costs and GPX routes. |
| 👥 **Friends** | Compare maps with friends or share selected parts of your map by link. |
| 🔐 **Remote AI Access · MCP** | Choose which travel data an assistant can read and which changes it can request. |
| 📍 **Offline access** | Search the bundled place database offline. SwiftData stores your trips on your device. Private iCloud sync is optional. |
| ⌚ **Apple Watch · Apple TV** | See quick totals on your wrist and browse synced trips on the big screen. |

Detailed map imagery and connected services need a network connection.

## Bring your travel history

- [Apple Photos](https://mapsake.app/travel-map-from-photos) or [Immich](https://mapsake.app/import-from-immich) — Map the places where you took photos.
- [Flighty](https://mapsake.app/import-from-flighty) — Add airports from a CSV flight log.
- [Been](https://mapsake.app/import-from-been) — Import visited countries, regions and cities from a text file.
- [Tripsy](https://mapsake.app/import-from-tripsy) — Add cities and countries from a ZIP backup.

[Browse all import guides](https://mapsake.app/import-travel-history)

Back up and restore your trips with JSON or HTML. Export places to CSV or Excel (`.xlsx`), share a PDF travel report, or save Mapsake’s files in a ZIP archive.

## Build from source

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-24659b?style=flat-square" alt="MIT"></a>
  <a href="Mapsake/Mapsake.xcodeproj"><img src="https://img.shields.io/badge/Swift-SwiftUI-e96437?style=flat-square" alt="Swift · SwiftUI"></a>
  <img src="https://img.shields.io/badge/Xcode-27.1%2B-1976c9?style=flat-square" alt="Xcode 27.1+">
</p>

**[Mapsake 1.24.0](https://github.com/swiftyspiffy/Mapsake/releases/tag/v1.24.0)** · Xcode 27.1+ · iOS / iPadOS 18.0+ · Mac Catalyst 26.3+ · watchOS 26.5+ · tvOS 26.5+

[Mapsake.xcodeproj](Mapsake/Mapsake.xcodeproj)

Open the project, let Swift Package Manager resolve dependencies and select the Mapsake scheme and an iPhone simulator. The place database is included.

```sh
xcodebuild -project Mapsake/Mapsake.xcodeproj \
  -scheme Mapsake -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build
```

For device builds, select a team, replace the example identifiers across all targets and entitlements, and register your own App Group, iCloud container and link domain. Hosted feedback, public links and remote assistant access are disabled in this checkout.

`org.example.Mapsake` · [App Groups & iCloud](Mapsake/Mapsake/Mapsake.entitlements)

Google Drive and Yandex Disk imports require your own OAuth clients. Register the reversed Google client ID in [Info.plist](Mapsake/Info.plist). New Google Calendar connections are limited to development and review builds.

[GoogleDriveConfig.swift](Mapsake/Mapsake/Services/GoogleDrive/GoogleDriveConfig.swift) · [YandexDiskOAuth.swift](Mapsake/Mapsake/Services/YandexDisk/YandexDiskOAuth.swift)

## How Mapsake works

- **[Offline place lookup](https://mapsake.app/blog/building-offline-travel-gazetteer)** — Mapsake matches photo coordinates to countries, regions and cities using a database on your device.
- **[Resumable photo imports](https://mapsake.app/blog/resumable-photo-imports-ios)** — Local checkpoints let an interrupted Apple Photos or Immich scan pick up where it left off.

## Tests

Use MapsakeBench for logic and UI tests on an iOS simulator and MapsakeTV for Apple TV tests. Run these checks from the repository root.

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

## Data and licenses

The original source is licensed under [MIT](LICENSE). Third-party code, geographic data and artwork retain their own terms. See the in-app credits and the notices below.

[Mapsake · Data and licenses](Mapsake/Mapsake/Features/Record/AttributionsView.swift) · [GeoNames](https://www.geonames.org/) · [Natural Earth](https://www.naturalearthdata.com/) · [OurAirports](https://ourairports.com/) · [Wikidata](https://www.wikidata.org/) · [OpenStreetMap © contributors · ODbL](https://www.openstreetmap.org/copyright)

[Third-party notices and regional flag credits](Mapsake/Mapsake/Resources/ThirdPartyNotices.txt)

[flag-icons](Mapsake/Vendor/flag-icons-LICENSE) · [SunCalc](Mapsake/Mapsake/Resources/SunCalc-LICENSE.txt) · [NFCPassportReader](Mapsake/Vendor/NFCPassportReader/LICENSE) · [Duo](ci/duo-simulator/LICENSE)
