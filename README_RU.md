# POCKETSTATION

<p align="center">
  <strong>Ретро-игры. Один карманный дом.</strong><br>
  Нативный iOS frontend для собственной коллекции классических игр.
</p>

<p align="center">
  <img alt="iOS" src="https://img.shields.io/badge/platform-iOS%2016%2B-111827?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-F05138?style=for-the-badge&logo=swift&logoColor=white">
  <img alt="JIT" src="https://img.shields.io/badge/JIT-not%20required-16A34A?style=for-the-badge">
  <img alt="Build" src="https://github.com/DMacYT/POCKETSTATION/actions/workflows/ios-ipa.yml/badge.svg">
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>Русский</strong> ·
  <a href="https://github.com/DMacYT/POCKETSTATION/actions">Сборки IPA</a>
</p>

---

**POCKETSTATION** — проект эмулятора для iPhone и iPad с упором на локальную библиотеку, простой импорт ROM-файлов и запуск поддерживаемых ретро-систем без JIT. Приложение не поставляется с играми, BIOS или системными дампами: пользователь добавляет собственные файлы.

> **Статус проекта:** активная разработка. Совместимость и стабильность должны проверяться на реальном устройстве; успешная компиляция сама по себе не означает, что каждая игра уже протестирована.

## Возможности

- Нативный интерфейс на SwiftUI с тёмным оформлением.
- Импорт файлов через системный файловый picker.
- ZIP-импорт с проверкой путей и ограничениями на размер распаковки.
- Автоопределение однозначных форматов и ручной выбор платформы для неоднозначных файлов.
- Библиотека с поиском, фильтрами, избранным, списком и сеткой.
- Проверка библиотеки на отсутствующие файлы.
- Экранный геймпад и общий frontend на базе Libretro.
- Слоты сохранений и автосохранение там, где это поддерживает подключённое ядро.
- Обучение при первом запуске и заметки об изменениях после обновления.
- Сборка unsigned IPA через GitHub Actions.

## Поддерживаемые системы

| Система | Ядро | Состояние в проекте |
|---|---|---|
| Game Boy / Game Boy Color / Game Boy Advance | mGBA | Встроено |
| Nintendo Entertainment System | FCEUmm | Встроено |
| Super Nintendo | Snes9x | Встроено |
| Sega Mega Drive / Genesis | Genesis Plus GX | Встроено |

**Важно:** «Встроено» означает, что ядро включается в сборку приложения. Это не обещание полной совместимости всех игр, BIOS, контроллеров или функций ядра.

### Пока не заявляем как поддерживаемые

PlayStation 1, PSP, Nintendo DS, Nintendo 64, PS Vita, PS3 и Xbox не входят в проверенный список систем текущей версии. Мы не будем помечать платформу как готовую, пока не будет интегрировано подходящее ядро, пройдена сборка и проверен запуск.

## Установка тестовой сборки

1. Открой вкладку [GitHub Actions](https://github.com/DMacYT/POCKETSTATION/actions).
2. Выбери последний запуск workflow **Build POCKETSTATION IPA** со статусом Success.
3. В разделе **Artifacts** скачай архив `POCKETSTATION-vX.Y.Z-unsigned-ipa`.
4. Распакуй архив и импортируй unsigned IPA в SideStore или другой совместимый способ подписи.

IPA из Actions **не подписан**. Для установки на iPhone потребуется собственная подпись. Доступность установки зависит от версии iOS и выбранного способа sideloading.

## Сборка из исходников

Требуются macOS, Xcode и XcodeGen. Проект генерирует Xcode project из `project.yml`.

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project POCKETSTATION.xcodeproj \
  -scheme POCKETSTATION \
  -configuration Release \
  -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO build
```

Полная CI-сборка дополнительно собирает Libretro-ядра для iOS arm64. Основной workflow находится в `.github/workflows/ios-ipa.yml`.

## Безопасность импорта

ZIP-архивы обрабатываются с проверкой относительных путей, блокировкой traversal-путей и ограничениями на число записей и объём извлечённых данных. Не импортируй архивы из ненадёжных источников.

## Дорожная карта

- [x] Базовая библиотека ROM-файлов.
- [x] Импорт ZIP и ручной выбор системы.
- [x] Первые Libretro-ядра для iOS arm64.
- [x] Экранное управление и базовые сохранения.
- [x] Обучение и заметки обновлений.
- [ ] Полный тест-план на физических устройствах.
- [ ] Проверка сохранений, звука и контроллеров для каждой поддерживаемой системы.
- [ ] Улучшение настроек производительности и управления.
- [ ] Новые платформы — только после подтверждения no-JIT совместимости.

## Структура проекта

- `POCKETSTATION/` — SwiftUI-интерфейс, библиотека и игровой frontend.
- `POCKETSTATION/Cores/` — собранные Libretro-ядра и лицензии.
- `project.yml` — конфигурация XcodeGen.
- `.github/workflows/` — автоматическая сборка IPA.

## Лицензии

Лицензии сторонних компонентов и сведения об их происхождении находятся в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). POCKETSTATION не распространяет игровые ROM-файлы, BIOS или образы систем.
