# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

MyRadio — это macOS-приложение (SwiftUI), созданное в Xcode 26.4.1. Цель — клиент для интернет-радио на основе каталога [radio-browser.info](https://www.radio-browser.info/), доступ к которому идёт через Swift package `RadioBrowserKit`.

## Build / run / test

Два target — `MyRadio` (macOS app) и `MyRadioTests` (Swift Testing unit tests). Общая схема `MyRadio` лежит в `MyRadio.xcodeproj/xcshareddata/xcschemes/MyRadio.xcscheme`.

```bash
# Build (Debug, native arch)
xcodebuild -project MyRadio.xcodeproj -scheme MyRadio -configuration Debug build

# Сборка через xcrun + open (запуск .app)
xcodebuild -project MyRadio.xcodeproj -scheme MyRadio -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/MyRadio.app

# Чистая сборка
xcodebuild -project MyRadio.xcodeproj -scheme MyRadio clean build

# Запуск юнит-тестов
xcodebuild -project MyRadio.xcodeproj -scheme MyRadio -configuration Debug test
```

Для разовой проверки одного Swift-файла без полной сборки:
```bash
xcrun -sdk macosx swiftc -parse <path/to/File.swift>
```

## Архитектурные особенности

### PBXFileSystemSynchronizedRootGroup

Папка `MyRadio/` подключена через `PBXFileSystemSynchronizedRootGroup` (objectVersion=77, фича Xcode 16+). Это значит:

- **Любой `*.swift` или ресурс, добавленный в `MyRadio/`, автоматически попадает в target.** Не нужно править `project.pbxproj`, не нужно `Add Files to…` через Xcode UI.
- Удалить файл из target = просто удалить файл с диска.
- Это сильно упрощает работу из CLI/Claude Code: создавайте файлы напрямую через `Write`, никаких pbxproj-патчей.

### Build configuration

- `SDKROOT = macosx`, `MACOSX_DEPLOYMENT_TARGET = 26.4` — целятся в актуальный macOS, других платформ (iOS/visionOS) у target нет.
- `SWIFT_VERSION = 5.0`, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`.
- `GENERATE_INFOPLIST_FILE = YES` + `INFOPLIST_FILE = MyRadio/Info.plist` (содержит `NSAppTransportSecurity` для HTTP-радиопотоков) и `MyRadio/MyRadio.entitlements`.
- `PRODUCT_BUNDLE_IDENTIFIER = ru.korenskoy.MyRadio`, team `UZEE5BVAH9`, `CODE_SIGN_STYLE = Automatic`.

### Зависимости (SwiftPM)

Один package, подключённый через Xcode (`Package.resolved` лежит в `MyRadio.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`):

- **RadioBrowserKit** — `https://github.com/PankajGaikar/RadioBrowserKit.git`, pin revision `cc9fbd47…`. Клиент Radio-Browser API для получения станций/поиска/тегов/стран/зеркал.

Резолюция управляется Xcode (Package Manager → Update to Latest Package Versions). Из CLI:
```bash
xcodebuild -resolvePackageDependencies -project MyRadio.xcodeproj
```

## Конвенции

- App entrypoint — `@main struct MyRadioApp: App` в `MyRadio/App/MyRadioApp.swift`.
- Главное окно — single-window SwiftUI `Window("MyRadio", id: "main")` + отдельное `Window("DevTools", id: "devtools")` и `Settings`. Воспроизведение аудио идёт через `AVFoundation` / `AVPlayer` в `StreamPlayer.swift`.
- Ассеты (icons, accent color) — только через `Assets.xcassets`.

## Локализация

String Catalog (`MyRadio/Localizable.xcstrings`) управляется **только** через `scripts/add-l10n.sh` и `scripts/remove-l10n.sh`. Не редактируйте `.xcstrings` руками — скрипты сделаны специально, чтобы не гонять JSON-каталог через Read/Edit на каждое изменение.

```bash
# Добавить/обновить ключ. KEY = английский source; не переданные локали не создаются.
./scripts/add-l10n.sh "Source English text" \
  --comment "Where it appears" \
  --ru "Перевод" --de "Übersetzung" --az "Tərcümə"

# Дозалить локали к существующему ключу — повторный вызов с другим набором флагов.
./scripts/add-l10n.sh "Source English text" --fr "Traduction"

# Снести один язык (исходную локаль `en` индивидуально удалить нельзя):
./scripts/remove-l10n.sh "Source English text" --locale ru

# Снести ключ целиком:
./scripts/remove-l10n.sh "Source English text"
```

- Catalog лежит по `MyRadio/Localizable.xcstrings`, подцеплен в target автоматически через `PBXFileSystemSynchronizedRootGroup`.
- Поддерживаемые языки приложения заданы в `MyRadio/Models/AppLanguage.swift`: `en, ru, de, fr, es, az, fa, ja, zh`. Скрипт не валидирует — можно передать любую BCP-47 локаль, но catalog лучше держать синхронным с пикером в Preferences → General. **Фарси (`fa`) — RTL** (определяется через `MyRadioApp.preferredLayoutDirection`). SwiftUI автоматически переворачивает layout (`@Environment(\.layoutDirection) == .rightToLeft`), но в коде есть точечные исключения: TitlebarView и keycaps в ShortcutsPane зажаты на `.leftToRight`, а VolumeSlider и TabsBar вручную учитывают RTL. SF Symbols, обозначающие направление навигации, используют семантические варианты (`chevron.backward`/`.forward`), которые auto-mirror.
- Внутри обёрток — `scripts/_l10n.py`. Для нестандартной мутации расширяйте Python-модуль, не байпасьте через ручной edit.
- В тестах/одноразовых проверках перенаправляйте каталог через env: `MYRADIO_CATALOG_PATH=/tmp/test.xcstrings ./scripts/add-l10n.sh ...`.

## Code Search

Use `semble search` to find code by describing what it does or naming a symbol/identifier, instead of grep:

​```bash
semble search "authentication flow" ./my-project
semble search "save_pretrained" ./my-project
semble search "save model to disk" ./my-project --top-k 10
​```

Use `semble find-related` to discover code similar to a known location (pass `file_path` and `line` from a prior search result):

​```bash
semble find-related src/auth.py 42 ./my-project
​```

`path` defaults to the current directory when omitted; git URLs are accepted.

If `semble` is not on `$PATH`, use `uvx --from "semble[mcp]" semble` in its place.

## Workflow

1. Start with `semble search` to find relevant chunks.
2. Inspect full files only when the returned chunk is not enough context.
3. Optionally use `semble find-related` with a promising result's `file_path` and `line` to discover related implementations.
4. Use grep only when you need exhaustive literal matches or quick confirmation of an exact string.