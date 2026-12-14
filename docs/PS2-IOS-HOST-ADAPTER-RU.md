# PS2 iOS host integration contract

Дата обновления: 2026-12-14  
Upstream: `otti83/iPSX2`  
Pinned revision: `f6354b417efc7e48f6e51586d48e3c61749b5e7d`

## Что уже подключено в POCKETSTATION

- Нативный PCSX2 arm64 adapter с no-JIT clamp: EE, IOP, VU0 и VU1 используют IV2 Interpreter.
- C ABI для bootstrap, подготовки runtime, выбора BIOS, запуска диска, остановки, join и получения VM state.
- VMCoordinator создаёт отдельный CPU worker; VMManager initialize/execute/shutdown остаются на нём.
- Host callbacks имеют безопасные fallback, чтобы C++ исключения и app callback не пересекали границу Swift.
- SwiftUI-owned UIView с CAMetalLayer регистрируется через Objective-C++ bridge; PCSX2 GS host получает её через Host::AcquireRenderWindow.
- AVAudioSession + SDL3 audio/gamepad/joystick subsystem инициализируются без SDL video window и без второй UIApplication/SceneDelegate.
- Создаётся SDL virtual gamepad «POCKETSTATION Virtual DualShock 2»; SwiftUI touch overlay передаёт крестовину, Cross/Circle/Square/Triangle, L1/R1/L2/R2, Start/Select, оба стика, L3/R3 и оси в SDL virtual joystick API.
- SDL events прокачиваются с iOS main thread; PCSX2 забирает уже поставленные в очередь события на собственном VM thread через thread-safe SDL_PeepEvents, не вызывая UIKit event pump из worker. Physical GameController discovery/mapping всё ещё требует проверки на устройстве.
- Экран PS2 теперь вызывает последовательность: platform init → host bootstrap → PrepareRuntime → SelectBIOSFile → StartGame. BIOS берётся только из локальной папки пользователя, ISO/CHD — из библиотеки.
- В интерфейсе добавлены отдельный полноэкранный игровой экран, запуск, fast-boot toggle, отображение состояния VM и остановка с join/освобождением SDL/audio host. Выход во время загрузки отменяет boot, после старта корректно останавливает VM.
- BIOS и игровые образы не включаются в репозиторий или IPA.

## Что не следует считать подтверждённым

Наличие C ABI и успешная компиляция не доказывают, что игра уже работает на iPhone. До физического теста остаются неподтверждёнными:
- успешная сборка всех upstream PCSX2 static libraries и финальная линковка в IPA;
- реальное создание GSDeviceMTL и вывод кадров на зарегистрированную CAMetalLayer;
- корректное открытие и непрерывный PCM output через SDL3 SPU2 backend;
- реальное распознавание виртуального SDL gamepad входным backend PCSX2;
- подключение физических GameController устройств и корректное отображение их кнопок;
- запуск нескольких игр, корректное завершение VM, сон/возобновление приложения и поведение при audio interruption.

## Важные ограничения host

Не добавлять upstream `ios_main.mm`: он содержит UIApplicationMain, AppDelegate/SceneDelegate и собственный SDL/VM lifecycle. POCKETSTATION уже владеет SwiftUI app lifecycle. Не создавать второе UIWindow и не запускать SDL video subsystem поверх SwiftUI view без проверенной схемы интеграции.

Metal view должна оставаться смонтированной всё время работы GS. При остановке сначала вызываются request_stop и join на background queue, и только после выхода VM разрешено освобождать SDL/audio host. UIKit view и geometry доступны только на main thread.

## Следующие этапы

1. Получить успешный PS2 build/link-smoke и IPA CI.
2. Исправить любые реальные ошибки Xcode/CMake по CI логам.
3. Подтвердить boot на физическом iPhone с собственными BIOS и ISO/CHD.
4. Проверить, что PCSX2 распознаёт SDL virtual DualShock 2; проверить физические GameController устройства.
5. Проверить SDL3 audio output, interruptions/background и корректное освобождение ресурсов.
6. Добавить отдельный полноэкранный игровой экран, ориентацию и управление графическими профилями.

До выполнения пунктов 1–5 POCKETSTATION не должна показывать PS2 как проверенно совместимую платформу.

## Фактические точки входа C ABI

Swift-контроллер использует следующие экспортируемые функции нативного host:

- `ps2_host_initialize_platform` — настройка AVAudioSession и SDL3 platform services.
- `ps2_host_initialize` — создание host bootstrap и sandbox roots.
- `ps2_host_prepare_runtime` — загрузка настроек и подготовка PCSX2.
- `ps2_host_select_bios` — выбор BIOS из пользовательской папки.
- `ps2_host_start_game` — запуск ISO/CHD через VMCoordinator.
- `ps2_host_request_stop` и `ps2_host_join` — остановка VM и ожидание завершения worker.
- `ps2_host_pump_events`, `ps2_host_touch_button` и `ps2_host_touch_axis` — доставка событий SDL3 и сенсорного ввода.
- `ps2_host_shutdown_platform` — освобождение SDL/audio platform services после завершения VM.

Эти имена описывают реализованные точки входа, а не подтверждённую работоспособность игр на устройстве.
