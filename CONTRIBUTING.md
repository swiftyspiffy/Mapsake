# Contributing to Mapsake

<p align="center">
  <strong>English</strong> ·
  <a href="docs/bg/CONTRIBUTING.md">Български</a> ·
  <a href="docs/de/CONTRIBUTING.md">Deutsch</a> ·
  <a href="docs/es/CONTRIBUTING.md">Español</a> ·
  <a href="docs/fi/CONTRIBUTING.md">Suomi</a> ·
  <a href="docs/fr/CONTRIBUTING.md">Français</a> ·
  <a href="docs/it/CONTRIBUTING.md">Italiano</a> ·
  <a href="docs/ja/CONTRIBUTING.md">日本語</a> ·
  <a href="docs/ko/CONTRIBUTING.md">한국어</a> ·
  <a href="docs/pt/CONTRIBUTING.md">Português (Brasil)</a> ·
  <a href="docs/ru/CONTRIBUTING.md">Русский</a> ·
  <a href="docs/uk/CONTRIBUTING.md">Українська</a> ·
  <a href="docs/zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Privacy</a> · <a href="SECURITY.md">Security</a>
</p>

## Report a bug

Search existing issues first. Include your app version or commit, device, OS, steps to reproduce, expected result and actual result. Report privacy or security concerns privately.

Use fictional trips and small sample files. Remove names, location history, account details and photo metadata. Keep real backups and diagnostic archives private.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Security](SECURITY.md)

## Make a change

Fork the repository and branch from main. Discuss large changes in an issue first. Follow the build instructions in the README and keep signing and OAuth settings local.

Keep changes focused. Add a regression test for fixes. Use synthetic importer fixtures, cite sources for geographic corrections, update the generator inputs and preserve localization placeholders.

[Build from source](README.md) · [Features](Mapsake/Mapsake/Features) · [Models](Mapsake/Mapsake/Models) · [Services](Mapsake/Mapsake/Services) · [Fixtures](Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](tools/gazetteer)

## Before opening a pull request

Run the relevant tests. Check your commit for private configuration and remove sensitive values from all affected commits before pushing. Target main, link the issue and describe the change and tests. Use sample data in screenshots.

[MapsakeBenchTests](Mapsake/MapsakeBenchTests) · [MapsakeUITests](Mapsake/MapsakeUITests) · MapsakeTV

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

```sh
python3 .github/scripts/check_source.py
```

[Source guard](.github/workflows/manual-source-guard.yml)
