# Mapsake에 기여하기

<p align="center">
  <a href="../../CONTRIBUTING.md">English</a> ·
  <a href="../bg/CONTRIBUTING.md">Български</a> ·
  <a href="../de/CONTRIBUTING.md">Deutsch</a> ·
  <a href="../es/CONTRIBUTING.md">Español</a> ·
  <a href="../fi/CONTRIBUTING.md">Suomi</a> ·
  <a href="../fr/CONTRIBUTING.md">Français</a> ·
  <a href="../it/CONTRIBUTING.md">Italiano</a> ·
  <a href="../ja/CONTRIBUTING.md">日本語</a> ·
  <strong>한국어</strong> ·
  <a href="../pt/CONTRIBUTING.md">Português (Brasil)</a> ·
  <a href="../ru/CONTRIBUTING.md">Русский</a> ·
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">개인정보 보호</a> · <a href="SECURITY.md">보안</a>
</p>

## 버그 신고

기존 이슈를 확인하세요. 버전 또는 커밋, 기기, OS, 재현 단계, 예상 결과와 실제 결과를 포함하세요. 개인정보 또는 보안 문제는 비공개로 신고하세요.

가상의 여행과 작은 예제 파일을 사용하세요. 이름, 위치 기록, 계정 정보와 사진 메타데이터를 지우고 실제 백업과 진단 자료는 비공개로 유지하세요.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [보안](SECURITY.md)

## 변경하기

저장소를 포크하고 main에서 브랜치를 만드세요. 큰 변경은 먼저 이슈에서 논의하세요. 빌드 안내를 따르고 서명 및 OAuth 설정은 로컬에만 두세요.

한 가지 변경에 집중하고 수정 시 회귀 테스트를 추가하세요. 가상 가져오기 자료를 사용하고 지리 정보 수정 시 출처와 생성기 입력을 갱신하세요. 번역의 자리표시자를 유지하세요.

[소스에서 빌드하기](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## 풀 리퀘스트를 열기 전에

관련 테스트를 실행하세요. 푸시 전에 관련 커밋을 모두 확인하고 비공개 설정을 제거하세요. main을 대상으로 이슈를 연결하고 변경 내용과 테스트를 설명하세요. 화면 예시에는 가상 데이터를 쓰세요.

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
