<p align="center">
  <img src="../../Mapsake/Mapsake/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="96">
</p>

<h1 align="center">Mapsake</h1>

<p align="center">
  <strong>사진으로 나만의 비공개 여행 지도를 만들어 보세요.</strong><br>
  Mapsake는 iPhone, iPad, Mac에서 여행을 기록할 수 있는 무료 오픈 소스 앱입니다.<br>
  사진과 장소를 기기에서 직접 연결합니다. 광고가 없고 구독이나 회원 가입도 필요 없습니다.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6775122085?ct=github&amp;mt=8&amp;pt=119223713"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="App Store에서 다운로드" width="220"></a>
</p>

<p align="center">
  <a href="https://mapsake.app/ko">웹사이트</a> · <a href="#주요-기능">주요 기능</a> · <a href="#소스에서-빌드하기">소스에서 빌드하기</a>
</p>

<p align="center">
  <a href="../../screenshots/atlas.png"><img src="../../screenshots/atlas.png" alt="Atlas · 여행 상태별 지구본" width="30%"></a>
  <a href="../../screenshots/passport.png"><img src="../../screenshots/passport.png" alt="Passport · 국가와 대륙 수" width="30%"></a>
  <a href="../../screenshots/rewind.png"><img src="../../screenshots/rewind.png" alt="Rewind · 세계 지도의 방문 기록" width="30%"></a>
</p>

<p align="center"><em>Mapsake의 예시 여행입니다. 스크린샷을 선택하면 확대됩니다.</em></p>

<p align="center">
  <strong><a href="https://mapsake.app/ko/rewind">Rewind 보기</a> · <a href="https://mapsake.app/ko/tools/travel-map-maker">지도 만들기</a></strong>
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <a href="../bg/README.md">Български</a> ·
  <a href="../de/README.md">Deutsch</a> ·
  <a href="../es/README.md">Español</a> ·
  <a href="../fi/README.md">Suomi</a> ·
  <a href="../fr/README.md">Français</a> ·
  <a href="../it/README.md">Italiano</a> ·
  <a href="../ja/README.md">日本語</a> ·
  <strong>한국어</strong> ·
  <a href="../pt/README.md">Português (Brasil)</a> ·
  <a href="../ru/README.md">Русский</a> ·
  <a href="../uk/README.md">Українська</a> ·
  <a href="../zh-Hans/README.md">简体中文</a>
</p>

<p align="center">
  <a href="PRIVACY.md">개인정보 보호</a> · <a href="CONTRIBUTING.md">기여하기</a> · <a href="SECURITY.md">보안</a>
</p>

## 주요 기능

한 장소부터 시작하세요. Atlas에서 국가, 지역, 도시, 공항을 검색하거나 지도에 핀을 놓으세요. 상태를 선택하고 원하는 경우 날짜와 메모를 추가하세요. 여러 번 방문한 장소도 각각 기록할 수 있습니다. 계정이나 사진 접근 권한은 필요하지 않습니다.

| Mapsake | 주요 기능 |
| --- | --- |
| 🌍 **Atlas** | 지구본과 평면 지도를 전환하고 필터, 레이어, 확대 수준을 저장하세요. |
| 🛂 **Passport** | 스탬프를 모으고 국가와 대륙 수를 확인하며 여행 카드를 공유하세요. |
| ⏪ **Rewind** | ‘여권’ 탭에서 ‘지도에서 여행 돌아보기’를 누르면 방문한 국가가 시간순으로 표시됩니다. ‘여행 동영상 만들기’를 눌러 저장하거나 공유하세요. |
| 📷 **Maplight** | 사진을 촬영한 위치로 여행한 지역을 지도에 표시하세요. |
| 🧭 **Movement** | 원할 때 iPhone이나 Apple Watch에서 경로와 정차 지점을 기록하세요. |
| 📥 **[가져오기](#지난-여행-기록-가져오기)** | 위치 정보가 있는 사진, 캘린더, 여행 파일, 스프레드시트에서 찾은 장소를 저장 전에 검토하세요. |
| 📝 **목적지 목록** | ‘다음’에서 저장한 장소를 목록으로 정리하고 목록을 바탕으로 여행 초안을 만드세요. |
| 📅 **거주 달력** | 국가별로 기록된 체류 일수와 예정 일수를 비교하고 다음 체류로 합계가 어떻게 달라질지 확인하세요. |
| 🗓️ **여행 계획** | 경유지, 메모, 예상 비용, GPX 경로로 일정을 일별로 구성하세요. |
| 👥 **친구** | 친구와 지도를 비교하거나 선택한 부분만 링크로 공유하세요. |
| 🔐 **Remote AI Access · MCP** | 도우미가 읽을 수 있는 여행 데이터와 요청 가능한 변경을 선택하세요. |
| 📍 **오프라인** | 내장 데이터베이스에서 장소를 검색하세요. SwiftData가 여행을 기기에 저장하며 비공개 iCloud 동기화는 선택 사항입니다. |
| ⌚ **Apple Watch · Apple TV** | 손목에서 통계를 확인하고 큰 화면으로 동기화된 여행을 둘러보세요. |

상세 지도와 연결 서비스에는 네트워크가 필요합니다.

## 지난 여행 기록 가져오기

- [Apple Photos](https://mapsake.app/ko/travel-map-from-photos) 또는 [Immich](https://mapsake.app/ko/import-from-immich) 사진의 위치 정보를 바탕으로 촬영 장소를 지도에 표시하세요.
- [Flighty](https://mapsake.app/ko/import-from-flighty)의 비행 기록(CSV)에서 공항을 추가하세요.
- [Been](https://mapsake.app/ko/import-from-been)의 텍스트 파일에서 방문한 국가, 지역, 도시를 가져오세요.
- [Tripsy](https://mapsake.app/ko/import-from-tripsy)의 ZIP 백업에서 도시와 국가를 추가하세요.

[가져오기 가이드 전체 보기](https://mapsake.app/ko/import-travel-history)

JSON 또는 HTML 파일로 여행 기록을 백업하고 복원하세요. 장소 목록을 CSV나 Excel(`.xlsx`)로 내보내고, 여행 보고서를 PDF로 공유하거나 Mapsake 파일을 ZIP으로 압축해 저장할 수 있습니다.

## 소스에서 빌드하기

<p align="center">
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/license-MIT-24659b?style=flat-square" alt="MIT"></a>
  <a href="../../Mapsake/Mapsake.xcodeproj"><img src="https://img.shields.io/badge/Swift-SwiftUI-e96437?style=flat-square" alt="Swift · SwiftUI"></a>
  <img src="https://img.shields.io/badge/Xcode-27.1%2B-1976c9?style=flat-square" alt="Xcode 27.1+">
</p>

**[Mapsake 1.24.0](https://github.com/swiftyspiffy/Mapsake/releases/tag/v1.24.0)** · Xcode 27.1+ · iOS / iPadOS 18.0+ · Mac Catalyst 26.3+ · watchOS 26.5+ · tvOS 26.5+

[Mapsake.xcodeproj](../../Mapsake/Mapsake.xcodeproj)

프로젝트를 열고 Swift Package Manager가 의존성을 확인하면 Mapsake 스킴과 iPhone 시뮬레이터를 선택하세요. 장소 데이터베이스가 포함되어 있습니다.

```sh
xcodebuild -project Mapsake/Mapsake.xcodeproj \
  -scheme Mapsake -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build
```

실제 기기에서는 팀을 선택하고 모든 타깃과 권한의 예시 식별자를 바꾼 뒤 자체 App Group, iCloud 컨테이너, 링크 도메인을 등록하세요. 이 소스에서는 피드백 전송, 공개 링크 및 도우미 원격 접근이 비활성화됩니다.

`org.example.Mapsake` · [App Groups & iCloud](../../Mapsake/Mapsake/Mapsake.entitlements)

클라우드 가져오기에는 자체 OAuth 클라이언트가 필요합니다. Google 클라이언트 ID의 역순 표기를 [Info.plist](../../Mapsake/Info.plist)에 등록하세요. 새 Google 캘린더 연결은 개발 및 검토 빌드에서만 가능합니다.

[GoogleDriveConfig.swift](../../Mapsake/Mapsake/Services/GoogleDrive/GoogleDriveConfig.swift) · [YandexDiskOAuth.swift](../../Mapsake/Mapsake/Services/YandexDisk/YandexDiskOAuth.swift)

## Mapsake 작동 방식

- **[오프라인 장소 검색](https://mapsake.app/ko/blog/building-offline-travel-gazetteer)** · Mapsake는 기기에 저장된 데이터베이스를 이용해 사진의 좌표에 해당하는 국가, 지역, 도시를 찾습니다.
- **[사진 가져오기 재개 (영어)](https://mapsake.app/ko/blog/resumable-photo-imports-ios)** · 진행 상황을 기기에 저장하므로 Apple Photos 또는 Immich에서 사진을 스캔하다가 중단되어도 그 지점부터 다시 시작할 수 있습니다.

## 테스트

iOS 시뮬레이터에서 로직 및 UI 테스트는 MapsakeBench, Apple TV 테스트는 MapsakeTV를 사용하세요. 저장소 루트에서 다음 검사를 실행하세요.

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

## 데이터 및 라이선스

원본 코드는 [MIT](../../LICENSE) 라이선스를 따릅니다. 타사 코드, 지리 데이터 및 그림에는 각자의 조건이 적용됩니다. 앱의 출처와 아래 고지를 참조하세요.

[Mapsake · 데이터 및 라이선스](../../Mapsake/Mapsake/Features/Record/AttributionsView.swift) · [GeoNames](https://www.geonames.org/) · [Natural Earth](https://www.naturalearthdata.com/) · [OurAirports](https://ourairports.com/) · [Wikidata](https://www.wikidata.org/) · [OpenStreetMap © contributors · ODbL](https://www.openstreetmap.org/copyright)

[타사 라이선스 및 지역 깃발 출처](../../Mapsake/Mapsake/Resources/ThirdPartyNotices.txt)

[flag-icons](../../Mapsake/Vendor/flag-icons-LICENSE) · [SunCalc](../../Mapsake/Mapsake/Resources/SunCalc-LICENSE.txt) · [NFCPassportReader](../../Mapsake/Vendor/NFCPassportReader/LICENSE) · [Duo](../../ci/duo-simulator/LICENSE)
