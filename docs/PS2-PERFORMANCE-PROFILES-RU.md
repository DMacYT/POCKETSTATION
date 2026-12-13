# PS2 performance profiles — implementation notes

Status: researched against the pinned iPSX2 revision; not yet wired to the POCKETSTATION UI or runtime.

Pinned upstream:
- Repository: https://github.com/otti83/iPSX2
- Revision: `f6354b417efc7e48f6e51586d48e3c61749b5e7d`
- Source inspected: `src/cpp/pcsx2/Config.h` and `src/cpp/pcsx2/Pcsx2Config.cpp`

## Confirmed configuration surface

The pinned fork exposes the following real PCSX2 settings:

| UI purpose | PCSX2 section/key | Source field |
|---|---|---|
| Internal render scale | `EmuCore/GS:upscale_multiplier` | `GSOptions::UpscaleMultiplier` |
| Renderer | `EmuCore/GS:Renderer` | `GSOptions::Renderer` |
| VSync | `EmuCore/GS:VsyncEnable` | `GSOptions::VsyncEnable` |
| Anisotropic filtering | `EmuCore/GS:MaxAnisotropy` | `GSOptions::MaxAnisotropy` |
| Accurate blending | `EmuCore/GS:accurate_blending_unit` | `GSOptions::AccurateBlendingUnit` |
| Texture filtering | `EmuCore/GS:filter` | `GSOptions::TextureFiltering` |
| Hardware mipmapping | `EmuCore/GS:hw_mipmap` | `GSOptions::HWMipmap` |
| EE cycle rate | `EmuCore/Speedhacks:EECycleRate` | `SpeedhackOptions::EECycleRate` |
| EE cycle skip | `EmuCore/Speedhacks:EECycleSkip` | `SpeedhackOptions::EECycleSkip` |
| Multithreaded VU1 | `EmuCore/Speedhacks:vuThread` | `SpeedhackOptions::vuThread` |
| Fast CDVD | `EmuCore/Speedhacks:fastCDVD` | `SpeedhackOptions::fastCDVD` |
| Wait-loop optimization | `EmuCore/Speedhacks:WaitLoop` | `SpeedhackOptions::WaitLoop` |
| INTC status optimization | `EmuCore/Speedhacks:IntcStat` | `SpeedhackOptions::IntcStat` |

The exact key spelling and accepted enum values must be confirmed again when implementing the adapter against this pinned revision. The renderer must be selected from the backend actually compiled and initialized by the iOS build; the UI must not expose Vulkan/OpenGL choices if they are unavailable.

## Proposed profile policy

These are initial safe targets for testing, not benchmark-proven promises:

| Profile | Internal scale | GPU extras | CPU timing / compatibility |
|---|---:|---|---|
| Quality | 2x initially; raise only after device benchmark | Higher anisotropy and blending accuracy only when supported | Keep EE cycle rate and cycle skip at defaults |
| Balance | 1x | Basic blending, low anisotropy, mipmapping on | Keep defaults; use MTVU only if the iOS build supports it reliably |
| Performance | 1x native | Disable costly optional post-processing; low anisotropy | Keep defaults; prefer stable pacing over timing hacks |
| Super Performance | 1x native | Minimal optional GPU effects | Keep EE cycle skip at 0; reduce host-side presentation work rather than skipping emulated CPU cycles |

Why this is conservative:
- The no-JIT interpreter is expected to be the dominant CPU bottleneck. Lowering GS resolution alone cannot fix CPU-bound games.
- EE cycle skip is not a general speed boost. PCSX2's own settings description says it helps only a small subset of games and is harmful to performance most of the time.
- EE cycle-rate changes alter emulated CPU timing and can break game timing. Do not silently change them as a generic preset.
- MTVU is a real PCSX2 option, but must be benchmarked and validated for the iOS threading/runtime configuration before being enabled by default.
- Quality cannot mean arbitrary maximum values: clamp upscale and anisotropy to the Metal device and renderer capabilities, and avoid unsupported settings.

## Required adapter behavior

1. Store the selected profile in POCKETSTATION's per-game settings.
2. Translate the profile to a typed native settings structure; do not generate INI text by concatenating untrusted strings.
3. Apply settings before VM boot. Settings requiring a GS restart must trigger a controlled renderer restart or be marked as next-launch-only.
4. Keep a separate per-game override layer so a compatibility fix can override one profile field without changing the selected profile.
5. Read back the effective settings from the core and display those values, not merely the requested values.
6. Keep No-JIT enforcement independent from performance profiles. No profile may enable JIT, Dynarec, or runtime code generation.
7. Collect per-game frame time, emulation speed, CPU time, memory use, thermal state, and dropped presentation frames. Only benchmark results may justify changing defaults.

## No-JIT boundary

The profile layer must not expose CPU execution mode as a user-selectable option. The PS2 runtime remains forced to the interpreter/IV2 policy already patched in the upstream build. Performance profiles are allowed to tune graphics and safe runtime options only; they must never bypass the No-JIT clamp.

## Not yet implemented

- No POCKETSTATION UI settings are connected to these native PCSX2 fields yet.
- No PS2 game has been boot-tested in the app.
- No iPhone performance benchmarks exist yet.
- Do not advertise a profile as improving speed until measured on actual devices and games.
