# Osallistu Mapsaken kehittämiseen

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
  <a href="../es/CONTRIBUTING.md">Español</a> ·
  <strong>Suomi</strong> ·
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
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Tietosuoja</a> · <a href="SECURITY.md">Tietoturva</a>
</p>

## Ilmoita virheestä

Tarkista aiemmat ilmoitukset. Kerro versio tai commit, laite, käyttöjärjestelmä, toistovaiheet sekä odotettu ja todellinen tulos. Ilmoita tietosuoja- ja tietoturvaongelmista yksityisesti.

Käytä kuvitteellisia matkoja ja pieniä esimerkkitiedostoja. Poista nimet, sijaintihistoria, tilitiedot ja kuvien metatiedot. Säilytä oikeat varmuuskopiot ja diagnostiikka-arkistot yksityisinä.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Tietoturva](SECURITY.md)

## Tee muutos

Tee oma kopio ja luo haara main-haarasta. Keskustele isoista muutoksista ensin. Noudata käännösohjeita ja säilytä allekirjoitus- ja OAuth-asetukset paikallisesti.

Rajaa muutos yhteen asiaan. Lisää korjaukselle regressiotesti. Käytä keksittyjä tuontitietoja, kerro paikkatietokorjausten lähteet, päivitä generaattorin syötteet ja säilytä käännösten paikkamerkit.

[Kääntäminen lähdekoodista](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Ennen muutospyyntöä

Suorita tarvittavat testit. Poista yksityiset asetukset kaikista muutoksen sisältävistä commiteista ennen lähettämistä. Kohdista pyyntö main-haaraan, linkitä ilmoitus ja kuvaile muutokset ja testit. Käytä kuvakaappauksissa esimerkkitietoja.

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
