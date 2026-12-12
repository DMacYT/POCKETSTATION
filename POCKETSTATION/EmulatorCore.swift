import Foundation
import SwiftUI
import Darwin

enum EmulatorCoreStatus: String {
    case notIntegrated = "Ядро не подключено"
    case experimental = "Экспериментальная интеграция"
    case binaryBundled = "Бинарник встроен; frontend не готов"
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
        .init(id: "PlayStation", title: "PlayStation", extensions: ["cue", "bin", "iso", "chd", "pbp"], coreName: "PCSX-ReARMed / SwanStation", status: .notIntegrated, note: "Планируется интеграция PS1-ядра. Для части игр может потребоваться BIOS."),
        .init(id: "PSP", title: "PSP", extensions: ["iso", "cso", "chd"], coreName: "PPSSPP", status: .notIntegrated, note: "PPSSPP требует отдельной адаптации под iOS и тестирования производительности."),
        .init(id: "Game Boy", title: "Game Boy", extensions: ["gb"], coreName: "mGBA", status: .binaryBundled, note: "Использует тот же mGBA libretro core. Для запуска нужен общий Libretro frontend."),
        .init(id: "Game Boy Color", title: "Game Boy Color", extensions: ["gbc"], coreName: "mGBA", status: .notIntegrated, note: "Использует тот же mGBA libretro core. Для запуска нужен общий Libretro frontend."),
        .init(id: "Game Boy Advance", title: "Game Boy Advance", extensions: ["gba"], coreName: "mGBA", status: .notIntegrated, note: "mGBA выбран первым ядром. Планируется сборка официального libretro-core под arm64 iOS. Для запуска ещё нужен frontend: callbacks Libretro, вывод кадров, звук, ввод и управление жизненным циклом ядра."),
        .init(id: "Nintendo DS", title: "Nintendo DS", extensions: ["nds"], coreName: "melonDS", status: .notIntegrated, note: "Потребуется поддержка двух экранов и сенсорного ввода."),
        .init(id: "Nintendo 64", title: "Nintendo 64", extensions: ["n64", "z64", "v64"], coreName: "Mupen64Plus", status: .notIntegrated, note: "Потребуется настройка графического backend и профилей совместимости."),
        .init(id: "SNES", title: "SNES", extensions: ["smc", "sfc"], coreName: "Snes9x", status: .notIntegrated, note: "Отдельное ядро и тесты сохранений."),
        .init(id: "NES", title: "NES", extensions: ["nes"], coreName: "FCEUmm / Nestopia", status: .notIntegrated, note: "Отдельное ядро и тесты контроллера."),
        .init(id: "Sega Mega Drive", title: "Sega Mega Drive", extensions: ["md", "gen", "bin"], coreName: "Genesis Plus GX", status: .notIntegrated, note: "Отдельное ядро и тесты звука."),
        .init(id: "Xbox (2001)", title: "Xbox (2001)", extensions: ["iso", "xiso"], coreName: "xemu", status: .experimental, note: "Оригинальная Microsoft Xbox. Найден экспериментальный iOS-порт xemu (DukeX), но его нельзя просто подключить как обычную библиотеку: нужны адаптация рендерера Vulkan/MoltenVK к приложению, JIT/TCG, аудио и ввод. Требуются собственные MCPX boot ROM, Xbox BIOS, HDD-образ и игры в XISO. Ничего из этого приложение не содержит.")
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
            return LibretroProbeResult(loadable: false, summary: "Не удалось загрузить: \\(reason)")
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
                return LibretroProbeResult(loadable: false, summary: "Не найден символ \\(symbol)")
            }
        }
        return LibretroProbeResult(loadable: true, summary: "Библиотека загружается, Libretro API найден. Игровой frontend ещё не подключён.")
    }
}
