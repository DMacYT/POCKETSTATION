# POCKETSTATION — контроль сборки PS2 arm64 (2026-12-13)

## Результат CI

- Repository: `DMacYT/POCKETSTATION`
- Branch: `feature/psvita-ps2-integration`
- Source commit: `5b40c0bd6d6ceab502e4e176edcdd5187fd6e28d`
- PS2 workflow run: [49143436828](https://github.com/DMacYT/POCKETSTATION/actions/runs/49143436828) — success.
- IPA workflow run: [49143436798](https://github.com/DMacYT/POCKETSTATION/actions/runs/49143436798) — success.
- PS2 artifact ID: `16688764656`, archive `pocketstation-ps2-nojit-arm64.zip`, 10,421,385 bytes.
- IPA artifact ID: `16688839726`, archive `POCKETSTATION-v1.4.0-unsigned-ipa.zip`.

## Что проверено в PS2 артефакте

После скачивания и распаковки артефакта проверены его реальные файлы:

- `libPCSX2.a` присутствует, распознаётся как Unix ar archive.
- В отчёте сборки: архитектура arm64, 318 archive members, 13,403 экспортируемых symbol records.
- Отчёт upstream revision: `f6354b417efc7e48f6e51586d48e3c61749b5e7d`.
- В build script каждый найденный статический архив проверяется командой `lipo ... -verify_arch arm64` до упаковки.
- В артефакте находятся `libPCSX2.a` и 33 статические библиотеки зависимостей (34 архива всего).
- В артефакте есть список объектов, экспортируемых символов, конфигурация сборки, upstream revision и SHA-256 manifest.
- Лог Xcode содержит `** BUILD SUCCEEDED **`; затем успешно выполнены проверка архива и upload artifact.
- Статический No-JIT аудит подтвердил clamp EE/IOP/VU0/VU1 на IV2 и блокировку явного INI значения `jit`.

SHA-256 самого ZIP-артефакта из GitHub Actions: `4435e2b958da0ab21d23b82b21767a8f25dc25d5ff480b6b17e40e6bf8fe989e`.

## Что проверено в IPA

- IPA workflow завершился success на том же исходном commit.
- В архиве находится `Payload/POCKETSTATION.app`, исполняемый файл приложения и текущие Libretro frameworks, включая PSP, PS1, mGBA, melonDS DS, SNES, NES, Genesis Plus GX, Stella и Handy.
- SHA-256 IPA из сопровождающего файла: `4f92dfe7dc5e21f9bc4b22f0b810671f86771dde47b4e89ce4d3626e754c8c55`.
- Это unsigned IPA версии 1.4.0.
- **PS2 core не включён в IPA**: архив PS2 является отдельным CI artifact. Текущий успешный IPA build не линкует PCSX2 и не доказывает PS2 runtime.

## Архитектурные выводы по upstream host

Проверены pinned upstream файлы `src/cpp/CMakeLists.txt`, `iPSX2Bridge.h`, `iPSX2Bridge.mm`, `HostCpuQueue.cpp`, `HostSettings.cpp` и `ios_main.mm`.

Upstream iOS target — полноценное приложение, собираемое из:
- `ios_main.mm` — SDL init, iOS app entry/lifecycle, VM thread, host callbacks и render-window ownership;
- `iPSX2Bridge.mm/.h` — Objective-C++ API для BIOS, boot/shutdown, DualShock 2 input, settings, save states и статуса VM;
- `HostCpuQueue.cpp` и `HostSettings.cpp` — CPU-thread dispatch и persistence настроек;
- SDL3, PCSX2, Metal shaders и upstream runtime resources;
- большого набора SwiftUI экранов upstream frontend.

Нельзя просто добавить `ios_main.mm` или целиком upstream iOS app в POCKETSTATION: у POCKETSTATION уже есть собственный SwiftUI app entry point и lifecycle. Нужен отдельный адаптер, который использует PCSX2 core, но передаёт ownership окна, SDL/Metal surface, app lifecycle и controls приложению POCKETSTATION.

## Следующие обязательные шаги

1. Составить точный список PCSX2 host symbols, реально требуемых при линковке, и разделить core symbols от upstream app/frontend symbols.
2. Выделить минимальные host support units (CPU queue, settings persistence, path/resource setup) без второго app entry point.
3. Реализовать Objective-C++ bridge для POCKETSTATION с явным lifecycle: create/configure, load BIOS, load game, start, pause/resume, stop, destroy.
4. Подключить SDL3/Metal render target к SwiftUI-owned view; не считать успешный линк доказательством вывода кадров.
5. Связать SPU2 audio, touch/controller input, memory cards и save states.
6. Включить только необходимые статические зависимости и runtime resources в IPA, проверить размер и загрузку на устройстве.
7. Выполнить реальный запуск легально полученной пользователем игры на iPhone без JIT, снять FPS/frame-time, память, нагрев и стабильность.

## Ограничения результата

- Это **успешный compile milestone**, а не интегрированная PS2 система.
- No-JIT отчёт подтверждает выбранные CPU execution modes; он не доказывает удаление всех JIT-реализаций из бинарного архива.
- Нет доказательства boot игры, скорости, совместимости BIOS или корректного вывода Metal/audio.
- Interpreter может быть слишком медленным для многих игр.
- Upstream iPSX2 помечен GPL-3.0+. До распространения связанного бинарника нужно проверить лицензионные обязательства POCKETSTATION и выполнить их; нельзя игнорировать upstream license.
- Релиз/tag v1.5.0 не создаётся до выполнения критериев из `docs/RELEASE-CHECKPOINT-V1.5.0-RU.md`, включая реальный тест на устройстве без JIT.
