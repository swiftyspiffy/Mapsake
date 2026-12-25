# Долучитися до розробки Mapsake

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
  <a href="../ru/CONTRIBUTING.md">Русский</a> ·
  <strong>Українська</strong> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Конфіденційність</a> · <a href="SECURITY.md">Безпека</a>
</p>

## Повідомити про помилку

Перегляньте наявні завдання. Зазначте версію чи коміт, пристрій, ОС, кроки відтворення, очікуваний і фактичний результат. Про проблеми конфіденційності й безпеки повідомляйте приватно.

Використовуйте вигадані подорожі та невеликі приклади. Вилучіть імена, історію місць, дані акаунтів і метадані фото. Не публікуйте справжні резервні копії та діагностичні архіви.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Безпека](SECURITY.md)

## Внести зміни

Створіть форк і гілку від main. Спочатку обговоріть великі зміни в завданні. Дотримуйтеся інструкцій зі збирання, зберігайте параметри підпису й OAuth локально.

Зосередьтеся на одному завданні. Додайте регресійний тест. Використовуйте штучні приклади імпорту, вкажіть джерела географічних виправлень, оновіть дані генератора й збережіть заповнювачі в перекладах.

[Збирання з вихідного коду](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Перед запитом на злиття

Виконайте відповідні тести. Перед надсиланням вилучіть приватні значення з усіх відповідних комітів. Виберіть main, додайте посилання на завдання, опишіть зміни й тести. Для знімків використовуйте приклади.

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
