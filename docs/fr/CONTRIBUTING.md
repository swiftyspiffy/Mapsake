# Contribuer à Mapsake

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
  <a href="../es/CONTRIBUTING.md">Español</a> ·
  <a href="../fi/CONTRIBUTING.md">Suomi</a> ·
  <strong>Français</strong> ·
  <a href="../it/CONTRIBUTING.md">Italiano</a> ·
  <a href="../ja/CONTRIBUTING.md">日本語</a> ·
  <a href="../ko/CONTRIBUTING.md">한국어</a> ·
  <a href="../pt/CONTRIBUTING.md">Português (Brasil)</a> ·
  <a href="../ru/CONTRIBUTING.md">Русский</a> ·
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Confidentialité</a> · <a href="SECURITY.md">Sécurité</a>
</p>

## Signaler un bug

Consultez les tickets existants. Précisez la version ou le commit, l’appareil, le système, les étapes et les résultats attendu et obtenu. Signalez les problèmes de sécurité ou de confidentialité en privé.

Utilisez des voyages fictifs et de petits exemples. Retirez noms, historique de localisation, données de compte et métadonnées des photos. Gardez vos sauvegardes réelles et archives de diagnostic privées.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Sécurité](SECURITY.md)

## Proposer un changement

Créez un fork puis une branche à partir de main. Discutez d’abord des changements importants dans un ticket. Suivez le guide de compilation et gardez vos réglages de signature et OAuth en local.

Limitez chaque modification à un objectif. Ajoutez un test de régression. Utilisez des exemples fictifs pour les imports, citez les sources des corrections géographiques, modifiez les entrées du générateur et préservez les variables des traductions.

[Compiler le projet](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Avant d’ouvrir une pull request

Lancez les tests pertinents. Vérifiez tous les commits concernés et retirez les données privées avant l’envoi. Ciblez main, liez le ticket et décrivez le changement et les tests. Utilisez des données fictives pour les captures.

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
