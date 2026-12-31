<p align="center">
  <img src="../../Mapsake/Mapsake/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="96">
</p>

<h1 align="center">Mapsake</h1>

<p align="center">
  <strong>写真から自分だけの旅行マップを作ろう。</strong><br>
  Mapsake は iPhone、iPad、Mac で旅を記録できる無料のオープンソースアプリです。<br>
  写真と場所の照合は端末上で行います。広告はなく、サブスクリプションも会員登録も不要です。
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6775122085?ct=github&amp;mt=8&amp;pt=119223713"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="App Storeでダウンロード" width="220"></a>
</p>

<p align="center">
  <a href="https://mapsake.app/ja">公式サイト</a> · <a href="#主な機能">主な機能</a> · <a href="#ソースからビルドする">ソースからビルドする</a>
</p>

<p align="center">
  <a href="../../screenshots/atlas.png"><img src="../../screenshots/atlas.png" alt="Atlas · 旅の状態で色分けした地球儀" width="30%"></a>
  <a href="../../screenshots/passport.png"><img src="../../screenshots/passport.png" alt="Passport · 国と大陸の合計" width="30%"></a>
  <a href="../../screenshots/rewind.png"><img src="../../screenshots/rewind.png" alt="Rewind · 世界地図上の訪問履歴" width="30%"></a>
</p>

<p align="center"><em>Mapsake のサンプル旅行。画像を選ぶと拡大できます。</em></p>

<p align="center">
  <strong><a href="https://mapsake.app/ja/rewind">Rewind を見る</a> · <a href="https://mapsake.app/ja/tools/travel-map-maker">地図を作ってみる</a></strong>
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <a href="../bg/README.md">Български</a> ·
  <a href="../de/README.md">Deutsch</a> ·
  <a href="../es/README.md">Español</a> ·
  <a href="../fi/README.md">Suomi</a> ·
  <a href="../fr/README.md">Français</a> ·
  <a href="../it/README.md">Italiano</a> ·
  <strong>日本語</strong> ·
  <a href="../ko/README.md">한국어</a> ·
  <a href="../pt/README.md">Português (Brasil)</a> ·
  <a href="../ru/README.md">Русский</a> ·
  <a href="../uk/README.md">Українська</a> ·
  <a href="../zh-Hans/README.md">简体中文</a>
</p>

<p align="center">
  <a href="PRIVACY.md">プライバシー</a> · <a href="CONTRIBUTING.md">開発への参加</a> · <a href="SECURITY.md">セキュリティ</a>
</p>

## 主な機能

まずは1か所から。Atlas で国、地域、都市、空港を検索するか、地図にピンを置きます。旅のステータスを選び、必要に応じて日付やメモを追加します。再訪も個別に記録できます。アカウントや写真へのアクセスは不要です。

| Mapsake | 主な機能 |
| --- | --- |
| 🌍 **Atlas** | 地球儀と平面地図を切り替え、フィルタ、レイヤー、ズームを保存できます。 |
| 🛂 **Passport** | スタンプを集め、国や大陸の数を確認し、旅のカードを共有できます。 |
| ⏪ **Rewind** | 日付のある訪問を時系列で再生し、動画に書き出せます。 |
| 📷 **Maplight** | 写真の撮影場所から探索したエリアを地図に表示できます。 |
| 🧭 **Movement** | 必要なときに iPhone や Apple Watch でルートと立ち寄り先を記録できます。 |
| 📥 **[読み込み](#これまでの旅行記録を読み込む)** | 位置情報付き写真、カレンダー、旅行ファイル、表計算シートから取得した場所を保存前に確認できます。 |
| 📝 **行き先リスト** | 「次」で保存した場所をリストにまとめ、リストから旅行の下書きを作成できます。 |
| 📅 **居住カレンダー** | 国ごとに実際の滞在日数と予定日数を比較し、次の滞在で合計がどう変わるか確認できます。 |
| 🗓️ **旅行計画** | 立ち寄り先、メモ、概算費用、GPX ルートを使って日ごとの予定を作れます。 |
| 👥 **友達** | 友達と地図を比較したり、選んだ部分をリンクで共有したりできます。 |
| 🔐 **Remote AI Access · MCP** | アシスタントが読める旅行データと要求できる変更を選べます。 |
| 📍 **オフライン** | 内蔵データベースから場所を検索できます。旅の記録は SwiftData で端末に保存され、iCloud の非公開同期は任意です。 |
| ⌚ **Apple Watch · Apple TV** | 手元で集計を確認し、同期済みの旅を大画面で楽しめます。 |

詳細な地図画像と連携サービスにはネットワーク接続が必要です。

## これまでの旅行記録を読み込む

- [Apple Photos](https://mapsake.app/ja/travel-map-from-photos) または [Immich](https://mapsake.app/ja/import-from-immich) の写真の撮影場所を地図に表示できます。
- [Flighty](https://mapsake.app/ja/import-from-flighty) のフライト履歴（CSV）から空港を追加できます。
- [Been](https://mapsake.app/ja/import-from-been) のテキストファイルから、訪れた国、地域、都市を読み込めます。
- [Tripsy](https://mapsake.app/ja/import-from-tripsy) の ZIP バックアップから都市や国を追加できます。

[読み込みガイドの一覧を見る](https://mapsake.app/ja/import-travel-history)

旅行記録のバックアップと復元には JSON または HTML を使えます。場所の一覧を CSV や Excel（`.xlsx`）に書き出したり、旅行レポートを PDF で共有したり、Mapsake のファイルを ZIP 形式で保存したりできます。

## ソースからビルドする

<p align="center">
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/license-MIT-24659b?style=flat-square" alt="MIT"></a>
  <a href="../../Mapsake/Mapsake.xcodeproj"><img src="https://img.shields.io/badge/Swift-SwiftUI-e96437?style=flat-square" alt="Swift · SwiftUI"></a>
  <img src="https://img.shields.io/badge/Xcode-27.1%2B-1976c9?style=flat-square" alt="Xcode 27.1+">
</p>

**[Mapsake 1.24.0](https://github.com/swiftyspiffy/Mapsake/releases/tag/v1.24.0)** · Xcode 27.1+ · iOS / iPadOS 18.0+ · Mac Catalyst 26.3+ · watchOS 26.5+ · tvOS 26.5+

[Mapsake.xcodeproj](../../Mapsake/Mapsake.xcodeproj)

プロジェクトを開き、Swift Package Manager の依存関係の解決後、Mapsake スキームと iPhone シミュレータを選びます。場所のデータベースは同梱されています。

```sh
xcodebuild -project Mapsake/Mapsake.xcodeproj \
  -scheme Mapsake -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build
```

実機ではチームを選び、全ターゲットと権限設定でサンプルの識別子を置き換え、自分の App Group、iCloud コンテナ、リンク用ドメインを登録します。このソースではフィードバック送信、公開リンク、アシスタントのリモートアクセスは無効です。

`org.example.Mapsake` · [App Groups & iCloud](../../Mapsake/Mapsake/Mapsake.entitlements)

クラウドからの読み込みには独自の OAuth クライアントが必要です。Google クライアント ID の逆順表記を [Info.plist](../../Mapsake/Info.plist) に登録してください。Google カレンダーへの新規接続は開発・審査用ビルドに限られます。

[GoogleDriveConfig.swift](../../Mapsake/Mapsake/Services/GoogleDrive/GoogleDriveConfig.swift) · [YandexDiskOAuth.swift](../../Mapsake/Mapsake/Services/YandexDisk/YandexDiskOAuth.swift)

## Mapsake の仕組み

- **[オフラインでの場所の特定](https://mapsake.app/ja/blog/building-offline-travel-gazetteer)** · 端末内のデータベースを使い、写真の座標から国、地域、都市を特定します。
- **[写真の読み込みを再開する仕組み（英語）](https://mapsake.app/ja/blog/resumable-photo-imports-ios)** · 進捗を端末に保存するので、Apple Photos や Immich のスキャンが中断されても、続きから再開できます。

## テスト

iOS シミュレータでのロジックと UI のテストには MapsakeBench、Apple TV には MapsakeTV を使います。リポジトリのルートで以下を実行します。

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

## データとライセンス

独自のコードは [MIT](../../LICENSE) ライセンスです。第三者のコード、地理データ、画像にはそれぞれの利用条件が適用されます。アプリ内のクレジットと以下の表記をご覧ください。

[Mapsake · データとライセンス](../../Mapsake/Mapsake/Features/Record/AttributionsView.swift) · [GeoNames](https://www.geonames.org/) · [Natural Earth](https://www.naturalearthdata.com/) · [OurAirports](https://ourairports.com/) · [Wikidata](https://www.wikidata.org/) · [OpenStreetMap © contributors · ODbL](https://www.openstreetmap.org/copyright)

[サードパーティのライセンスと地域旗の出典](../../Mapsake/Mapsake/Resources/ThirdPartyNotices.txt)

[flag-icons](../../Mapsake/Vendor/flag-icons-LICENSE) · [SunCalc](../../Mapsake/Mapsake/Resources/SunCalc-LICENSE.txt) · [NFCPassportReader](../../Mapsake/Vendor/NFCPassportReader/LICENSE) · [Duo](../../ci/duo-simulator/LICENSE)
