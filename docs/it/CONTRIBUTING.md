# Contribuire a Mapsake

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
  <a href="../es/CONTRIBUTING.md">Español</a> ·
  <a href="../fi/CONTRIBUTING.md">Suomi</a> ·
  <a href="../fr/CONTRIBUTING.md">Français</a> ·
  <strong>Italiano</strong> ·
  <a href="../ja/CONTRIBUTING.md">日本語</a> ·
  <a href="../ko/CONTRIBUTING.md">한국어</a> ·
  <a href="../pt/CONTRIBUTING.md">Português (Brasil)</a> ·
  <a href="../ru/CONTRIBUTING.md">Русский</a> ·
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Privacy</a> · <a href="SECURITY.md">Sicurezza</a>
</p>

## Segnalare un errore

Cerca tra le segnalazioni esistenti. Indica versione o commit, dispositivo, sistema, passaggi, risultato previsto ed effettivo. Segnala in privato i problemi di privacy o sicurezza.

Usa viaggi fittizi e piccoli file di esempio. Elimina nomi, cronologia delle posizioni, dati degli account e metadati delle foto. Mantieni privati backup reali e archivi diagnostici.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Sicurezza](SECURITY.md)

## Apportare una modifica

Crea un fork e un ramo da main. Discuti prima le modifiche estese in una segnalazione. Segui la guida alla compilazione e conserva in locale le impostazioni di firma e OAuth.

Concentrati su un cambiamento. Aggiungi un test di regressione per le correzioni. Usa esempi fittizi per le importazioni, cita le fonti geografiche, aggiorna gli input del generatore e preserva i segnaposto delle traduzioni.

[Compilare il progetto](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Prima di aprire una pull request

Esegui i test pertinenti. Controlla i commit interessati ed elimina i valori privati prima dell’invio. Scegli main, collega la segnalazione e descrivi modifiche e test. Usa dati di esempio nelle schermate.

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
