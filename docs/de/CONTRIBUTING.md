# Zu Mapsake beitragen

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <strong>Deutsch</strong> ·
  <a href="../es/CONTRIBUTING.md">Español</a> ·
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
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Datenschutz</a> · <a href="SECURITY.md">Sicherheit</a>
</p>

## Fehler melden

Suche zuerst in den Issues. Nenne Version oder Commit, Gerät, Betriebssystem, Schritte, erwartetes und tatsächliches Ergebnis. Melde Datenschutz- und Sicherheitsprobleme vertraulich.

Nutze erfundene Reisen und kleine Beispieldateien. Entferne Namen, Standortverlauf, Kontodaten und Fotometadaten. Behalte echte Sicherungen und Diagnosearchive für dich.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Sicherheit](SECURITY.md)

## Änderungen vornehmen

Erstelle einen Fork und einen Branch von main. Besprich größere Änderungen zuerst in einem Issue. Folge der Bauanleitung und behalte Signatur- und OAuth-Einstellungen lokal.

Beschränke die Änderung auf ein Thema. Ergänze einen Regressionstest. Nutze künstliche Importdaten, belege Geokorrekturen, aktualisiere die Eingaben des Generators und erhalte die Platzhalter in Übersetzungen.

[Aus dem Quellcode bauen](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Vor dem Pull Request

Führe die passenden Tests aus. Prüfe vor dem Push alle betroffenen Commits auf private Konfiguration und entferne sensible Werte. Richte den Pull Request an main, verlinke das Issue und beschreibe Änderung und Tests. Nutze Beispieldaten für Screenshots.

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
