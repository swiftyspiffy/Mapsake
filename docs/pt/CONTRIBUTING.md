# Contribuir com o Mapsake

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
  <strong>Português (Brasil)</strong> ·
  <a href="../ru/CONTRIBUTING.md">Русский</a> ·
  <a href="../uk/CONTRIBUTING.md">Українська</a> ·
  <a href="../zh-Hans/CONTRIBUTING.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="PRIVACY.md">Privacidade</a> · <a href="SECURITY.md">Segurança</a>
</p>

## Relatar um erro

Confira as issues existentes. Informe a versão ou commit, dispositivo, sistema, passos para reproduzir, resultado esperado e resultado obtido. Relate questões de segurança ou privacidade em particular.

Use viagens fictícias e pequenos arquivos de exemplo. Remova nomes, histórico de localização, dados de contas e metadados de fotos. Mantenha backups reais e arquivos de diagnóstico em sigilo.

[GitHub Issues](https://github.com/swiftyspiffy/Mapsake/issues) · [Segurança](SECURITY.md)

## Fazer uma alteração

Faça um fork e crie uma branch a partir de main. Discuta grandes mudanças primeiro em uma issue. Siga o guia de compilação e mantenha as configurações de assinatura e OAuth locais.

Mantenha o foco em uma mudança. Inclua testes de regressão nas correções. Use exemplos fictícios nas importações, cite fontes geográficas, atualize as entradas do gerador e preserve os marcadores nas traduções.

[Compilar a partir do código-fonte](README.md) · [Features](../../Mapsake/Mapsake/Features) · [Models](../../Mapsake/Mapsake/Models) · [Services](../../Mapsake/Mapsake/Services) · [Fixtures](../../Mapsake/MapsakeBenchTests/Fixtures) · [Gazetteer](../../tools/gazetteer)

## Antes de abrir um pull request

Execute os testes relevantes. Confira e remova valores privados de todos os commits afetados antes do push. Direcione o pedido para main, vincule a issue e descreva a mudança e os testes. Use dados de exemplo nas capturas.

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
