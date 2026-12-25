# Принос към Mapsake

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <strong>Български</strong> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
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
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Поверителност</a> · <a href="SECURITY.md">Сигурност</a>
</p>

## Сигнал за грешка

Провери съществуващите сигнали. Посочи версия или комит, устройство, операционна система, стъпки, очакван и действителен резултат. Съобщавай поверително за проблеми със сигурността или личните данни.

Използвай измислени пътувания и малки примерни файлове. Премахни имена, история на местоположенията, данни за профили и метаданни на снимки. Пази истинските резервни копия и диагностични архиви в тайна.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Сигурност](SECURITY.md)

## Предлагане на промяна

Направи свое копие и създай клон от main. Обсъди големите промени предварително. Следвай указанията за компилиране и пази настройките за подписване и OAuth локално.

Съсредоточи се върху една промяна. Добави регресионен тест. Използвай примерни данни за импортиране, посочи източниците на географските поправки, обнови входните данни на генератора и запази заместителите в преводите.

[Компилиране от изходния код](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Преди заявка за сливане

Изпълни подходящите тестове. Премахни личните настройки от всички засегнати комити преди изпращане. Насочи заявката към main, добави връзка към сигнала и опиши промяната и тестовете. Използвай примерни данни в екранните снимки.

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
