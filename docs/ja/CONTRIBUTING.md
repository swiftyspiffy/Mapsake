# Mapsake の開発に参加する

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
  <a href="../es/CONTRIBUTING.md">Español</a> ·
  <a href="../fi/CONTRIBUTING.md">Suomi</a> ·
  <a href="../fr/CONTRIBUTING.md">Français</a> ·
  <a href="../it/CONTRIBUTING.md">Italiano</a> ·
  <strong>日本語</strong> ·
  <a href="../ko/CONTRIBUTING.md">한국어</a> ·
  <a href="../pt/CONTRIBUTING.md">Português (Brasil)</a> ·
  <a href="../ru/CONTRIBUTING.md">Русский</a> ·
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">プライバシー</a> · <a href="SECURITY.md">セキュリティ</a>
</p>

## 不具合の報告

既存の Issue を確認し、バージョンまたはコミット、端末、OS、再現手順、期待した結果と実際の結果を記載します。プライバシーやセキュリティの問題は非公開で報告してください。

架空の旅行と小さなサンプルを使用します。氏名、位置履歴、アカウント情報、写真のメタデータを削除し、実際のバックアップや診断アーカイブは公開しないでください。

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [セキュリティ](SECURITY.md)

## 変更の手順

フォークして main からブランチを作成します。大きな変更は先に Issue で相談し、ビルド手順に従ってください。署名と OAuth の設定はローカルに保ちます。

変更の目的を絞り、修正には回帰テストを追加します。読み込みには架空のデータを使い、地理情報の修正では出典を示して生成元を更新します。翻訳ではプレースホルダーを維持してください。

[ソースからビルドする](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## プルリクエストの前に

関連テストを実行します。プッシュ前に全対象コミットから非公開設定を取り除いてください。main 宛てに Issue をリンクし、変更とテストを説明します。画面例には架空のデータを使います。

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
