# 为 Mapsake 做贡献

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
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <strong>简体中文</strong>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">隐私</a> · <a href="SECURITY.md">安全</a>
</p>

## 报告错误

先搜索已有问题。提供应用版本或提交、设备、系统、复现步骤、预期结果和实际结果。请私下报告隐私或安全问题。

使用虚构行程和小型示例文件。移除姓名、位置历史、账号信息及照片元数据。请勿公开真实备份或诊断存档。

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [安全](SECURITY.md)

## 提交更改

派生仓库并从 main 创建分支。重大更改请先开问题讨论。按构建指南操作，仅在本地保留签名和 OAuth 设置。

一次专注一项修改。修复问题时请添加回归测试。导入测试使用虚构示例，修正地理数据时注明来源并更新生成器输入，翻译时保留占位符。

[从源码构建](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## 发起拉取请求前

运行相关测试。推送前检查所有相关提交并删除私有配置。以 main 为目标，关联问题并说明更改和测试。截图请使用示例数据。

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
