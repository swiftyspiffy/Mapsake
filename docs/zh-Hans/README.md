<p align="center">
  <img src="../../Mapsake/Mapsake/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="96">
</p>

<h1 align="center">Mapsake</h1>

<p align="center">
  <strong>用照片创建你的私人旅行地图。</strong><br>
  Mapsake 是一款免费开源的旅行记录应用，适用于 iPhone、iPad 和 Mac。<br>
  照片与地点的匹配在你的设备上完成。无广告，无需订阅或注册。
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6775122085?ct=github&amp;mt=8&amp;pt=119223713"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="在 App Store 下载" width="220"></a>
</p>

<p align="center">
  <a href="https://mapsake.app/zh-hans">网站</a> · <a href="#主要功能">主要功能</a> · <a href="#从源码构建">从源码构建</a>
</p>

<p align="center">
  <a href="../../screenshots/atlas.png"><img src="../../screenshots/atlas.png" alt="Atlas · 按旅行状态着色的地球仪" width="30%"></a>
  <a href="../../screenshots/passport.png"><img src="../../screenshots/passport.png" alt="Passport · 国家和大洲总数" width="30%"></a>
  <a href="../../screenshots/rewind.png"><img src="../../screenshots/rewind.png" alt="Rewind · 世界地图上的访问时间轴" width="30%"></a>
</p>

<p align="center"><em>Mapsake 中的示例行程。选择截图可查看大图。</em></p>

<p align="center">
  <strong><a href="https://mapsake.app/zh-hans/rewind">观看 Rewind</a> · <a href="https://mapsake.app/zh-hans/tools/travel-map-maker">制作旅行地图</a></strong>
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
  <a href="../ko/README.md">한국어</a> ·
  <a href="../pt/README.md">Português (Brasil)</a> ·
  <a href="../ru/README.md">Русский</a> ·
  <a href="../uk/README.md">Українська</a> ·
  <strong>简体中文</strong>
</p>

<p align="center">
  <a href="PRIVACY.md">隐私</a> · <a href="CONTRIBUTING.md">参与贡献</a> · <a href="SECURITY.md">安全</a>
</p>

## 主要功能

从一个地点开始。在 Atlas 中搜索国家、地区、城市或机场，或在任意位置放置图钉。选择旅行状态，按需添加日期和备注。每次重访都可单独记录。无需账号或照片访问权限。

| Mapsake | 主要功能 |
| --- | --- |
| 🌍 **Atlas** | 在地球仪和平面地图之间切换，保存筛选条件、图层和缩放级别。 |
| 🛂 **Passport** | 收集印章，统计国家和大洲数量，分享旅行卡片。 |
| ⏪ **Rewind** | 在时间轴上回顾有日期的访问记录并导出视频。 |
| 📷 **Maplight** | 根据照片拍摄位置绘制探索过的区域。 |
| 🧭 **Movement** | 按需使用 iPhone 或 Apple Watch 记录路线和停留点。 |
| 📥 **[导入](#导入旅行记录)** | 保存前预览从带地理位置的照片、日历、行程文件和电子表格中获取的地点。 |
| 📝 **目的地列表** | 在“下一步”中将收藏的地点整理成列表，再从列表创建行程草稿。 |
| 📅 **居住日历** | 按国家或地区对比已记录和计划停留的天数，查看再停留一段时间后总天数的变化。 |
| 🗓️ **旅行计划** | 按天安排停留点、备注、预估费用和 GPX 路线。 |
| 👥 **好友** | 与好友对比地图，或通过链接分享所选部分。 |
| 🔐 **Remote AI Access · MCP** | 选择助手可以读取的旅行数据和可以请求的更改。 |
| 📍 **离线使用** | 离线搜索内置地点数据库。SwiftData 将旅行信息保存在设备上，可选择启用 iCloud 私密同步。 |
| ⌚ **Apple Watch · Apple TV** | 在手腕上查看统计，在大屏幕上浏览已同步的旅程。 |

详细地图图像和联网服务需要网络连接。

## 导入旅行记录

- [Apple Photos](https://mapsake.app/zh-hans/travel-map-from-photos) 或 [Immich](https://mapsake.app/zh-hans/import-from-immich) 中的照片可用于在地图上标出拍摄地点。
- 从 [Flighty](https://mapsake.app/zh-hans/import-from-flighty) 的航班记录（CSV）中添加机场。
- 从 [Been](https://mapsake.app/zh-hans/import-from-been) 的文本文件中导入去过的国家、地区和城市。
- 从 [Tripsy](https://mapsake.app/zh-hans/import-from-tripsy) 的 ZIP 备份中添加城市和国家。

[查看所有导入指南](https://mapsake.app/zh-hans/import-travel-history)

使用 JSON 或 HTML 备份和恢复旅行记录。你还可以将地点导出为 CSV 或 Excel（`.xlsx`）文件，分享 PDF 旅行报告，或将 Mapsake 的文件保存为 ZIP 压缩包。

## 从源码构建

<p align="center">
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/license-MIT-24659b?style=flat-square" alt="MIT"></a>
  <a href="../../Mapsake/Mapsake.xcodeproj"><img src="https://img.shields.io/badge/Swift-SwiftUI-e96437?style=flat-square" alt="Swift · SwiftUI"></a>
  <img src="https://img.shields.io/badge/Xcode-27.1%2B-1976c9?style=flat-square" alt="Xcode 27.1+">
</p>

**[Mapsake 1.24.0](https://github.com/swiftyspiffy/Mapsake/releases/tag/v1.24.0)** · Xcode 27.1+ · iOS / iPadOS 18.0+ · Mac Catalyst 26.3+ · watchOS 26.5+ · tvOS 26.5+

[Mapsake.xcodeproj](../../Mapsake/Mapsake.xcodeproj)

打开项目，等待 Swift Package Manager 解析依赖，然后选择 Mapsake 方案和 iPhone 模拟器。项目已包含地点数据库。

```sh
xcodebuild -project Mapsake/Mapsake.xcodeproj \
  -scheme Mapsake -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build
```

在真机上运行时，请选择开发团队，替换所有目标和权限中的示例标识符，并注册自己的 App Group、iCloud 容器和链接域名。此源码默认禁用托管反馈、公开链接和助手远程访问。

`org.example.Mapsake` · [App Groups & iCloud](../../Mapsake/Mapsake/Mapsake.entitlements)

云端导入需要自己的 OAuth 客户端。请在 [Info.plist](../../Mapsake/Info.plist) 中注册反向 Google 客户端 ID。仅开发版和审核版可新建 Google 日历连接。

[GoogleDriveConfig.swift](../../Mapsake/Mapsake/Services/GoogleDrive/GoogleDriveConfig.swift) · [YandexDiskOAuth.swift](../../Mapsake/Mapsake/Services/YandexDisk/YandexDiskOAuth.swift)

## Mapsake 的工作原理

- **[离线识别地点](https://mapsake.app/zh-hans/blog/building-offline-travel-gazetteer)** · Mapsake 使用设备上的数据库，根据照片坐标确定拍摄地点所在的国家、地区和城市。
- **[从中断处继续导入照片（英文）](https://mapsake.app/zh-hans/blog/resumable-photo-imports-ios)** · Mapsake 会在设备上保存进度，即使扫描 Apple Photos 或 Immich 照片时中断，也能从上次停下的地方继续。

## 测试

使用 MapsakeBench 在 iOS 模拟器中测试逻辑和界面，使用 MapsakeTV 测试 Apple TV。在仓库根目录运行以下检查。

```sh
python3 tools/localization/validate_catalog.py
python3 -m unittest discover -s tools/localization
python3 -m unittest discover -s tools/gazetteer
python3 -m unittest discover -s bench
```

## 数据与许可

原创代码采用 [MIT](../../LICENSE) 许可证。第三方代码、地理数据和美术资源保留各自的许可条款。请参阅应用内的来源说明及以下声明。

[Mapsake · 数据与许可](../../Mapsake/Mapsake/Features/Record/AttributionsView.swift) · [GeoNames](https://www.geonames.org/) · [Natural Earth](https://www.naturalearthdata.com/) · [OurAirports](https://ourairports.com/) · [Wikidata](https://www.wikidata.org/) · [OpenStreetMap © contributors · ODbL](https://www.openstreetmap.org/copyright)

[第三方声明及地区旗帜来源](../../Mapsake/Mapsake/Resources/ThirdPartyNotices.txt)

[flag-icons](../../Mapsake/Vendor/flag-icons-LICENSE) · [SunCalc](../../Mapsake/Mapsake/Resources/SunCalc-LICENSE.txt) · [NFCPassportReader](../../Mapsake/Vendor/NFCPassportReader/LICENSE) · [Duo](../../ci/duo-simulator/LICENSE)
