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
        .init(id: "PlayStation", title: "PlayStation", extensions: ["cue", "bin", "iso", "chd", "pbp", "m3u"], coreName: "PCSX-ReARMed", status: .experimental, note: "Frontend уже содержит загрузчик PCSX-ReARMed и обработку дисков; бинарное ядро нужно собрать и проверить на iPhone."),
        .init(id: "PSP", title: "PSP", extensions: ["iso", "cso", "chd", "pbp"], coreName: "PPSSPP", status: .experimental, note: "Для PSP готовится Libretro-сборка PPSSPP без JIT. До успешной сборки и теста на iPhone платформа остаётся экспериментальной."),
        .init(id: "Game Boy", title: "Game Boy", extensions: ["gb"], coreName: "mGBA", status: .binaryBundled, note: "mGBA arm64 iOS core встроен и подключён к общему Libretro frontend. Требуется тестирование ROM на устройстве."),
        .init(id: "Game Boy Color", title: "Game Boy Color", extensions: ["gbc"], coreName: "mGBA", status: .binaryBundled, note: "mGBA arm64 iOS core встроен. Libretro frontend подключён; совместимость ROM нужно проверить на устройстве."),
        .init(id: "Game Boy Advance", title: "Game Boy Advance", extensions: ["gba"], coreName: "mGBA", status: .binaryBundled, note: "mGBA libretro core собран для arm64 iOS и включён в приложение. Общий frontend поддерживает вывод кадров, стереозвук, сенсорный и физический ввод, пять слотов save states и автосохранение. Требуется тестирование на устройстве."),
        .init(id: "Nintendo DS", title: "Nintendo DS", extensions: ["nds", "dsi", "ids"], coreName: "melonDS DS", status: .experimental, note: "Планируется сборка melonDS DS для iOS arm64 без JIT; совместимость и производительность должны быть проверены на устройстве."),
        .init(id: "Nintendo 64", title: "Nintendo 64", extensions: ["n64", "z64", "v64"], coreName: "Mupen64Plus-Next", status: .experimental, note: "Планируется Libretro-сборка Mupen64Plus-Next для iOS arm64. Графический backend и совместимость игр требуют проверки."),
        .init(id: "SNES", title: "SNES", extensions: ["smc", "sfc"], coreName: "Snes9x", status: .binaryBundled, note: "Snes9x arm64 iOS core собирается и встраивается в IPA. Подключён общий Libretro frontend; требуется тестирование ROM."),
        .init(id: "NES", title: "NES", extensions: ["nes"], coreName: "FCEUmm", status: .binaryBundled, note: "FCEUmm arm64 iOS core собирается и встраивается в IPA. Подключён общий Libretro frontend; требуется тестирование ROM."),
        .init(id: "Sega Mega Drive", title: "Sega Mega Drive", extensions: ["md", "gen", "bin"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Genesis Plus GX arm64 iOS core встроен. Требуется тестирование ROM на устройстве."),
        .init(id: "Game Gear", title: "Sega Game Gear", extensions: ["gg"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Использует уже встроенное ядро Genesis Plus GX; требуется тестирование ROM на устройстве."),
        .init(id: "Sega Master System", title: "Sega Master System", extensions: ["sms"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Использует уже встроенное ядро Genesis Plus GX; требуется тестирование ROM на устройстве."),
        .init(id: "SG-1000", title: "Sega SG-1000", extensions: ["sg"], coreName: "Genesis Plus GX", status: .binaryBundled, note: "Использует уже встроенное ядро Genesis Plus GX; требуется тестирование ROM на устройстве."),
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
