# PS2 host adapter design for POCKETSTATION

Дата проверки: 2026-12-13  
Upstream: `otti83/iPSX2`  
Pinned revision: `f6354b417efc7e48f6e51586d48e3c61749b5e7d`  
Целевая платформа: iOS 18+, arm64, unsigned IPA, без JIT.

## Статус

Это план интеграции, а не утверждение о готовом ядре. Текущий CI собирает PCSX2 engine отдельно. До появления проверенного arm64 артефакта, успешной линковки host adapter и запуска игры PS2 остаётся `notIntegrated` в каталоге POCKETSTATION.

## Что найдено в upstream

- `src/cpp/iPSX2Bridge.h/.mm` содержит ObjC интерфейс управления VM, кнопками DualShock 2, ISO/BIOS, состоянием паузы, save states и настройками.
- `iPSX2Bridge.mm` обращается к глобальным символам, которые определяются в `ios_main.mm`: `g_gameRenderView`, `s_requestVMStop`, `iPSX2_SetSDLFullscreen`.
- `ios_main.mm` — не просто bridge: он содержит SDL init, создание render view/window, VM thread/condition variable, lifecycle приложения, UIApplicationDelegate и собственный iOS `main()`.
- Поэтому добавлять upstream `ios_main.mm` в POCKETSTATION нельзя: это создаст конфликт точки входа и перенесёт управление жизненным циклом всего приложения из SwiftUI в upstream host.
- Upstream iOS CMake target линкует `PCSX2`, `SDL3::SDL3` и UIKit/Metal/MetalKit/QuartzCore/CoreText/CoreGraphics. Одного `libPCSX2.a` недостаточно.
- Upstream bridge имеет GPL-3.0+ SPDX заголовок. До распространения связанного бинарника нужно проверить GPL-совместимость всего приложения и выполнить применимые требования к исходному коду/лицензиям.

## Подтверждённая структура upstream iOS target

Проверен `src/cpp/CMakeLists.txt` в pinned revision `f6354b417efc7e48f6e51586d48e3c61749b5e7d`:

- iOS target `iPSX2` — это отдельный executable/bundle, а не только `PCSX2` library.
- В target входят `ios_main.mm`, `iPSX2Bridge.mm`, `HostCpuQueue.cpp`, `HostSettings.cpp`, `HostGameList.mm`, `HostSaveState.mm` и upstream Swift sources.
- Он линкует `PCSX2` и `SDL3::SDL3`, а также UIKit, Metal, MetalKit, QuartzCore, CoreText и CoreGraphics.
- В target добавляются Metal shaders и runtime resources: GameIndex.yaml, patches.zip, game_controller_db.txt, cover-placeholder.png, fonts, fullscreen UI, icons и sounds.
- `iPSX2Bridge.mm` обращается к глобальным `g_gameRenderView`, `s_requestVMStop` и функции `iPSX2_SetSDLFullscreen`; это означает, что механически перенести только bridge нельзя.
- `ios_main.mm` владеет app entry point, SDL init, render window, VM thread и iOS lifecycle. Его нельзя добавлять в POCKETSTATION, где lifecycle принадлежит SwiftUI.

Следствие: отдельная сборка `PCSX2` — только первый compile milestone. Для интеграции потребуется выделить из upstream минимальный набор host support, переписать render/lifecycle ownership под POCKETSTATION и отдельно связать SDL3/PCSX2/resources. Полный upstream iOS executable как вложенное приложение не является корректной архитектурой.

## Дополнительный upstream reference build

Новый шаг `scripts/build-ps2-nojit-ios.sh` после сборки PCSX2 отдельно собирает target `iPSX2` и помещает его `iPSX2.app` в `build/ps2-nojit/upstream-reference/`. Проверяются Info.plist, наличие executable и архитектура arm64.

Это диагностический reference artifact, не часть POCKETSTATION IPA и не готовый host adapter. Он нужен, чтобы иметь проверенный образец линковки SDL3/PCSX2, ObjC++ bridge, Swift frontend, Metal resources и upstream app bundle. `ios_main.mm` и второй app lifecycle остаются внутри reference app и не должны копироваться в POCKETSTATION.

До распространения reference binary и любой производной интеграции требуется выполнить требования GPL-3.0+ для upstream iPSX2/PCSX2 и проверить совместимость лицензии всего приложения.

## Границы host adapter

POCKETSTATION должен оставаться владельцем UIApplication lifecycle и SwiftUI навигации. От upstream переносится только runtime host слой, необходимый для запуска PCSX2 VM.

### Обязательные части

1. **Runtime lifecycle**
   - выделенный PS2 runtime controller с последовательностью initialize → boot → pause/resume → shutdown;
   - один VM worker thread и безопасная остановка при уходе приложения в background;
   - никакого второго `main()`, `UIApplicationMain` или второго app delegate;
   - не вызывать VM API с UI thread, если upstream требует CPU-thread queue.

2. **Render host**
   - создать адаптер render view для SwiftUI container;
   - использовать iOS Metal path upstream, а не Vulkan;
   - корректно обрабатывать размер drawable, ориентацию, safe areas и смену состояния приложения;
   - не создавать SDL window второй раз, если его создаёт выбранный Metal host path.

3. **Input**
   - преобразовать POCKETSTATION touch controls и GameController события в интерфейс PadDualshock2;
   - поддержать D-pad, Cross/Circle/Square/Triangle, L1/R1/L2/R2, Start/Select, оба стика;
   - сбрасывать удерживаемые кнопки при потере фокуса/закрытии игры.

4. **Files**
   - импортировать ISO/CHD/CUE/BIN в sandbox приложения и передавать ядру абсолютный путь;
   - BIOS пользователь импортирует самостоятельно; BIOS не включать в репозиторий или IPA;
   - импортёр POCKETSTATION сохраняет выбранный файл в `Application Support/POCKETSTATION/PS2/BIOS/` проверяет размер (512 КБ–16 МБ) и наличие минимум двух строковых сигнатур из `ROMDIR`, `ROMVER`, `RESET`; это предварительная проверка дампа, а не подтверждение региона/совместимости runtime;
   - хранить memory cards, NVRAM, save states и настройки в отдельной директории PS2 внутри Application Support;
   - проверять доступность файлов и свободное место перед запуском.

5. **Resources and link graph**
   - собрать и включить все реальные статические зависимости PCSX2/SDL, системные frameworks и upstream runtime resources;
   - сохранить upstream ресурсные пути (GameIndex, patches, controller DB, fonts, fullscreen UI и т. д.) либо явно отключить неподдерживаемые функции;
   - не считать сборку успешной только потому, что архивы `.a` существуют: финальная линковка приложения — обязательная проверка.

## Сборка upstream iOS host target

При разборе pinned upstream `src/cpp/CMakeLists.txt` обнаружена тонкость: верхний `project()` для iOS включает только C/CXX, хотя target `iPSX2` содержит `.mm` файлы (`ios_main.mm`, `iPSX2Bridge.mm`, `HostGameList.mm`, `HostSaveState.mm`). В macOS ветке Objective-C и Objective-C++ явно включены, в iOS ветке — нет.

В `scripts/build-ps2-nojit-ios.sh` добавлен локальный, проверяемый patch исходника после checkout: `enable_language(OBJC)` и `enable_language(OBJCXX)` в iOS ветке до объявления app target. Это build-system correction для reference target, не изменение upstream Git и не host adapter. CI должен подтвердить, что после него target компилируется и линкуется.

## Первый собственный native-компонент POCKETSTATION

Добавлены исходники `native/ps2/VMCoordinator.hpp` и `native/ps2/VMCoordinator.cpp`.

Компонент не переносит `ios_main.mm` и не создаёт вторую точку входа приложения. Он реализует отдельный VM worker:
- принимает `VMBootParameters` с абсолютным путём к образу;
- вызывает `CPUThreadInitialize()`, `VMManager::Initialize()`, `SetState(Running)` и цикл `Execute()` на одном выделенном потоке;
- при остановке завершает VM через `SetState(Stopping)` и `Shutdown(false)` на том же потоке;
- гарантирует `CPUThreadShutdown()` после завершения VM;
- содержит атомарные состояния, защиту повторного старта и обработку отмены во время запуска.

CI теперь отдельно собирает `libPOCKETSTATION_PS2_HOST_ADAPTER.a` против заголовков pinned PCSX2 и проверяет arm64. Это compile-only milestone: архив пока не линкуется в POCKETSTATION IPA и не заменяет host callbacks. `Host::PumpMessagesOnCPUThread`, остальные host callbacks, settings bootstrap, SDL/Metal surface, аудио и ввод ещё должны быть реализованы. До успешной сборки этого компонента и последующей полноценной линковки статус PS2 остаётся `notIntegrated`.

## API bridge: что реально можно переиспользовать

В pinned `iPSX2Bridge.h/.mm` найдены следующие группы API:

| Группа | Upstream API | Что потребуется POCKETSTATION |
|---|---|---|
| Boot/shutdown | `requestVMBoot`, `requestVMShutdown`, `bootGameAtPath:` | Не вызывать boot notifications без собственного VM coordinator: они обрабатываются `ios_main.mm`, которого в POCKETSTATION быть не должно. |
| State | `isVMRunning`, `isPaused`, `setPaused:`, `frameAdvance` | Вызовы состояния должны идти через корректный CPU-thread dispatcher. |
| Video | `gameRenderView` | Upstream возвращает глобальный UIView из `ios_main.mm`; POCKETSTATION должен создать свой render host и предоставить drawable/Metal surface через отдельный адаптер. |
| Input | `setPadButton:pressed:`, `setLeftStickX:Y:`, `setRightStickX:Y:` | Можно воспроизвести mapping DS2, но pad должен быть получен после инициализации VM и защищён от гонки при shutdown. |
| Audio | `setAudioVolume:`, `setAudioMuted:` | SPU2 callbacks/output должны быть реально подключены к iOS audio session; только setter громкости не создаёт audio output device. |
| Save states | `saveStateToSlot:`, `loadStateFromSlot:backup:`, `saveStateSlots` | Требуется VM thread queue и каталог сохранений с устойчивым game serial/CRC. |
| BIOS/game files | `biosDirectory`, `availableBIOSes`, `bootGameAtPath:` | Нужен единый sandbox path mapping между POCKETSTATION импортом и `EmuFolders`; импортёр сам по себе не инициализирует BIOS subsystem. |

Критическая деталь: `requestVMBoot` и `requestVMShutdown` только публикуют NSNotification (`iPSX2RequestVMBoot` / `iPSX2RequestVMShutdown`). VM thread и обработчики уведомлений находятся в `ios_main.mm`. Значит, добавление `iPSX2Bridge.mm` в POCKETSTATION без собственного coordinator не даст рабочего запуска. Это не готовый автономный C API.

### Подтверждённая upstream последовательность VM

По pinned `ios_main.mm` проверена последовательность на выделенном VM thread:

1. `VMManager::Internal::CPUThreadInitialize()` — инициализация CPU-thread контекста.
2. Проверка BIOS-файла в `EmuFolders::Bios` и сборка `VMBootParameters` из сохранённых настроек.
3. `VMManager::Initialize(boot_params)` — инициализация VM.
4. `VMManager::SetState(VMState::Running)`, затем цикл `VMManager::Execute()` пока состояние не станет Stopping/Shutdown или не придёт stop request.
5. `VMManager::Shutdown(false)` и в конце `VMManager::Internal::CPUThreadShutdown()`.

На старте приложения upstream также выполняет SetupDirectories/DataRoot, `InitSettings`, `VMManager::Internal::LoadStartupSettings`, `VMManager::ApplySettings`, затем `SDL_SetMainReady` и `SDL_Init(SDL_INIT_VIDEO | SDL_INIT_AUDIO | SDL_INIT_GAMEPAD)`. Для Metal создаётся SDL window с `SDL_WINDOW_METAL`; отдельный UIView `iPSX2GameView` использует `CAMetalLayer` и при layout вызывает `GSResizeDisplayWindow` через GS thread.

### Что должен сделать POCKETSTATION

1. Реализовать эквивалент DataRoot/EmuFolders/Host settings bootstrap в sandbox POCKETSTATION до CPU thread.
2. Создать один VM coordinator, который владеет CPU thread, boot/stop flags, condition variables и гарантирует, что shutdown завершился до освобождения ресурсов.
3. Повторить проверенную CPU thread последовательность выше; не вызывать `VMManager::Initialize/Execute/Shutdown` с SwiftUI main thread.
4. Отдельно решить render ownership: связать `SDL_WINDOW_METAL`/SDL Metal view с SwiftUI-owned UIKit view, не создавая вторую сцену/UIApplicationDelegate.
5. Подключить audio session/output, SDL gamepad и touch controls, затем добавить background/foreground transitions и cancellation во время boot.
6. Подтвердить линковку всех зависимостей и runtime resources на финальном POCKETSTATION target.

Это подтверждённая последовательность upstream, но её перенос в POCKETSTATION ещё не реализован. Upstream reference build нужен, чтобы проверить compile/link assumptions; сам по себе он не закрывает ни один runtime/device критерий.

## No-JIT инварианты

- Сборка фиксирует проверенную upstream revision.
- `DarwinMisc::iPSX2_FORCE_EE_INTERP` принудительно включён патчем POCKETSTATION.
- Любое значение CPU mode `jit` переводится в `IV2`.
- В UI POCKETSTATION не должно быть переключателя JIT.
- Проверка должна включать поиск/проверку фактического выбранного CPU mode при старте и тест с конфигурацией, в которой явно записан `jit`.
- Это ограничивает runtime выбор режима, но не означает, что весь исходный JIT-код удалён из бинарника. Не заявлять обратное.

## Этапы интеграции

- [x] Добавить в SwiftUI локальный импорт пользовательского PS2 BIOS с проверкой диапазона размера и хранением вне IPA.
- [x] Получить Release arm64 PCSX2 build и проверить архитектуру всех библиотек.
- [ ] Собрать отдельный upstream iPSX2.app reference target и проверить его arm64 executable; это не является интеграцией POCKETSTATION.
- [ ] Получить полный линковочный граф и runtime resources; устранить дубли и отсутствующие зависимости.
- [ ] Выделить минимальный host runtime из upstream без `ios_main.mm` app entrypoint.
- [ ] Добавить ObjC++ adapter и Swift wrapper в POCKETSTATION.
- [ ] Встроить render view в экран запуска игры.
- [ ] Подключить ввод, аудио, BIOS/ISO, save states и обработку background/foreground.
- [ ] Собрать unsigned IPA.
- [ ] Проверить запуск BIOS и хотя бы одной легальной homebrew/пользовательской игры на физическом устройстве без JIT.
- [ ] Только после успешного device test изменить статус PS2 с `notIntegrated`.

## Ограничения производительности

Upstream PCSX2 CMake содержит предупреждение, что Apple Silicon ARM64 backend неполон и полноценные EE/VU recompilers отсутствуют. Interpreter/IV2 обеспечивает путь без runtime code generation, но может быть слишком медленным для части игр. Совместимость и скорость нельзя обещать до тестов на устройстве.



## Аудит host callbacks по pinned upstream

Дополнительно проверены определения в `ios_main.mm` и общие реализации `Host.cpp`, `HostCpuQueue.cpp`, `HostSettings.cpp`. Важно разделять функции, которые уже реализованы общей частью PCSX2, и callbacks, которые upstream iOS host предоставляет приложению.

### Уже существуют в общем коде PCSX2 / upstream shared sources

- `Host.cpp`: перевод строк, layered settings getters/setters, mutex для настроек, часть общих host utilities.
- `HostCpuQueue.cpp`: `Host::RunOnCPUThread`, очередь задач и ограниченное ожидание blocking tasks. Очередь требует, чтобы CPU thread регулярно вызывал `iPSX2::DrainCPUThreadTasks()`; в upstream это делается из `Host::PumpMessagesOnCPUThread()`.
- `HostSettings.cpp`: `Host::CommitBaseSettingChanges()`, сохраняет базовый SettingsInterface через `Save()`.
- Эти файлы можно рассматривать для повторного использования после проверки их зависимостей и единственности определения в target. Нельзя добавлять их второй раз, если они уже входят в выбранную библиотеку/target.

### Callbacks, которые upstream iOS host определяет в ios_main.mm

| Подсистема | Примеры callbacks | Требование к POCKETSTATION |
|---|---|---|
| UI сообщения | `ReportInfoAsync`, `ReportErrorAsync`, `ConfirmMessage` | Маршалить UI операции на main queue; ошибки показывать в собственном UI. Не возвращать автоматическое подтверждение для потенциально опасных операций. |
| VM lifecycle | `RequestVMShutdown`, `OnVMStarting`, `OnVMStarted`, `OnVMPaused`, `OnVMResumed`, `OnVMDestroyed` | Связать с одним coordinator; stop callback должен выставлять флаг, а не уничтожать VM с UI thread. |
| CPU thread | `PumpMessagesOnCPUThread` | Обязательно вызывать drain очереди CPU задач и обрабатывать stop request. Без этого `RunOnCPUThread` может зависать/не выполнять отложенные операции. |
| Render host | `AcquireRenderWindow`, `ReleaseRenderWindow`, `RequestResizeHostDisplay`, `BeginPresentFrame` | Возвращать реальный UIKit/Metal surface и корректный размер drawable; не использовать глобалы upstream app. |
| Input/window | `OnInputDeviceConnected`, `OnInputDeviceDisconnected`, `SetMouseMode`, `BeginTextInput`, `EndTextInput`, `IsFullscreen`, `SetFullscreen` | Подключить GameController и touch mapping; сбрасывать удерживаемые кнопки при disconnect/background. |
| Files/resources | `EnsureResourceSubdirectory`, file/directory selectors, resource paths | Использовать sandbox POCKETSTATION, security-scoped import только на этапе копирования; BIOS не поставлять в bundle. |
| Misc host services | `OpenURL`, `CopyTextToClipboard`, `GetDisplayRefreshRate`, `InNoGUIMode` | Реализовать через UIKit/Swift bridge либо явно отключить только те функции, которые не нужны runtime. |
| Progress/achievements | `CreateHostProgressCallback`, achievements callbacks | Для первого запуска можно отключить UI-интеграцию достижений, но вернуть корректный progress/cancel object там, где core ожидает callback. |

В upstream iOS реализация ряда функций — пустые заглушки (например, часть achievements, clipboard, fullscreen controls, progress callback). Это объясняет, почему нельзя механически копировать их как готовую реализацию: для POCKETSTATION надо решить, какие callbacks реально вызываются выбранным PCSX2 build path, какие можно безопасно отключить, а какие являются обязательными для VM/render/audio.

### Исправление build-script heredoc

Первый запуск после добавления Swift 6 patches завершился до CMake configure: новый shell heredoc случайно оказался вложен внутрь Python heredoc и интерпретировался Python как код (`NameError: python3`). Блок перенесён за закрывающий маркер исходного Python heredoc отдельным shell шагом. Это ошибка сборочного скрипта, не ошибка PCSX2/host C++ кода. Исправление находится в commit `a3cee384`; следующий PS2 CI run должен подтвердить shell и Python этапы заново.

### Первый реальный Host support слой

В ветке добавлен `native/ps2/HostRuntime.cpp`: он определяет `Host::PumpMessagesOnCPUThread()`, который PCSX2 вызывает из `VMManager::Execute()` через input polling. Функция передаёт управление в upstream shared `iPSX2::DrainCPUThreadTasks()`.

В собственную static adapter target теперь включаются:
- `VMCoordinator.cpp` — выделенный VM worker;
- `HostRuntime.cpp` — CPU-thread pump;
- upstream `HostCpuQueue.cpp` — отложенные задачи `Host::RunOnCPUThread`;
- upstream `HostSettings.cpp` — сохранение изменений базовых настроек.

Координатор сбрасывает CPU task queue после VM shutdown и перед завершением CPU thread; это будит блокирующих callers и не оставляет задачи для уже уничтоженной VM. Сброс также выполняется при отмене до VM initialization.

Это уже не только отдельный VM coordinator: добавлен минимальный путь обслуживания очереди CPU thread и persistence settings. При этом он ещё не является полным host layer. Остальные callbacks, корректный SettingsInterface/DataRoot bootstrap, SDL/Metal surface, аудио и ввод остаются незавершёнными. Новый CI должен подтвердить компиляцию расширенной static target.

### Обязательный CPU-thread контракт

Upstream `HostCpuQueue.cpp` хранит очередь closures и ожидает регулярного drain. `Host::RunOnCPUThread(function, block)` выполняет closure сразу, если VM/CPU thread отсутствует, иначе ставит в очередь. В upstream drain выполняется в начале `Host::PumpMessagesOnCPUThread()`, до проверок, которые могут вернуть управление раньше.

Следовательно, собственный host обязан обеспечить следующие инварианты:

1. `PumpMessagesOnCPUThread` вызывается на VM CPU thread в штатном цикле исполнения PCSX2.
2. Drain очереди расположен до любых ранних выходов и проверок stop.
3. Shutdown сначала прекращает приём новых VM-bound задач, затем корректно завершает/освобождает уже ожидающие задачи; UI не должен ждать бесконечно.
4. Любой callback, который синхронно ждёт main queue, не должен вызываться из main queue сам по себе — иначе возникает deadlock.
5. Нельзя оставлять upstream `s_requestVMStop`, `g_gameRenderView` или `iPSX2_SetSDLFullscreen` как неинициализированные extern globals в новом target.

## CI build diagnostics and Swift 6 correction

На run `49153613745` (upstream reference target, commit `181c43c`) PCSX2 и `POCKETSTATION_PS2_HOST_ADAPTER` успешно дошли до компиляции/создания static archive. Падение произошло позже, при компиляции SwiftUI reference app: Xcode 16.4 / Swift 6.0 выявили три actor-isolation ошибки в двух Timer closures:
- `CoverDownloadView.start()`: изменение @State `progress` из Sendable closure.
- `GamepadSettingsView.startCapture()`: вызов main-actor `stopCapture()` и изменение @State `mappingVersion` из Sendable closure.

В `scripts/build-ps2-nojit-ios.sh` добавлены точечные проверяемые source patches: UI state mutations в обоих Timer callbacks теперь выполняются внутри `Task { @MainActor in ... }`. Строгий режим Swift 6 не отключается и язык проекта не понижается. Патч прекращает выполнение с понятной ошибкой, если upstream блоки изменились и точная замена больше не применима.

Новый CI run `49195794944` проверяет исправление. До завершения этого run нельзя считать reference app target собранным. Успешная компиляция host coordinator в предыдущем run подтверждена, но сам архив тогда не был загружен из-за падения общего build step позднее.

### Следующий инженерный шаг

Не писать фиктивные callback definitions ради успешного линкера. Сначала получить точный список undefined symbols из итогового `iPSX2` reference executable и разделить его на: (a) PCSX2/SDL/system libraries, (b) общие upstream host sources, (c) iOS app-specific globals/notifications/UI. Затем добавлять минимальный POCKETSTATION-owned Host implementation и линковать её с уже проверенными PCSX2/SDL dependencies. Только после этого имеет смысл подключать Swift wrapper и экран игры.
