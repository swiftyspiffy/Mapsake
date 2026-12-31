<p align="center">
  <img src="../../Mapsake/Mapsake/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="96">
</p>

<h1 align="center">Mapsake</h1>

<p align="center">
  <strong>Convierte tus fotos en un mapa de viajes privado.</strong><br>
  Mapsake es una app gratuita y de código abierto para registrar tus viajes en iPhone, iPad y Mac.<br>
  La app identifica los lugares de tus fotos en tu propio dispositivo. Sin anuncios, suscripciones ni registro.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6775122085?ct=github&amp;mt=8&amp;pt=119223713"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="Descargar en el App Store" width="220"></a>
</p>

<p align="center">
  <a href="https://mapsake.app/es">Sitio web</a> · <a href="#funciones">Funciones</a> · <a href="#compilar-desde-el-código-fuente">Compilar desde el código fuente</a>
</p>

<p align="center">
  <a href="../../screenshots/atlas.png"><img src="../../screenshots/atlas.png" alt="Atlas · Globo por estado del viaje" width="30%"></a>
  <a href="../../screenshots/passport.png"><img src="../../screenshots/passport.png" alt="Passport · Totales de países y continentes" width="30%"></a>
  <a href="../../screenshots/rewind.png"><img src="../../screenshots/rewind.png" alt="Rewind · Cronología de visitas en el mapa" width="30%"></a>
</p>

<p align="center"><em>Viajes de ejemplo en Mapsake. Selecciona una captura para ampliarla.</em></p>

<p align="center">
  <strong><a href="https://mapsake.app/es/rewind">Ver Rewind</a> · <a href="https://mapsake.app/es/tools/travel-map-maker">Crear un mapa</a></strong>
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <a href="../bg/README.md">Български</a> ·
  <a href="../de/README.md">Deutsch</a> ·
  <strong>Español</strong> ·
  <a href="../fi/README.md">Suomi</a> ·
  <a href="../fr/README.md">Français</a> ·
  <a href="../it/README.md">Italiano</a> ·
  <a href="../ja/README.md">日本語</a> ·
  <a href="../ko/README.md">한국어</a> ·
  <a href="../pt/README.md">Português (Brasil)</a> ·
  <a href="../ru/README.md">Русский</a> ·
  <a href="../uk/README.md">Українська</a> ·
  <a href="../zh-Hans/README.md">简体中文</a>
</p>

<p align="center">
  <a href="PRIVACY.md">Privacidad</a> · <a href="CONTRIBUTING.md">Contribuir</a> · <a href="SECURITY.md">Seguridad</a>
</p>

## Funciones

Empieza por un lugar. Busca un país, una región, una ciudad o un aeropuerto en Atlas o coloca un marcador. Elige un estado y añade fechas y notas si quieres. Puedes registrar cada visita por separado. No necesitas cuenta ni acceso a tus fotos.

| Mapsake | Funciones |
| --- | --- |
| 🌍 **Atlas** | Explora el globo o el mapa plano. Guarda filtros, capas y niveles de zoom. |
| 🛂 **Passport** | Colecciona sellos, cuenta países y continentes y comparte una tarjeta de viaje. |
| ⏪ **Rewind** | Reproduce las visitas con fecha en una cronología y exporta un vídeo. |
| 📷 **Maplight** | Convierte las ubicaciones de tus fotos en un mapa de las zonas exploradas. |
| 🧭 **Movement** | Graba rutas y paradas en iPhone o Apple Watch cuando quieras. |
| 📥 **[Importación](#importa-tu-historial-de-viajes)** | Revisa lugares de fotos geolocalizadas, calendarios, archivos de viaje y hojas de cálculo antes de guardarlos. |
| 📝 **Listas de destinos** | Agrupa los lugares guardados en listas en «Próximo» y convierte una lista en un borrador de viaje. |
| 📅 **Calendario de residencia** | Compara los días registrados y previstos por país y comprueba cómo cambiaría el total con otra estancia. |
| 🗓️ **Planificación** | Organiza cada día con paradas, notas, costes estimados y rutas GPX. |
| 👥 **Amigos** | Compara mapas con amigos o comparte secciones del tuyo mediante un enlace. |
| 🔐 **Remote AI Access · MCP** | Elige qué datos puede leer un asistente y qué cambios puede solicitar. |
| 📍 **Sin conexión** | Busca en la base de lugares incluida. SwiftData guarda los viajes en tu dispositivo. La sincronización privada con iCloud es opcional. |
| ⌚ **Apple Watch · Apple TV** | Consulta los totales en tu muñeca y explora los viajes sincronizados en pantalla grande. |

Las imágenes detalladas y los servicios conectados requieren conexión.

## Importa tu historial de viajes

- [Apple Photos](https://mapsake.app/es/travel-map-from-photos) o [Immich](https://mapsake.app/es/import-from-immich) — Muestra en el mapa dónde tomaste tus fotos.
- [Flighty](https://mapsake.app/es/import-from-flighty) — Añade aeropuertos desde tu registro de vuelos (CSV).
- [Been](https://mapsake.app/es/import-from-been) — Importa los países, regiones y ciudades que has visitado desde un archivo de texto.
- [Tripsy](https://mapsake.app/es/import-from-tripsy) — Añade ciudades y países desde una copia de seguridad en formato ZIP.

[Ver todas las guías de importación](https://mapsake.app/es/import-travel-history)

Usa JSON o HTML para crear y restaurar copias de seguridad de tus viajes. Exporta lugares a CSV o Excel (`.xlsx`), comparte un informe de viajes en PDF o guarda los archivos de Mapsake en un ZIP.

## Compilar desde el código fuente

<p align="center">
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/license-MIT-24659b?style=flat-square" alt="MIT"></a>
  <a href="../../Mapsake/Mapsake.xcodeproj"><img src="https://img.shields.io/badge/Swift-SwiftUI-e96437?style=flat-square" alt="Swift · SwiftUI"></a>
  <img src="https://img.shields.io/badge/Xcode-27.1%2B-1976c9?style=flat-square" alt="Xcode 27.1+">
</p>

**[Mapsake 1.24.0](https://github.com/swiftyspiffy/Mapsake/releases/tag/v1.24.0)** · Xcode 27.1+ · iOS / iPadOS 18.0+ · Mac Catalyst 26.3+ · watchOS 26.5+ · tvOS 26.5+

[Mapsake.xcodeproj](../../Mapsake/Mapsake.xcodeproj)

Abre el proyecto, deja que Swift Package Manager resuelva las dependencias y elige el esquema Mapsake y un simulador de iPhone. Se incluye la base de datos de lugares.

```sh
xcodebuild -project Mapsake/Mapsake.xcodeproj \
  -scheme Mapsake -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build
```

Para dispositivos físicos, selecciona un equipo, sustituye los identificadores de ejemplo en todos los destinos y permisos y registra tu propio App Group, contenedor de iCloud y dominio de enlaces. Los comentarios alojados, los enlaces públicos y el acceso remoto de asistentes están desactivados en esta copia.

`org.example.Mapsake` · [App Groups & iCloud](../../Mapsake/Mapsake/Mapsake.entitlements)

Las importaciones de la nube requieren clientes OAuth propios. Registra el ID de cliente de Google invertido en [Info.plist](../../Mapsake/Info.plist). Las nuevas conexiones a Google Calendar se limitan a versiones de desarrollo y revisión.

[GoogleDriveConfig.swift](../../Mapsake/Mapsake/Services/GoogleDrive/GoogleDriveConfig.swift) · [YandexDiskOAuth.swift](../../Mapsake/Mapsake/Services/YandexDisk/YandexDiskOAuth.swift)

## Cómo funciona Mapsake

- **[Identificación de lugares sin conexión](https://mapsake.app/es/blog/building-offline-travel-gazetteer)** — Mapsake usa una base de datos en tu dispositivo para asociar las coordenadas de tus fotos con países, regiones y ciudades.
- **[Cómo reanudar la importación de fotos (en inglés)](https://mapsake.app/es/blog/resumable-photo-imports-ios)** — Mapsake guarda el progreso en tu dispositivo para retomar el análisis de Apple Photos o Immich donde se interrumpió.

## Pruebas

Usa MapsakeBench para las pruebas de lógica e interfaz en un simulador de iOS y MapsakeTV para Apple TV. Ejecuta estas comprobaciones desde la raíz del repositorio.

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

## Datos y licencias

El código original tiene licencia [MIT](../../LICENSE). El código, los datos geográficos y las ilustraciones de terceros conservan sus propias condiciones. Consulta los créditos de la app y los avisos siguientes.

[Mapsake · Datos y licencias](../../Mapsake/Mapsake/Features/Record/AttributionsView.swift) · [GeoNames](https://www.geonames.org/) · [Natural Earth](https://www.naturalearthdata.com/) · [OurAirports](https://ourairports.com/) · [Wikidata](https://www.wikidata.org/) · [OpenStreetMap © contributors · ODbL](https://www.openstreetmap.org/copyright)

[Avisos de terceros y créditos de las banderas regionales](../../Mapsake/Mapsake/Resources/ThirdPartyNotices.txt)

[flag-icons](../../Mapsake/Vendor/flag-icons-LICENSE) · [SunCalc](../../Mapsake/Mapsake/Resources/SunCalc-LICENSE.txt) · [NFCPassportReader](../../Mapsake/Vendor/NFCPassportReader/LICENSE) · [Duo](../../ci/duo-simulator/LICENSE)
