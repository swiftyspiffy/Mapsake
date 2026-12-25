# Участие в разработке Mapsake

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
  <a href="../es/CONTRIBUTING.md">Español</a> ·
  <a href="../fi/CONTRIBUTING.md">Suomi</a> ·
  <a href="../fr/CONTRIBUTING.md">Français</a> ·
  <a href="../it/CONTRIBUTING.md">Italiano</a> ·
  <a href="../ja/CONTRIBUTING.md">日本語</a> ·
  <a href="../ko/CONTRIBUTING.md">한국어</a> ·
  <a href="../pt/CONTRIBUTING.md">Português (Brasil)</a> ·
  <strong>Русский</strong> ·
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Конфиденциальность</a> · <a href="SECURITY.md">Безопасность</a>
</p>

## Сообщить об ошибке

Проверьте имеющиеся задачи. Укажите версию или коммит, устройство, ОС, шаги воспроизведения, ожидаемый и фактический результат. О проблемах конфиденциальности и безопасности сообщайте лично.

Используйте вымышленные поездки и небольшие примеры. Удалите имена, историю мест, данные аккаунтов и метаданные фото. Не публикуйте реальные резервные копии и диагностические архивы.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Безопасность](SECURITY.md)

## Внести изменение

Сделайте форк и создайте ветку от main. Крупные изменения сначала обсудите в задаче. Следуйте инструкции по сборке и храните настройки подписи и OAuth локально.

Ограничьтесь одной задачей. Добавьте регрессионный тест. Используйте синтетические данные для импорта, укажите источники географических исправлений, обновите входные данные генератора и сохраняйте подстановки в переводах.

[Сборка из исходного кода](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Перед отправкой запроса на слияние

Выполните нужные тесты. До отправки удалите закрытые данные из всех затронутых коммитов. Укажите main, ссылку на задачу, опишите изменение и тесты. На снимках используйте примеры.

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
