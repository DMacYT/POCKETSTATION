# PS Vita and PS2 integration roadmap

This branch prepares POCKETSTATION for two new emulator backends. The Swift changes in this milestone only add catalog entries, file-format routing, and truthful readiness messages. **Neither console is playable yet.** Do not label either core as bundled or launchable until its native runtime is linked and tested.

## PlayStation Vita

Candidate runtime: [Tsubomi](https://github.com/Vita-emu/Vita3K-iOS), an experimental iOS frontend based on Vita3K.

Important constraints:
- The normal Dynarmic CPU backend requires JIT.
- The experimental interpreter is not sufficient for general game compatibility.
- Rendering uses the Vita3K graphics stack and Vulkan through MoltenVK on iOS; this is not a Libretro core and cannot be loaded by POCKETSTATION's current `dlopen` Libretro runner.
- The integration must preserve Vita filesystem semantics (ux0/vs0), firmware installation, game metadata, save data, and user-provided licenses.
- Initial library import accepts VPK/PKG and ZIP containers. Extracted NoNpDrm folder layouts need a dedicated safe importer and must not be flattened.

Upstream project: https://github.com/Vita-emu/Vita3K-iOS

## PlayStation 2

Candidate runtime: [iPSX2](https://github.com/iPSX2/iPSX2), based on PCSX2 / ARMSX2 and adapted for iOS.

Important constraints:
- iPSX2's fast path requires JIT.
- Its interpreter fallback is documented as too slow for most games.
- This is also not a Libretro core; integration requires a native C/C++ bridge and a Metal-compatible render surface.
- BIOS must be supplied by the user. POCKETSTATION must not ship copyrighted firmware.
- Disc formats to validate: ISO and CHD first; CUE/BIN and other formats only after multi-track handling is implemented.

Upstream project: https://github.com/iPSX2/iPSX2

## Integration milestones

1. **Catalog and import groundwork** — add explicit PS2/Vita catalog entries, route VPK/PKG/ZIP and ISO/CHD imports, and clearly show that launch is unavailable. (This branch.)
2. **Build feasibility** — pin upstream revisions and prove arm64 iOS device builds in isolated CI jobs. Record licenses, submodules, build flags, binary size, and JIT requirements.
3. **Native runtime boundary** — create separate Vita and PS2 adapters. Do not force either runtime into Libretro unless upstream provides a compatible Libretro API.
4. **Frontend integration** — connect Metal rendering, audio, touch/game-controller input, pause/resume, lifecycle, save data, and per-game settings.
5. **Device validation** — test on a physical iPhone: cold boot, import, firmware/BIOS setup, game boot, controls, audio, suspend/resume, thermals, memory pressure, and both JIT-enabled and ordinary sideload behavior.
6. **Release gate** — only mark a system as bundled/ready after the IPA contains the actual runtime and a real game has passed the device test checklist.

## Current branch status

- [x] PS2 and PS Vita catalog records (not integrated).
- [x] Manual import routing for PS2 ISO/CHD and Vita VPK/PKG.
- [x] ZIP archive routing for Vita packages.
- [x] Game detail screen explains that launch is not available yet.
- [ ] Vita3K/Tsubomi native runtime.
- [ ] iPSX2/PCSX2 native runtime.
- [ ] Metal/audio/input bridges.
- [ ] Physical-device gameplay validation.

## Legal and safety

POCKETSTATION contains emulator code only. Users must provide firmware, BIOS, keys, licenses, and game dumps from hardware/content they lawfully own. Never download or bundle copyrighted game images or console firmware.

## PS2 host adapter

Подробные границы интеграции, зависимости, lifecycle, Metal host, input, BIOS/save data и no-JIT инварианты описаны в [PS2-HOST-ADAPTER-DESIGN-RU.md](PS2-HOST-ADAPTER-DESIGN-RU.md). Upstream `ios_main.mm` нельзя включать целиком: он содержит собственные `main()`/UIApplication lifecycle. Статус PS2 остаётся `notIntegrated` до device test.

## PS2 performance profiles

Карта реальных параметров PCSX2 и безопасная политика четырёх профилей описаны в [PS2-PERFORMANCE-PROFILES-RU.md](PS2-PERFORMANCE-PROFILES-RU.md). Профили пока являются планом интеграции, а не работающими настройками ядра; каждый параметр должен быть передан native adapter и проверен на устройстве. No-JIT нельзя отключать ни в одном профиле.
