# Contribuir a Mapsake

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
  <strong>Español</strong> ·
  <a href="../fi/CONTRIBUTING.md">Suomi</a> ·
  <a href="../fr/CONTRIBUTING.md">Français</a> ·
  <a href="../it/CONTRIBUTING.md">Italiano</a> ·
  <a href="../ja/CONTRIBUTING.md">日本語</a> ·
  <a href="../ko/CONTRIBUTING.md">한국어</a> ·
  <a href="../pt/CONTRIBUTING.md">Português (Brasil)</a> ·
  <a href="../ru/CONTRIBUTING.md">Русский</a> ·
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Privacidad</a> · <a href="SECURITY.md">Seguridad</a>
</p>

## Informar de un error

Busca primero en las incidencias. Indica versión o commit, dispositivo, sistema, pasos, resultado esperado y resultado real. Comunica en privado los problemas de privacidad o seguridad.

Usa viajes ficticios y archivos pequeños de ejemplo. Elimina nombres, historial de ubicaciones, datos de cuentas y metadatos de fotos. Mantén privadas las copias reales y los archivos de diagnóstico.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Seguridad](SECURITY.md)

## Hacer un cambio

Crea un fork y una rama desde main. Comenta los cambios grandes en una incidencia. Sigue la guía de compilación y conserva localmente los ajustes de firma y OAuth.

Limita cada cambio a un objetivo. Añade una prueba de regresión. Usa datos ficticios en importaciones, cita las fuentes de correcciones geográficas, actualiza los datos del generador y conserva los marcadores de traducción.

[Compilar desde el código fuente](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Antes de abrir una solicitud de incorporación

Ejecuta las pruebas pertinentes. Revisa los commits y elimina los valores privados de todos los afectados antes de enviarlos. Dirige la solicitud a main, enlaza la incidencia y explica los cambios y pruebas. Usa datos de ejemplo en las capturas.

[MapsakeBenchTests](../../Mapsake/MapsakeBenchTests) · [MapsakeUITests](../../Mapsake/MapsakeUITests) · MapsakeTV

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

```sh
python3 .github/scripts/check_source.py
```

[Source guard](../../.github/workflows/manual-source-guard.yml)
