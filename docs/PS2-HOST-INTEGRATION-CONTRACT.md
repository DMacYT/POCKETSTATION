# POCKETSTATION PS2 host integration contract

Pinned upstream: `otti83/iPSX2` revision `f6354b417efc7e48f6e51586d48e3c61749b5e7d`.

This document records the host responsibilities that must be implemented by POCKETSTATION before the PCSX2 archive can be considered an operational emulator. It is intentionally not a claim that the current IPA boots PS2 games.

## Ownership boundary

POCKETSTATION remains the application owner:
- SwiftUI owns navigation, game library, settings, BIOS/ISO import, lifecycle and user-facing errors.
- A single Objective-C++/C++ bridge owns the SDL window and Metal surface attached to the POCKETSTATION render view.
- `VMCoordinator` owns the VM worker thread and all VMManager lifecycle calls. Its paused loop explicitly pumps the Host CPU queue and `VMManager::IdlePollUpdate()` so queued UI work and controller polling do not starve while the game is paused.
- The upstream PCSX2 core owns emulation, GS rendering and device emulation.
- The adapter owns PCSX2 Host callbacks and translates them into POCKETSTATION services.

Do not copy upstream `ios_main.mm` into the app. It creates its own UIApplication/scene/window, SwiftUI menu and detached VM thread, which would conflict with POCKETSTATION's existing app lifecycle.

## Required startup order

1. Resolve the app container's Application Support and Documents URLs on the Swift side; pass canonical filesystem paths to the bridge. Never hard-code a developer or upstream sandbox path.
2. Create and validate the PS2 data directories (BIOS, settings, resources, cache, save states, memory cards). Keep imported user BIOS files outside the app bundle.
3. Create/load the INI settings interface. Install it with `Host::Internal::SetBaseSettingsLayer` before calling settings APIs or `Host::CommitBaseSettingChanges`.
4. Apply the no-JIT policy to all four components (EE, IOP, VU0, VU1) at settings load and boot-parameter creation. Reject any JIT selection rather than silently presenting a false UI state.
5. Initialize SDL video/audio/gamepad subsystems and create an SDL Metal window bound to the existing POCKETSTATION render UIView/CAMetalLayer. Do not create a second UIWindow or replace the root view controller.
6. Call `VMManager::Internal::CPUThreadInitialize` on the coordinator worker.
7. Load startup settings and apply them only after the settings layer and resource paths are ready.
8. Validate the selected BIOS file exists and is readable. Construct `VMBootParameters` from the selected ISO/ELF and user settings.
9. Initialize the VM, transition to Running, execute until stop/shutdown, then call VM shutdown and CPU-thread shutdown on the same worker.
10. On teardown, drain/reset the CPU task queue, stop audio, release the SDL Metal view/window and detach callbacks before allowing a subsequent boot.

## Implemented bootstrap layer (native, compile-gated)

`native/ps2/HostBootstrap.cpp` now provides the first POCKETSTATION-owned bootstrap primitive:

- Canonicalizes the app-provided writable data root and read-only bundled resource root.
- Creates the PCSX2 data folders (BIOS, ISO, logs, memory cards, save states, snapshots, cheats, patches, cache, covers, game settings, textures, input profiles, videos, INI, user resources and debugger data).
- Populates the `EmuFolders` paths instead of relying on upstream Documents-directory assumptions.
- Loads or seeds `PCSX2.ini`, then forcibly writes `EEMode/IOPMode/VU0Mode/VU1Mode=iv2` and disables the Arm64 dynarec preference.
- Installs the settings interface as the PCSX2 base layer only after its directories and INI are ready.
- Validates BIOS selection by basename, extension, size, readability and canonical parent path (rejecting path traversal/symlink escapes), then persists the selected filename into PCSX2 settings.
- Exposes a one-time `PrepareRuntime()` step for `LoadStartupSettings()` and `ApplySettings()` after the app has attached its SDL/Metal surface; it deliberately does not hold the bootstrap mutex while PCSX2 calls host callbacks.
- Builds `VMBootParameters` only after a BIOS is selected and the runtime is prepared, requiring a canonical existing file accepted by `VMManager::IsDiscFileName()`.

The settings object intentionally has process lifetime: this pinned PCSX2 revision exposes a one-way `SetBaseSettingsLayer` API and no supported detach operation. Reinitialization with a different data root is rejected rather than leaving PCSX2 with a dangling settings pointer. The helper is compiled into the native adapter archive; it is not yet called from the POCKETSTATION app, because the Swift/Objective-C++ boot bridge and real app-target linkage remain outstanding.

## Host callback bridge (native adapter)

`native/ps2/HostServices.hpp` defines the callback table that the future Objective-C++ bridge will register. `HostCallbacks.cpp` currently routes asynchronous information/error messages, confirmation, reset requests, display resize, game-list refresh, VM shutdown, URL opening and clipboard access through that table.

Safety behavior is intentionally conservative:

- A confirmation without a registered UI handler returns `false`; it never auto-accepts.
- A reset request without an app handler returns `false`.
- A VM shutdown without an app handler falls back to a stop request on the CPU thread.
- Messages fall back to the PCSX2 console; URL/clipboard requests do not pretend to succeed.
- Progress currently uses PCSX2's null progress callback until a cancellable SwiftUI progress surface is connected.

This closes part of the native Host API surface, but the callback table is not yet registered by POCKETSTATION and the render, SDL, audio and input services are still unimplemented. Do not treat the callbacks as a working app bridge yet.

## Host API implementation checklist

The pinned `pcsx2/Host.h` declares a larger API than the current minimal adapter. Implement and test each callback according to actual call sites; do not add no-op definitions merely to silence the linker.

| Area | Required behavior |
|---|---|
| CPU task queue | Keep `Host::PumpMessagesOnCPUThread` draining `iPSX2::DrainCPUThreadTasks()` on every VM execute path; reset the queue during VM destruction. |
| VM lifecycle | `RequestVMShutdown` must signal the coordinator; VM start/pause/resume/destroy notifications must update POCKETSTATION state on the main queue. |
| Messages | Info/error callbacks must dispatch to SwiftUI without blocking emulation. Confirmation must use a safe synchronous bridge only where upstream requires a return value; never auto-confirm destructive actions. |
| Settings | Install the base layer before VM startup; persist changes through the shared `HostSettings.cpp` implementation; protect direct settings access with Host's settings lock. |
| Resources | Resolve bundled read-only resources and writable per-user resources separately; implement `EnsureResourceSubdirectory` with path traversal protection. |
| Render | Acquire/release the existing POCKETSTATION render surface; resize and present callbacks must respect UIKit main-thread and GS-thread requirements. |
| Input | Map touch controls and supported game controllers to DualShock 2 pressure/axis values; disconnect devices cleanly and preserve input state across pause/resume. |
| Audio | Initialize the selected SDL/CoreAudio backend, handle route changes/interruption, and stop/join audio before destroying SDL. |
| Files/URLs | Implement file selection, URL opening and clipboard only through explicit app services; unsupported optical-drive operations must report unsupported media rather than fabricate success. |
| Progress | Provide cancellable progress reporting for BIOS/resource operations; cancellation must reach the operation, not just dismiss the UI. |

## Upstream iOS code that must not be copied blindly

The pinned upstream `ios_main.mm` includes placeholders such as empty `ReleaseRenderWindow`, VM notifications, `ReportInfoAsync`, `RequestVMShutdown`, input-device callbacks, `BeginTextInput`, `OpenURL`, and `CreateHostProgressCallback` behavior. It also contains a synchronous confirmation implementation that returns true unconditionally. Those are not acceptable production semantics for POCKETSTATION.

The upstream iOS frontend initializes its own SDL window, UIWindow, scene and root controller. POCKETSTATION must instead provide an adapter around its existing view hierarchy.

## Build and runtime acceptance gates

- [ ] PS2 core archive and adapter archive both target arm64.
- [ ] Host symbol audit has zero unresolved required Host callbacks after linking.
- [ ] Link PCSX2 and adapter into the actual POCKETSTATION app target; verify the final app binary contains the PS2 symbols.
- [ ] Package an IPA and verify the PS2 engine and required runtime resources are embedded.
- [ ] Boot to BIOS with a user-imported BIOS, no JIT, and no fatal logs.
- [ ] Boot at least one legally obtained test ISO and verify audio, touch/controller input, pause/resume and clean shutdown.
- [ ] Measure sustained frame time, thermal behavior and memory on the target iPhone before making performance claims.

A successful static-library build is not an IPA integration result. A successful IPA build is not proof of game compatibility or performance.
