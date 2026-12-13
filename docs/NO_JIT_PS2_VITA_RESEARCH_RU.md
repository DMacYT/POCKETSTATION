# Исследование эмуляции PS2 и PS Vita на iOS без JIT

Дата: 13 декабря 2026 года
Проект: POCKETSTATION
Ветка: feature/psvita-ps2-integration

## Требование

POCKETSTATION должен запускать игры без JIT. Не использовать StikDebug, SideJIT, TrollStore, jailbreak или запуск с внешним JIT-разрешением. Сборка должна устанавливаться как обычный unsigned IPA после подписи.

Различия:
- No-JIT: гостевые инструкции исполняются интерпретатором или через заранее подготовленное/AOT-представление, без генерации исполняемого машинного кода во время игры.
- JIT: CPU backend генерирует и исполняет машинный код во время выполнения.
- AOT: перевод выполняется заранее. Сам по себе AOT не является JIT, но готовый результат и его лицензирование/совместимость должны быть проверены.

## Краткий вывод

| Платформа | Найденный вариант | JIT нужен? | Решение |
|---|---|---:|---|
| PS2 | iPSX2 от otti83, App Store interpreter build | Нет | Главный кандидат для интеграционного прототипа |
| PS Vita | Vita3K / Tsubomi | В текущей основной реализации — да | Нужен другой CPU backend; исследовать QEMU TCI |
| ZETA | Закрытое приложение, заявляет PS2 и PS Vita | Публично не подтверждено | Ориентир по UX, не источник кода |

## ZETA: что можно и нельзя утверждать

Официальные страницы ZETA перечисляют PS2 и PS Vita среди поддерживаемых платформ. Страница PS Vita рекламирует установку из App Store без jailbreak. Но публичного исходного кода, технического описания CPU backend или воспроизводимого build pipeline для этих платформ не найдено.

Следовательно:
- подтверждено, что ZETA заявляет поддержку PS2 и Vita;
- не подтверждено, какой конкретно эмулятор используется;
- не подтверждено, используется ли интерпретатор, AOT, специальное entitlement или другая архитектура;
- нельзя копировать или объявлять её технический метод, пока нет проверяемых данных.

Ссылки:
- https://zemu.app/
- https://zemu.app/en/ps-vita-emulator-iphone
- https://apps.apple.com/gb/app/zeta-emulator-ps2-3ds-wii-psp/id6762959682

## PS2: iPSX2 interpreter build

Репозиторий: https://github.com/otti83/iPSX2
Лицензия: GPL-3.0-or-later (плюс лицензии зависимостей).

README репозитория прямо указывает:
- iOS/App Store версия использует interpreter-based emulation, а не runtime code generation;
- BIOS и игровые образы пользователь добавляет самостоятельно;
- необязательные заранее переведённые VU1 microprogram-файлы iv2_t1_*.inc не входят в публичный исходный код; без них используется interpreter execution.

Это наиболее конкретный найденный путь для настоящего PS2 No-JIT на iOS. В App Store-описании разработчик также называет производительность интерпретатора экспериментальной; пользовательские отзывы указывают на низкий FPS в тяжёлых 3D-играх. Поэтому нельзя обещать полноценную скорость всех игр.

### Интеграционный план PS2

1. Использовать именно ветку/исходники otti83 interpreter build, а не более новый JIT-форк iPSX2/iPSX2.
2. Отделить C++ core от SwiftUI frontend и сделать собственный узкий Objective-C++/C ABI bridge.
3. Оставить существующий каталог POCKETSTATION и импорт ISO/CHD; передавать путь к образу в PS2 runtime.
4. Сохранить BIOS как пользовательский файл. Не добавлять BIOS или коммерческие игры в IPA.
5. Сначала собрать arm64 core в отдельной CI job и проверить запуск встроенного Test Cart/homebrew или собственного тестового образа.
6. Затем проверить Metal renderer, аудио, touch/gamepad input, pause/resume, save states и стабильность памяти.
7. Добавлять PS2 как доступную для запуска платформу только после теста на физическом iPhone без JIT.

Важный риск: исходники iPSX2 имеют GPL-3.0-or-later. Перед включением в распространяемый IPA необходимо выполнить требования GPL и проверить все third-party notices. Не копировать код без соблюдения лицензии.

## PS Vita: состояние открытых проектов

Основной открытый эмулятор — https://github.com/Vita3K/Vita3K (GPL-2.0).

Проверка текущего CPU source:
- vita3k/cpu/src/cpu.cpp создаёт DynarmicCPU напрямую;
- основной backend в vita3k/cpu/src/dynarmic_cpu.cpp вызывает Dynarmic JIT API (Run, Step, Regs, SetCpsr, InvalidateCacheRange);
- в текущем upstream init_cpu() не выбирает полноценный interpreter backend.

iOS-порт Tsubomi: https://github.com/Vita-emu/Vita3K-iOS-

Tsubomi предоставляет экспериментальный IR Interpreter, но README прямо предупреждает, что покрытие инструкций ограничено и оно недостаточно для общего запуска игр. Обычный Dynarmic backend требует JIT.

Вывод: просто выключить флаг CPU optimization или переключить настройки Vita3K недостаточно, чтобы получить надёжный No-JIT режим. Это не готовое решение.

### Исследуемое направление: QEMU TCI

Документация QEMU: https://github.com/qemu/qemu/blob/master/tcg/tci/README

TCI (Tiny Code Interpreter) исполняет TCG bytecode через интерпретатор вместо генерации native host code. Это потенциально подходящая основа для No-JIT CPU backend. Есть также экспериментальные iOS-проекты, использующие QEMU TCI для исполнения гостевого кода без обычного JIT, например:
- https://github.com/hc6q/Rottweiler
- https://github.com/tctiSH/tctiSH

Однако TCI не является готовой заменой Dynarmic в Vita3K. Чтобы применить его, нужно:
1. Проверить, поддерживает ли QEMU TCG необходимый ARMv7/A32/Thumb/VFP/NEON набор инструкций и нужные режимы исключений.
2. Собрать QEMU/TCI как статическую arm64 библиотеку для iOS без исполняемой памяти.
3. Реализовать адаптер Vita3K CPUState ↔ QEMU CPU state, включая память, callbacks, прерывания, атомарные операции, CPSR/FPSCR, исключения и сохранение контекста.
4. Проверить точность и корректность на Vita homebrew/autotests.
5. Измерить скорость на физическом iPhone. TCI/interpreter может оказаться слишком медленным для коммерческих игр.

Альтернативный вариант — развить IR Interpreter Tsubomi/Vita3K, но потребуется полная реализация недостающих ARMv7/Thumb/VFP/NEON инструкций и тестирование. Это большой самостоятельный проект, а не настройка сборки.

### Предлагаемый порядок Vita

- Этап A: исследовать QEMU TCI как отдельный ARMv7 interpreter prototype, не меняя основной Vita3K backend.
- Этап B: запустить простые ARMv7 тесты на физическом iPhone в обычном IPA.
- Этап C: подключить backend к минимальному Vita3K homebrew boot.
- Этап D: измерить FPS и совместимость; только после этого решать, стоит ли продолжать для коммерческих игр.

## Архитектура POCKETSTATION

PS2 и Vita не следует притворно регистрировать как обычные Libretro cores, если upstream-проекты не предоставляют совместимый Libretro API.

Предлагаемая структура:
- SwiftUI — библиотека, импорт, настройки и контролы;
- PS2Runtime — отдельный C++ модуль на базе iPSX2 interpreter;
- VitaRuntime — отдельный C++ модуль на базе Vita3K с экспериментальным No-JIT CPU backend;
- RuntimeBridge — Objective-C++/C ABI интерфейс;
- Metal — вывод графики там, где это поддерживает выбранный upstream renderer.

## Критерии готовности

Платформа не считается реализованной только потому, что отображается в меню или IPA успешно собрался.

Для статуса «работает без JIT» обязательны:
- IPA устанавливается и запускается обычным sideloading;
- нет JIT entitlement/внешнего JIT-инструмента и попыток его включить;
- игра или homebrew реально загружается на физическом устройстве;
- есть изображение, звук и ввод;
- нет немедленного падения/зависания;
- лог подтверждает выбранный interpreter/TCI backend;
- проведены тесты производительности и сохранения состояния.

## Источники

- ZETA: https://zemu.app/
- ZETA PS Vita page: https://zemu.app/en/ps-vita-emulator-iphone
- ZETA App Store: https://apps.apple.com/gb/app/zeta-emulator-ps2-3ds-wii-psp/id6762959682
- iPSX2 interpreter source: https://github.com/otti83/iPSX2
- iPSX2 App Store: https://apps.apple.com/us/app/ipsx2/id6805684708
- iPSX2 JIT fork (для сравнения, НЕ использовать как No-JIT core): https://github.com/iPSX2/iPSX2
- Vita3K: https://github.com/Vita3K/Vita3K
- Tsubomi iOS: https://github.com/Vita-emu/Vita3K-iOS-
- QEMU TCI: https://github.com/qemu/qemu/blob/master/tcg/tci/README
- Rottweiler QEMU TCI iOS experiment: https://github.com/hc6q/Rottweiler
- TCTI shell: https://github.com/tctiSH/tctiSH

Статус документа: исследование открытых исходников и план экспериментов. PS2/Vita runtime ещё не интегрированы и не прошли физические тесты.

### Дополнительная проверка Tsubomi (ветка ios-upstream-core)

Проверен не только форк Vita3K-iOS-, но и исходный репозиторий Tsubomi: https://github.com/125hz/Tsubomi, ветка `ios-upstream-core`.

В этой ветке действительно есть отдельная экспериментальная реализация:
- `ios/include/vita3k_ios/ArmExecution.h` объявляет `ArmInterpreter`, состояние ARM CPU (R0–R15, CPSR, Thumb), диспетчер HLE и диагностические причины остановки;
- `ios/src/ArmExecution.cpp` содержит собственный ARM/Thumb interpreter (около 2 000 строк);
- при этом штатный `vita3k/cpu/src/cpu.cpp` всё ещё создаёт `DynarmicCPU` напрямую через `std::make_unique<DynarmicCPU>`;
- `vita3k/cpu/src/dynarmic_cpu.cpp` остаётся основным CPU backend и содержит iOS JIT region pool / Oaknut JIT;
- CMake target `cpu` по-прежнему компилирует `dynarmic_cpu.cpp`, а не подключает `ArmInterpreter` к общему интерфейсу Vita3K.

Следовательно, наличие файла ArmInterpreter не означает, что весь Vita3K уже умеет работать без JIT. Это отдельный экспериментальный interpreter/fixture, который пока не реализует полный контракт `CPUInterface`. В частности, его публичное состояние не содержит полноценного набора VFP/FPSCR/NEON state, а обработка Thumb-2 явно возвращает `unsupported_thumb` для неподдерживаемых 32-битных инструкций. Его нельзя считать готовым для коммерческих Vita-игр.

Практический следующий шаг для Vita — использовать эту реализацию как тестовый ARM interpreter harness, составить набор инструкционных тестов, затем расширять её до полного ARMv7-A A32/T32 + VFPv3/NEON и только после этого реализовывать адаптер к Vita3K `CPUInterface`. Не включать экспериментальный код в основной лаунчер как рабочую Vita-систему до успешного homebrew boot и тестов на устройстве.

Ссылки на проверенные исходники:
- https://github.com/125hz/Tsubomi/tree/ios-upstream-core/ios/include/vita3k_ios/ArmExecution.h
- https://github.com/125hz/Tsubomi/tree/ios-upstream-core/ios/src/ArmExecution.cpp
- https://github.com/125hz/Tsubomi/tree/ios-upstream-core/vita3k/cpu/src/cpu.cpp
- https://github.com/125hz/Tsubomi/tree/ios-upstream-core/vita3k/cpu/src/dynarmic_cpu.cpp
