# PS2 iOS host integration contract

Дата проверки: 2026-12-14  
Upstream: `otti83/iPSX2`  
Pinned revision: `f6354b417efc7e48f6e51586d48e3c61749b5e7d`

## Что подтверждено в upstream iOS host

Проверены `src/cpp/ios_main.mm`, `src/cpp/iPSX2Bridge.mm` и `src/swift/Views/MetalGameView.swift`.

1. iOS scene вызывает `SDL_SetMainReady()`, затем один раз `SDL_Init(SDL_INIT_VIDEO | SDL_INIT_AUDIO | SDL_INIT_GAMEPAD)`.
2. Upstream создаёт SDL window с `SDL_WINDOW_METAL | SDL_WINDOW_RESIZABLE`.
3. UIKit window извлекается через `SDL_PROP_WINDOW_UIKIT_WINDOW_POINTER` из SDL window properties.
4. PCSX2 render host возвращает UIKit view в `Host::AcquireRenderWindow()`; GS Metal layer создаётся через `SDL_Metal_CreateView()` и `SDL_Metal_GetLayer()`.
5. `iPSX2GameView` использует `CAMetalLayer`. В `layoutSubviews` пересчитывает drawable size по `contentScaleFactor` и отправляет `GSResizeDisplayWindow()` через `MTGS::RunOnGSThread()`.
6. SwiftUI `MetalGameView` — тонкий `UIViewRepresentable`, который получает UIView через ObjC bridge.

Это реальный путь, который следует адаптировать; это не означает, что он уже реализован в POCKETSTATION.

## Что нельзя переносить

`ios_main.mm` содержит `UIApplicationMain`, AppDelegate, SceneDelegate, SDL lifecycle, создание окна и VM thread. POCKETSTATION уже владеет UIApplication и SwiftUI lifecycle. Добавление upstream `ios_main.mm` в app target создаст вторую точку входа и конфликт жизненного цикла.

Также нельзя напрямую копировать upstream `iPSX2Bridge.mm`: он обращается к глобальным объектам, определённым в `ios_main.mm` (включая render view и stop state), и к notification handlers, которые запускают VM thread в upstream app.

## Требуемый POCKETSTATION host

### UIKit / SwiftUI

- Создать отдельный `PS2MetalHostView: UIView` с `CAMetalLayer` как backing layer.
- Предоставить его SwiftUI через собственный `UIViewRepresentable`, не создавая новый UIWindow или SceneDelegate.
- View должна быть создана/удалена на main thread; drawable size обновлять при layout/orientation changes.
- При закрытии экрана сначала запросить остановку VM и дождаться `ps2_host_join()` на background queue, затем освобождать SDL/Metal ресурсы.

### SDL3 / Metal

- Инициализировать SDL video/audio/gamepad один раз на время жизни host, не на каждый SwiftUI redraw.
- Создать один SDL Metal window и сохранить его до полного завершения VM.
- Реализовать `Host::AcquireRenderWindow`, `ReleaseRenderWindow`, `BeginPresentFrame` и `RequestResizeHostDisplay` с согласованным владением UIKit view и SDL Metal view.
- Не вызывать `ps2_host_prepare_runtime()` до готовности SDL, Metal surface и audio backend.
- Сначала проверить точный SDL3 API/ownership для встраивания в уже существующий SwiftUI window. Нельзя полагаться на то, что `SDL_CreateWindow` автоматически встроится в POCKETSTATION hierarchy.

### Audio

- Выбрать один iOS audio backend, который реально создаёт output device и обслуживает PCSX2 SPU2 callbacks.
- Инициализировать AVAudioSession с подходящими category/mode и sample rate; корректно останавливать/возобновлять аудио при interruption/background.
- Не считать `setAudioVolume` или успешную инициализацию SDL достаточным доказательством звука: нужен непрерывный PCM callback/output path.

### Input

- Touch overlay должен отправлять нажатия и отпускания в DualShock 2 pad API; все удерживаемые кнопки сбрасывать при закрытии экрана/background.
- Поддержать крестовину, четыре face buttons, L1/R1/L2/R2, Start/Select, оба стика и аналоговые значения триггеров.
- GameController подключать отдельно от touch overlay; события не должны блокировать VM worker.

## Текущие проверенные границы

- PS2Bridge.h/.cpp предоставляет C ABI для bootstrap, BIOS selection, boot, stop, join и состояния VM.
- VMCoordinator владеет CPU worker и держит VMManager calls на этом потоке.
- HostRuntime.cpp прокачивает очередь CPU-thread задач.
- HostCallbacks.cpp реализует callback symbols, но пока использует безопасные fallback, если app services не зарегистрированы.
- CMake target POCKETSTATION_PS2_HOST_ADAPTER экспортирует PCSX2, SDL3::SDL3, SDL3 headers и Apple frameworks UIKit, Metal, MetalKit, QuartzCore, CoreGraphics, AudioToolbox, AVFoundation и GameController.
- PS2IOSMetalHost.mm реализует PCSX2 GS host callbacks и получает зарегистрированную SwiftUI view через C ABI. UIKit geometry читается на main queue; второй UIApplication/SceneDelegate lifecycle не добавляется.
- В app target есть PS2MetalViewBridge.mm, PS2MetalHostView.swift и bridging header. Экран PS2 использует собственную CAMetalLayer surface.
- IPA workflow теперь скачивает проверенный PS2 artifact, копирует upstream PCSX2 runtime resources в папку PS2, извлекает реальный порядок статических архивов из verbose iOS link command и генерирует PS2Runtime.xcconfig для Release target.
- PS2RuntimeController.swift сначала вызывает ps2_host_initialize_platform (AVAudioSession + SDL3 audio/gamepad без SDL video/window), затем ps2_host_initialize для проверки sandbox и resources через встроенный native bridge.
- После сборки IPA workflow должен проверить наличие _ps2_host_initialize в executable и обязательных ресурсов в POCKETSTATION.app/PS2. До успешного CI это остаётся настроенной проверкой, а не подтверждённым результатом.
- ps2_host_prepare_runtime и ps2_host_start_game намеренно ещё не вызываются: SDL event/input mapping, PCSX2 VM lifecycle и проверка реального audio output ещё не готовы. Инициализация AVAudioSession/SDL3 не доказывает, что PCM звук уже воспроизводится. Пустая Metal surface не является доказательством вывода GS кадров или запуска игры.

## Следующий технический этап

1. Получить успешный PS2 link-smoke и проверить извлечение реального линкерного списка.
2. Получить успешную IPA-сборку с _ps2_host_initialize внутри app executable и всеми PCSX2 resources в bundle.
3. Реализовать SDL3 lifecycle для существующей SwiftUI/Metal поверхности, не добавляя вторую точку входа приложения.
4. Реализовать и проверить iOS audio output, затем touch/gamepad input.
5. Только после этого включать ps2_host_prepare_runtime и ps2_host_start_game, проверять BIOS boot и запускать тестовую игру на физическом iPhone.
