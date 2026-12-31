<p align="center">
  <img src="../../Mapsake/Mapsake/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="96">
</p>

<h1 align="center">Mapsake</h1>

<p align="center">
  <strong>Créez une carte de voyage privée à partir de vos photos.</strong><br>
  Mapsake est une application gratuite et open source pour suivre vos voyages sur iPhone, iPad et Mac.<br>
  Elle associe vos photos aux lieux directement sur votre appareil. Sans publicité, abonnement ni inscription.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6775122085?ct=github&amp;mt=8&amp;pt=119223713"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="Télécharger dans l’App Store" width="220"></a>
</p>

<p align="center">
  <a href="https://mapsake.app/fr">Site web</a> · <a href="#fonctionnalités">Fonctionnalités</a> · <a href="#compiler-le-projet">Compiler le projet</a>
</p>

<p align="center">
  <a href="../../screenshots/atlas.png"><img src="../../screenshots/atlas.png" alt="Atlas · Globe par statut de voyage" width="30%"></a>
  <a href="../../screenshots/passport.png"><img src="../../screenshots/passport.png" alt="Passport · Nombre de pays et de continents" width="30%"></a>
  <a href="../../screenshots/rewind.png"><img src="../../screenshots/rewind.png" alt="Rewind · Chronologie des visites sur la carte" width="30%"></a>
</p>

<p align="center"><em>Voyages fictifs dans Mapsake. Sélectionnez une capture pour l’agrandir.</em></p>

<p align="center">
  <strong><a href="https://mapsake.app/fr/rewind">Voir Rewind</a> · <a href="https://mapsake.app/fr/tools/travel-map-maker">Créer une carte</a></strong>
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <a href="../bg/README.md">Български</a> ·
  <a href="../de/README.md">Deutsch</a> ·
  <a href="../es/README.md">Español</a> ·
  <a href="../fi/README.md">Suomi</a> ·
  <strong>Français</strong> ·
  <a href="../it/README.md">Italiano</a> ·
  <a href="../ja/README.md">日本語</a> ·
  <a href="../ko/README.md">한국어</a> ·
  <a href="../pt/README.md">Português (Brasil)</a> ·
  <a href="../ru/README.md">Русский</a> ·
  <a href="../uk/README.md">Українська</a> ·
  <a href="../zh-Hans/README.md">简体中文</a>
</p>

<p align="center">
  <a href="PRIVACY.md">Confidentialité</a> · <a href="CONTRIBUTING.md">Contribuer</a> · <a href="SECURITY.md">Sécurité</a>
</p>

## Fonctionnalités

Commencez par un lieu. Cherchez un pays, une région, une ville ou un aéroport dans Atlas ou placez un repère. Choisissez un statut, puis ajoutez éventuellement des dates et des notes. Chaque visite peut être enregistrée séparément. Aucun compte ni accès aux photos requis.

| Mapsake | Fonctionnalités |
| --- | --- |
| 🌍 **Atlas** | Explorez le globe ou le planisphère. Enregistrez filtres, couches et niveaux de zoom. |
| 🛂 **Passport** | Collectionnez des tampons, comptez les pays et continents et partagez une carte de voyage. |
| ⏪ **Rewind** | Revivez vos visites datées sur une frise chronologique et exportez une vidéo. |
| 📷 **Maplight** | Visualisez les zones explorées à partir des lieux de prise de vue de vos photos. |
| 🧭 **Movement** | Enregistrez à la demande trajets et arrêts sur iPhone ou Apple Watch. |
| 📥 **[Importation](#importez-votre-historique-de-voyages)** | Vérifiez les lieux issus de photos géolocalisées, calendriers, fichiers de voyage et feuilles de calcul avant de les enregistrer. |
| 📝 **Listes de destinations** | Dans « Prochain », regroupez vos lieux enregistrés en listes et créez un projet de voyage à partir d’une liste. |
| 📅 **Calendrier de résidence** | Comparez les jours passés et prévus par pays et voyez comment un autre séjour modifierait le total. |
| 🗓️ **Planification** | Organisez chaque journée avec étapes, notes, coûts estimés et itinéraires GPX. |
| 👥 **Amis** | Comparez vos cartes entre amis ou partagez certaines sections par lien. |
| 🔐 **Remote AI Access · MCP** | Choisissez les données qu’un assistant peut lire et les modifications qu’il peut demander. |
| 📍 **Hors ligne** | Recherchez des lieux dans la base intégrée. SwiftData stocke les voyages sur votre appareil. La synchronisation iCloud privée est facultative. |
| ⌚ **Apple Watch · Apple TV** | Consultez vos totaux au poignet et explorez les voyages synchronisés sur grand écran. |

Les fonds de carte détaillés et les services connectés nécessitent un accès réseau.

## Importez votre historique de voyages

- [Apple Photos](https://mapsake.app/fr/travel-map-from-photos) ou [Immich](https://mapsake.app/fr/import-from-immich) — Affichez sur la carte les lieux où vous avez pris vos photos.
- [Flighty](https://mapsake.app/fr/import-from-flighty) — Ajoutez les aéroports à partir de votre carnet de vol (CSV).
- [Been](https://mapsake.app/fr/import-from-been) — Importez les pays, régions et villes visités depuis un fichier texte.
- [Tripsy](https://mapsake.app/fr/import-from-tripsy) — Ajoutez les villes et les pays à partir d’une sauvegarde ZIP.

[Consulter tous les guides d’importation](https://mapsake.app/fr/import-travel-history)

Sauvegardez et restaurez vos voyages au format JSON ou HTML. Exportez vos lieux au format CSV ou Excel (`.xlsx`), partagez un récit de voyage en PDF ou conservez les fichiers de Mapsake dans une archive ZIP.

## Compiler le projet

<p align="center">
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/license-MIT-24659b?style=flat-square" alt="MIT"></a>
  <a href="../../Mapsake/Mapsake.xcodeproj"><img src="https://img.shields.io/badge/Swift-SwiftUI-e96437?style=flat-square" alt="Swift · SwiftUI"></a>
  <img src="https://img.shields.io/badge/Xcode-27.1%2B-1976c9?style=flat-square" alt="Xcode 27.1+">
</p>

**[Mapsake 1.24.0](https://github.com/swiftyspiffy/Mapsake/releases/tag/v1.24.0)** · Xcode 27.1+ · iOS / iPadOS 18.0+ · Mac Catalyst 26.3+ · watchOS 26.5+ · tvOS 26.5+

[Mapsake.xcodeproj](../../Mapsake/Mapsake.xcodeproj)

Ouvrez le projet, laissez Swift Package Manager résoudre les dépendances et choisissez le schéma Mapsake et un simulateur d’iPhone. La base de lieux est incluse.

```sh
xcodebuild -project Mapsake/Mapsake.xcodeproj \
  -scheme Mapsake -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build
```

Pour un appareil physique, choisissez une équipe, remplacez les identifiants d’exemple dans toutes les cibles et autorisations et enregistrez vos propres groupe d’apps, conteneur iCloud et domaine de liens. Les retours hébergés, liens publics et accès distant des assistants sont désactivés dans cette copie.

`org.example.Mapsake` · [App Groups & iCloud](../../Mapsake/Mapsake/Mapsake.entitlements)

Les imports cloud nécessitent vos propres clients OAuth. Inscrivez l’identifiant client Google inversé dans [Info.plist](../../Mapsake/Info.plist). Les nouvelles connexions à Google Agenda sont réservées aux versions de développement et de validation.

[GoogleDriveConfig.swift](../../Mapsake/Mapsake/Services/GoogleDrive/GoogleDriveConfig.swift) · [YandexDiskOAuth.swift](../../Mapsake/Mapsake/Services/YandexDisk/YandexDiskOAuth.swift)

## Comment fonctionne Mapsake

- **[Identification des lieux hors ligne](https://mapsake.app/fr/blog/building-offline-travel-gazetteer)** — Mapsake associe les coordonnées de vos photos à des pays, régions et villes grâce à une base de données sur votre appareil.
- **[Reprise de l’importation de photos (en anglais)](https://mapsake.app/fr/blog/resumable-photo-imports-ios)** — Mapsake enregistre la progression sur votre appareil pour reprendre l’analyse de votre photothèque Apple Photos ou Immich là où elle s’est arrêtée.

## Tests

Utilisez MapsakeBench pour les tests de logique et d’interface sur simulateur iOS et MapsakeTV pour Apple TV. Exécutez ces commandes à la racine du dépôt.

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

## Données et licences

Le code original est sous licence [MIT](../../LICENSE). Les composants, données géographiques et illustrations de tiers restent soumis à leurs conditions. Consultez les crédits dans l’app et les notices ci-dessous.

[Mapsake · Données et licences](../../Mapsake/Mapsake/Features/Record/AttributionsView.swift) · [GeoNames](https://www.geonames.org/) · [Natural Earth](https://www.naturalearthdata.com/) · [OurAirports](https://ourairports.com/) · [Wikidata](https://www.wikidata.org/) · [OpenStreetMap © contributors · ODbL](https://www.openstreetmap.org/copyright)

[Mentions légales des tiers et crédits des drapeaux régionaux](../../Mapsake/Mapsake/Resources/ThirdPartyNotices.txt)

[flag-icons](../../Mapsake/Vendor/flag-icons-LICENSE) · [SunCalc](../../Mapsake/Mapsake/Resources/SunCalc-LICENSE.txt) · [NFCPassportReader](../../Mapsake/Vendor/NFCPassportReader/LICENSE) · [Duo](../../ci/duo-simulator/LICENSE)
