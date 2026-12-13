# Эксперимент PPSSPP для POCKETSTATION

## Зачем

Проверяем возможность добавить PlayStation Portable в POCKETSTATION без JIT и без внешних приложений для его активации.

PPSSPP официально поддерживает iOS. Разработчики указывают, что App Store-сборка работает без JIT, используя более медленный IR-интерпретатор, и что современные устройства iOS способны запускать почти все игры PSP на полной скорости. Это делает PSP наиболее перспективной следующей платформой для нашего требования «обычный IPA, без StikDebug/SideJIT».

## Что добавлено на этом этапе

Файл `.github/workflows/ppsspp-ios-core.yml` — отдельная ручная GitHub Actions-сборка экспериментального Libretro-ядра PPSSPP для iOS arm64.

Сборка использует:
- официальный репозиторий `hrydgard/ppsspp`;
- официальный iOS CMake toolchain;
- `LIBRETRO=ON`;
- `IOS_APP_STORE=ON`, чтобы проверять App Store/no-JIT конфигурацию;
- артефакт `ppsspp_libretro_ios.dylib`.

Workflow намеренно отделён от основной сборки IPA. Он не может сломать текущую сборку POCKETSTATION и пока не добавляет неподтверждённый бинарник в приложение.

## Как проверить

1. Открой GitHub Actions в репозитории POCKETSTATION.
2. Выбери workflow **Build PPSSPP iOS no-JIT core (experimental)**.
3. Нажми **Run workflow**.
4. Если сборка успешна, скачай артефакт `ppsspp-ios-arm64-nojit-core`.

## Что ещё нужно до включения в IPA

Успешной компиляции недостаточно. Нужно проверить:
- загрузку ядра через `dlopen` и наличие Libretro API;
- software-rendered video path либо корректную реализацию Libretro hardware-rendering interface;
- загрузку ISO/CSO/CHD по файловому пути без копирования большого образа в RAM;
- аудио, экранное управление, физический контроллер;
- сохранения и корректную остановку ядра;
- запуск нескольких игр на реальном iPhone.

Только после этих проверок ядро будет подключено к общему frontend и добавлено в обычную сборку IPA.

## JIT: важное ограничение iOS

JIT-компилятор можно включить в бинарник приложения, но сам факт его наличия не даёт приложению право создавать и исполнять динамический машинный код. На обычной sideload-подписи iOS не выдаёт приложению это право автоматически. В этом эксперименте выбран режим PPSSPP без JIT, а не попытка обходить системную защиту.

## Источники

- PPSSPP iOS support: https://www.ppsspp.org/docs/reference/ios-support/
- PPSSPP iOS FAQ/JIT: https://www.ppsspp.org/docs/faq/
- PPSSPP source: https://github.com/hrydgard/ppsspp
- Apple JIT entitlement: https://developer.apple.com/documentation/BundleResources/Entitlements/com.apple.security.cs.allow-jit
