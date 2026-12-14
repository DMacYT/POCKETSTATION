import Foundation
import SwiftUI
import Darwin

enum EmulatorCoreStatus: String {
    case notIntegrated = "Ядро не подключено"
    case experimental = "Экспериментальная интеграция"
    case binaryBundled = "Ядро встроено"
    case ready = "Готово"
    case needsBIOS = "Нужен BIOS"
}

struct EmulatorSystemInfo: Identifiable {
    let id: String
    let title: String
    let extensions: [String]
    let coreName: String
    let status: EmulatorCoreStatus
    let note: String
}

enum EmulatorCoreCatalog {
    static let systems: [EmulatorSystemInfo] = [
        .init(id: "PlayStation", title: "PlayStation", extensions: ["cue", "bin", "iso", "chd", "pbp", "m3u"], coreName: "PCSX-ReARMed", status: .binaryBundled, note: "Ядро PCSX-ReARMed собирается для iOS arm64 и включается в IPA. Совместимость конкретных игр и сохранений требует проверки на устройстве."),
        .init(id: "PSP", title: "PSP", extensions: ["iso", "cso", "chd", "pbp"], coreName: "PPSSPP", status: .binaryBundled, note: "PPSSPP Libretro собирается для iOS arm64 с OpenGL ES 2.0 и без JIT. Реальную совместимость и скорость нужно проверить на устройстве."),
        .init(id: "PlayStation 2", title: "PlayStation 2", extensions: ["iso", "chd", "bin", "cue", "m3u"], coreName: "iPSX2 (IV2 / Interpreter, No-JIT)", status: .notIntegrated, note: "Сборка iPSX2/PCSX2 для iOS arm64 выполняется отдельным CI workflow. Для EE, IOP, VU0 и VU1 принудительно выбран IV2/Interpreter, а JIT INI-параметр блокируется. Добавлены SwiftUI/Objective-C++ мост и CAMetalLayer-поверхность, а native GS host умеет получать её. Библиотеки пока не встроены в IPA, поэтому игры ещё не запускаются. Осталось подключить native archives и runtime lifecycle, проверить SDL3 audio, добавить сенсорный геймпад и выполнить тест BIOS/ISO на устройстве. BIOS пользователь импортирует самостоятельно. Interpreter может работать медленно."),
        .init(id: "PlayStation Vita", title: "PlayStation Vita", extensions: ["vpk", "pkg", "zip"], coreName: "Vita3K + No-JIT CPU backend (исследуется)", status: .notIntegrated, note: "Vita3K пока не встроен. Основной Dynarmic backend использует JIT; интерпретатор Tsubomi экспериментальный и неполный. QEMU TCI рассматривается только как исследовательская основа для ARMv7 No-JIT backend, а не как готовое ядро. Нужны ARMv7/Thumb/VFP/NEON, адаптер CPU, память и исключения, графика, firmware и проверка homebrew."),
        .init(id: "Game Boy", title: "Game Boy", extensions: ["gb"], coreName: "mGBA", status: .binaryBundled, note: "mGBA arm64 iOS core встроен и подключён к общему Libretro frontend. Требуется тестирование ROM на устройстве."),
        .init(id: "Game Boy Color", title: "Game Boy Color", extensions: ["gbc"], coreName: "mGBA", status: .binaryBundled, note: "mGBA arm64 iOS core встроен. Libretro frontend подключён; совместимость ROM нужно проверить на устройстве."),
        .init(id: "Game Boy Advance", title: "Game Boy Advance", extensions: ["gba"], coreName: "mGBA", status: .binaryBundled, note: "mGBA libretro core собран для arm64 iOS и включён в приложение. Общий frontend поддерживает вывод кадров, стереозвук, сенсорный и физический ввод, пять слотов save states и автосохранение. Требуется тестирование на устройстве."),
        .init(id: "Nintendo DS", title: "Nintendo DS", extensions: ["nds", "dsi", "ids"], coreName: "melonDS DS", status: .binaryBundled, note: "Ядро melonDS DS включается в сборку iOS arm64. Запуск ROM, сенсорный ввод и производительность требуют проверки на устройстве."),
        .init(id: "Nintendo 64", title: "Nintendo 64", extensions: ["n64", "z64", "v64"], coreName: "Mupen64Plus-Next", status: .notIntegrated, note: "Ядро Mupen64Plus-Next пока не проходит текущую сборку iOS arm64 и не включается в IPA. Импорт файлов доступен, запуск игр появится после отдельной адаптации и проверки ядра."),
        .init(id: "SNES", title: "SNES", extensions: ["smc", "sfc"], coreName: "Snes9x", status: .binaryBundled, note: "Snes9x arm64 iOS core собирается и встраивается в IPA. Подключён общий Libretro frontend; требуется тестирование ROM."),
        .init(id: "NES", title: "NES", extensions: ["nes"], coreName: "FCEUmm", status: .binaryBundled, note: "FCEUmm arm64 iOS core собирается и встраивается в IPA. Подключён общий Libretro frontend; требуется тестирование ROM."),
        .init(id: "Sega Mega Drive", title: "Sega Mega Drive", extensions: ["md", "gen", "bin"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Genesis Plus GX arm64 iOS core встроен. Требуется тестирование ROM на устройстве."),
        .init(id: "Game Gear", title: "Sega Game Gear", extensions: ["gg"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Использует уже встроенное ядро Genesis Plus GX; требуется тестирование ROM на устройстве."),
        .init(id: "Sega Master System", title: "Sega Master System", extensions: ["sms"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Использует уже встроенное ядро Genesis Plus GX; требуется тестирование ROM на устройстве."),
        .init(id: "SG-1000", title: "Sega SG-1000", extensions: ["sg"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Использует уже встроенное ядро Genesis Plus GX; требуется тестирование ROM на устройстве."),
        .init(id: "Atari 2600", title: "Atari 2600", extensions: ["a26"], coreName: "Stella 2014", status: .binaryBundled, note: "Ядро Stella 2014 включается в iOS arm64 сборку. ROM-совместимость требует проверки."),
        .init(id: "PC Engine", title: "PC Engine / TurboGrafx-16", extensions: ["pce"], coreName: "Mednafen PCE Fast", status: .notIntegrated, note: "Ядро Mednafen PCE Fast пока не проходит текущую сборку iOS arm64 и не включается в IPA. Импорт файлов доступен, запуск игр появится после исправления зависимости zlib и проверки ядра."),
        .init(id: "Atari Lynx", title: "Atari Lynx", extensions: ["lnx"], coreName: "Handy", status: .binaryBundled, note: "Ядро Handy включается в iOS arm64 сборку. Совместимость ROM требует проверки."),
        .init(id: "Xbox (2001)", title: "Xbox (2001)", extensions: ["iso", "xiso"], coreName: "xemu", status: .notIntegrated, note: "Оригинальная Microsoft Xbox. Экспериментальный iOS-порт DukeX использует JIT, поэтому исключён из POCKETSTATION. Поддержка без JIT не подтверждена; платформа не считается поддерживаемой. Для будущей реализации потребуются собственные системные файлы и отдельный CPU backend без JIT.")
    ]

    static func info(for system: String) -> EmulatorSystemInfo? {
        let normalized = system == "Xbox" ? "Xbox (2001)" : system
        return systems.first { $0.id == normalized }
    }

    static func detectedSystem(for filename: String) -> String? {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        let matches = systems.filter { $0.extensions.contains(ext) }
        return matches.count == 1 ? matches[0].id : nil
    }
}


struct LibretroProbeResult {
    let loadable: Bool
    let summary: String
}

enum LibretroCoreInspector {
    static func inspect(at url: URL) -> LibretroProbeResult {
        guard let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "Неизвестная ошибка загрузчика"
            return LibretroProbeResult(loadable: false, summary: "Не удалось загрузить: \(reason)")
        }
        defer { dlclose(handle) }

        let requiredSymbols = [
            "retro_api_version",
            "retro_set_environment",
            "retro_set_video_refresh",
            "retro_set_audio_sample",
            "retro_set_audio_sample_batch",
            "retro_set_input_poll",
            "retro_set_input_state",
            "retro_init",
            "retro_deinit",
            "retro_load_game",
            "retro_unload_game",
            "retro_run"
        ]

        for symbol in requiredSymbols {
            let found = symbol.withCString { dlsym(handle, $0) }
            if found == nil {
                return LibretroProbeResult(loadable: false, summary: "Не найден символ \(symbol)")
            }
        }
        return LibretroProbeResult(loadable: true, summary: "Библиотека загружается, Libretro API найден. Проверка запуска ROM выполняется отдельно.")
    }
}
