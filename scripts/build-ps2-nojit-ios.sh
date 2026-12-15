#!/usr/bin/env bash
set -euo pipefail

# iPSX2 App Store interpreter lineage. Pin a reviewed upstream revision so CI
# never silently switches to a different CPU backend.
IPSX2_REPOSITORY="https://github.com/otti83/iPSX2.git"
IPSX2_REVISION="f6354b417efc7e48f6e51586d48e3c61749b5e7d"
SOURCE_DIR="$PWD/build/ipsx2-nojit-source"
BUILD_DIR="$PWD/build/ps2-nojit-xcode"

python3 scripts/test-ps2-bootstrap-contract.py

rm -rf "$SOURCE_DIR" "$BUILD_DIR"
mkdir -p build
git init "$SOURCE_DIR"
git -C "$SOURCE_DIR" remote add origin "$IPSX2_REPOSITORY"
git -C "$SOURCE_DIR" fetch --depth 1 origin "$IPSX2_REVISION"
git -C "$SOURCE_DIR" checkout --detach FETCH_HEAD

ACTUAL_REVISION="$(git -C "$SOURCE_DIR" rev-parse HEAD)"
if [[ "$ACTUAL_REVISION" != "$IPSX2_REVISION" ]]; then
  echo "Unexpected upstream revision: $ACTUAL_REVISION"
  exit 1
fi

# Enforce No-JIT in the vendored build source, not merely through default INI values.
# 1) Force the upstream entitlement clamp on every device.
# 2) Map any explicit "jit" INI value to IV2, so a stale/user-edited config cannot enable JIT.
python3 - "$SOURCE_DIR" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
repo_root = Path.cwd()
adapter_source = repo_root / "native/ps2"
adapter_target = root / "src/cpp/pocketstation-host"
if not all((adapter_source / name).is_file() for name in ("VMCoordinator.cpp", "VMCoordinator.hpp", "HostRuntime.cpp", "HostBootstrap.cpp", "HostBootstrap.hpp", "HostCallbacks.cpp", "HostServices.hpp", "PS2Bridge.cpp", "PS2Bridge.h", "PS2BridgeCHeaderSmoke.c", "PS2IOSMetalHost.mm", "PS2IOSMetalHost.h", "PS2MetalViewBridge.mm", "PS2SDLHost.mm", "HostIOSCompatibility.cpp", "PS2LinkSmoke.cpp")):
    raise SystemExit("POCKETSTATION PS2 host adapter sources are missing")
adapter_target.mkdir(parents=True, exist_ok=True)
for name in ("VMCoordinator.cpp", "VMCoordinator.hpp", "HostRuntime.cpp", "HostBootstrap.cpp", "HostBootstrap.hpp", "HostCallbacks.cpp", "HostServices.hpp", "PS2Bridge.cpp", "PS2Bridge.h", "PS2BridgeCHeaderSmoke.c", "PS2IOSMetalHost.mm", "PS2IOSMetalHost.h", "PS2MetalViewBridge.mm", "PS2SDLHost.mm", "HostIOSCompatibility.cpp", "PS2LinkSmoke.cpp"):
    (adapter_target / name).write_bytes((adapter_source / name).read_bytes())

bootstrap_cpp = (adapter_source / "HostBootstrap.cpp").read_text()
bootstrap_hpp = (adapter_source / "HostBootstrap.hpp").read_text()
for symbol in ("InitializeHostBootstrap", "PrepareRuntime", "SelectBIOSFile", "CreateBootParameters"):
    if symbol not in bootstrap_cpp or symbol not in bootstrap_hpp:
        raise SystemExit("PS2 bootstrap API audit failed: missing " + symbol)

callbacks_cpp = (adapter_source / "HostCallbacks.cpp").read_text()
services_hpp = (adapter_source / "HostServices.hpp").read_text()
for symbol in ("ReportInfoAsync", "ReportErrorAsync", "ConfirmMessage", "RequestVMShutdown",
               "RequestResizeHostDisplay", "RefreshGameListAsync", "CancelGameListRefresh",
               "RequestResetSettings", "OpenURL", "CopyTextToClipboard", "CreateHostProgressCallback"):
    if "Host::" + symbol not in callbacks_cpp:
        raise SystemExit("PS2 Host callback audit failed: missing " + symbol)
for field in ("report_message", "confirm_message", "request_vm_shutdown", "request_resize",
              "refresh_game_list", "cancel_game_list_refresh", "open_url", "copy_text_to_clipboard"):
    if field not in services_hpp:
        raise SystemExit("PS2 Host services table audit failed: missing " + field)

# iOS cannot use the upstream raw-PCAP backend (libpcap/Npcap). The PCSX2
# DEV9 factory still instantiates PCAPAdapter for PCAP enum values even when
# libpcap was not found, which leaves an unresolved constructor at final link.
# Remove only those two backend cases from this iOS-only source build; the
# portable Sockets backend remains available for emulated networking.
dev9_net = root / "src/cpp/pcsx2/DEV9/net.cpp"
net_text = dev9_net.read_text()
pcap_factory = """\t\tcase Pcsx2Config::DEV9Options::NetApi::PCAP_Bridged:
\t\tcase Pcsx2Config::DEV9Options::NetApi::PCAP_Switched:
\t\t\tna = static_cast<NetAdapter*>(new PCAPAdapter());
\t\t\tbreak;
"""
if net_text.count(pcap_factory) != 1:
    raise SystemExit("iOS DEV9 PCAP patch failed: expected exactly one PCAP adapter factory block")
net_text = net_text.replace(pcap_factory,
    "\t\t// POCKETSTATION iOS: raw PCAP is unavailable; use the Sockets backend instead.\\n", 1)
dev9_net.write_text(net_text)
if "new PCAPAdapter()" in net_text:
    raise SystemExit("iOS DEV9 PCAP patch audit failed: PCAPAdapter is still instantiated")
if "NetApi::Sockets" not in net_text:
    raise SystemExit("iOS DEV9 PCAP patch audit failed: portable Sockets backend disappeared")

# SDL's iOS event pump is main-thread-only. Keep controller state mutation on
# PCSX2's VM thread by consuming the already-pumped queue with SDL_PeepEvents.
sdl_input = root / "src/cpp/pcsx2/Input/SDLInputSource.cpp"
sdl_text = sdl_input.read_text()
if "#include <TargetConditionals.h>" not in sdl_text:
    include_marker = '#include "Host.h"'
    if sdl_text.count(include_marker) != 1:
        raise SystemExit("SDL input main-thread patch failed: Host.h include marker not found")
    sdl_text = sdl_text.replace(include_marker, include_marker +
        '\n#ifdef __APPLE__\n#include <TargetConditionals.h>\n#endif', 1)
old_poll = """void SDLInputSource::PollEvents()
{
#if defined(iPSX2_MACOS)
	// [V34] On macOS native, AppKit forbids event pump from non-main threads.
	// ios_main.mm's main loop already pumps SDL events; VM thread must skip.
	return;
#else
	for (;;)
	{
		SDL_Event ev;
		if (SDL_PollEvent(&ev))
			ProcessSDLEvent(&ev);
		else
			break;
	}
#endif
}"""
new_poll = """void SDLInputSource::PollEvents()
{
#if defined(iPSX2_MACOS)
	// macOS host pumps events from its main loop.
	return;
#elif defined(__APPLE__) && TARGET_OS_IPHONE
	// POCKETSTATION: SDL_PumpEvents runs on UIKit's main thread. Consume the
	// queued events here on the VM thread; avoid APIs that implicitly pump
	// UIKit events from this worker thread.
	SDL_Event ev;
	while (SDL_PeepEvents(&ev, 1, SDL_GETEVENT,
		SDL_EVENT_JOYSTICK_AXIS_MOTION, SDL_EVENT_JOYSTICK_UPDATE_COMPLETE) > 0)
		ProcessSDLEvent(&ev);
	while (SDL_PeepEvents(&ev, 1, SDL_GETEVENT,
		SDL_EVENT_GAMEPAD_AXIS_MOTION, SDL_EVENT_GAMEPAD_STEAM_HANDLE_UPDATED) > 0)
		ProcessSDLEvent(&ev);
#else
	for (;;)
	{
		SDL_Event ev;
		if (SDL_PollEvent(&ev))
			ProcessSDLEvent(&ev);
		else
			break;
	}
#endif
}"""
if sdl_text.count(old_poll) != 1:
    raise SystemExit("SDL input main-thread patch failed: expected exactly one PollEvents implementation")
patched_sdl_text = sdl_text.replace(old_poll, new_poll, 1)
sdl_input.write_text(patched_sdl_text)
if "TARGET_OS_IPHONE" not in patched_sdl_text or "SDL_PeepEvents" not in patched_sdl_text:
    raise SystemExit("SDL input main-thread patch audit failed: patched source is missing the iOS guard or queued-event pump")
poll_start = patched_sdl_text.index("void SDLInputSource::PollEvents()")
poll_body = patched_sdl_text[poll_start:patched_sdl_text.index("\n}", poll_start)]
ios_start = poll_body.index("#elif defined(__APPLE__) && TARGET_OS_IPHONE")
ios_end = poll_body.index("#else", ios_start)
ios_branch = poll_body[ios_start:ios_end]
if "SDL_PollEvent" in ios_branch:
    raise SystemExit("SDL input main-thread patch audit failed: iOS branch still invokes SDL_PollEvent")
if "SDL_PeepEvents" not in ios_branch:
    raise SystemExit("SDL input main-thread patch audit failed: iOS branch does not consume queued SDL events")

darwin = root / "src/cpp/common/Darwin/DarwinMisc.cpp"
vm = root / "src/cpp/pcsx2/VMManager.cpp"

d = darwin.read_text()
old_d = "int DarwinMisc::iPSX2_FORCE_EE_INTERP = 0;"
new_d = "int DarwinMisc::iPSX2_FORCE_EE_INTERP = 1; // POCKETSTATION: hard No-JIT policy"
if d.count(old_d) != 1:
    raise SystemExit("No-JIT patch failed: expected exactly one FORCE_EE_INTERP default")
darwin.write_text(d.replace(old_d, new_d, 1))

v = vm.read_text()
old_v = 'if (v == "jit")    return ENG_JIT;'
new_v = 'if (v == "jit")    return ENG_IV2; // POCKETSTATION: never select JIT'
if v.count(old_v) != 1:
    raise SystemExit("No-JIT patch failed: expected exactly one JIT mode parser")
vm.write_text(v.replace(old_v, new_v, 1))

# Verify the force flag reaches the all-engine entitlement clamp. This is
# deliberately stricter than checking defaults: stale INI values must not
# restore EE/IOP/VU0/VU1 recompiler execution.
vm_text = vm.read_text()
required = [
    "if (DarwinMisc::iPSX2_FORCE_EE_INTERP)",
    "if (ee_mode  == ENG_JIT) ee_mode  = ENG_IV2;",
    "if (iop_mode == ENG_JIT) iop_mode = ENG_IV2;",
    "if (vu0_mode == ENG_JIT) vu0_mode = ENG_IV2;",
    "if (vu1_mode == ENG_JIT) vu1_mode = ENG_IV2;",
]
missing = [line for line in required if line not in vm_text]
if missing:
    raise SystemExit("No-JIT verification failed; upstream CPU clamp changed: " + repr(missing))

# The force-clamp must precede and exclude the developer-only force-JIT path.
clamp_at = vm_text.index("if (DarwinMisc::iPSX2_FORCE_EE_INTERP)")
force_jit_at = vm_text.find("else if (!iPSX2_IsSafeOnlyEnabled() && DarwinMisc::iPSX2_FORCE_JIT_VERIFY)", clamp_at)
if force_jit_at < 0:
    raise SystemExit("No-JIT verification failed: expected mutually exclusive FORCE_JIT_VERIFY branch")
if "POCKETSTATION: hard No-JIT policy" not in darwin.read_text():
    raise SystemExit("No-JIT verification failed: Darwin force flag missing")
if 'if (v == "jit")    return ENG_IV2; // POCKETSTATION: never select JIT' not in vm_text:
    raise SystemExit("No-JIT verification failed: explicit JIT INI clamp missing")

# The upstream iOS CMake branch declares only C/CXX at project() time, but
# its iPSX2 app target contains .mm sources. Explicitly enable both Apple
# Objective-C languages before declaring that target, as the macOS branch does.
cmake_file = root / "src/cpp/CMakeLists.txt"
cmake_text = cmake_file.read_text()
ios_marker = 'if(CMAKE_SYSTEM_NAME STREQUAL "iOS")'
ios_positions = []
search_from = 0
while True:
    position = cmake_text.find(ios_marker, search_from)
    if position < 0:
        break
    ios_positions.append(position)
    search_from = position + len(ios_marker)
app_target = cmake_text.find("add_executable(iPSX2")
if not ios_positions or app_target < 0:
    raise SystemExit("iOS CMake language patch failed: iOS branch or app target not found")
# The file has an earlier iOS architecture branch and a later app-target branch.
# Patch the nearest enclosing iOS branch immediately before add_executable().
ios_start = max(position for position in ios_positions if position < app_target)
ios_section = cmake_text[ios_start:app_target]
required_languages = ("enable_language(OBJC)", "enable_language(OBJCXX)")
if not all(language in ios_section for language in required_languages):
    insertion = ios_start + len(ios_marker)
    cmake_text = (cmake_text[:insertion] +
                  '\n    enable_language(OBJC)\n    enable_language(OBJCXX)' +
                  cmake_text[insertion:])
    cmake_file.write_text(cmake_text)
    ios_section = cmake_text[insertion:app_target]
missing_languages = [language for language in required_languages if language not in ios_section]
if missing_languages:
    raise SystemExit("iOS CMake language audit failed: " + repr(missing_languages))

# Add a separately-built POCKETSTATION VM coordinator archive. It is intentionally
# not linked into iPSX2.app: this milestone verifies the native adapter against
# the pinned PCSX2 headers without importing the upstream app lifecycle.
adapter_marker = "add_subdirectory(pcsx2)"
adapter_cmake = '''
# POCKETSTATION-owned VM worker; host callbacks/render/audio are supplied by the
# eventual POCKETSTATION host and are deliberately not borrowed from ios_main.mm.
if(NOT TARGET POCKETSTATION_PS2_HOST_ADAPTER)
    add_library(POCKETSTATION_PS2_HOST_ADAPTER STATIC
        pocketstation-host/VMCoordinator.cpp
        pocketstation-host/HostRuntime.cpp
        pocketstation-host/HostBootstrap.cpp
        pocketstation-host/HostCallbacks.cpp
        pocketstation-host/PS2BridgeCHeaderSmoke.c
        pocketstation-host/PS2IOSMetalHost.mm
        pocketstation-host/PS2MetalViewBridge.mm
        pocketstation-host/PS2SDLHost.mm
        pocketstation-host/HostIOSCompatibility.cpp
        HostCpuQueue.cpp
        HostSettings.cpp
    )
    # PCSX2 already compiles DEV9/pcap_io.cpp into its PCSX2 target; do not
    # compile it a second time in the host adapter. The adapter references the
    # implementation through the linked PCSX2 target.
    # Export the exact upstream SDL3 and Apple rendering dependencies through
    # the adapter's link interface. The eventual app target must link these too.
    target_link_libraries(POCKETSTATION_PS2_HOST_ADAPTER
        PUBLIC PCSX2 SDL3::SDL3
        "-framework UIKit"
        "-framework Metal"
        "-framework MetalKit"
        "-framework QuartzCore"
        "-framework CoreGraphics"
        "-framework CoreText"
        "-framework AudioToolbox"
        "-framework AVFoundation"
        "-framework GameController"
    )
    # The upstream PCSX2 targets disable C++ exceptions globally. The POCKETSTATION
    # worker uses guarded lifecycle cleanup, so explicitly re-enable exceptions
    # for this adapter target only.
    target_compile_options(POCKETSTATION_PS2_HOST_ADAPTER PRIVATE -fexceptions)
    target_include_directories(POCKETSTATION_PS2_HOST_ADAPTER PRIVATE
        ${CMAKE_SOURCE_DIR}
        ${CMAKE_SOURCE_DIR}/common
        ${CMAKE_SOURCE_DIR}/pcsx2
        ${CMAKE_SOURCE_DIR}/3rdparty/SDL3/include
        ${CMAKE_SOURCE_DIR}/3rdparty/fmt/include
        ${CMAKE_SOURCE_DIR}/3rdparty/simpleini/include # INISettingsInterface includes SimpleIni.h directly
    )
    set_source_files_properties(pocketstation-host/PS2IOSMetalHost.mm pocketstation-host/PS2MetalViewBridge.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
    set_source_files_properties(pocketstation-host/PS2SDLHost.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
    set_target_properties(POCKETSTATION_PS2_HOST_ADAPTER PROPERTIES
        CXX_STANDARD 20
        CXX_STANDARD_REQUIRED YES
        OBJCXX_STANDARD 20
        OBJCXX_STANDARD_REQUIRED YES
    )
endif()

# A final-link smoke executable forces the linker to pull every public bridge
# entry point and the Metal view factory. This catches unresolved host symbols
# that a successful static-archive build cannot detect. It is never packaged.
if(NOT TARGET POCKETSTATION_PS2_LINK_SMOKE)
    add_executable(POCKETSTATION_PS2_LINK_SMOKE pocketstation-host/PS2LinkSmoke.cpp pocketstation-host/PS2Bridge.cpp)
    target_link_libraries(POCKETSTATION_PS2_LINK_SMOKE PRIVATE POCKETSTATION_PS2_HOST_ADAPTER)
    # The bridge uses guarded C ABI calls and must be compiled with exceptions enabled,
    # even though the upstream PCSX2 core itself is built with -fno-exceptions.
    target_compile_options(POCKETSTATION_PS2_LINK_SMOKE PRIVATE -fexceptions)
    target_include_directories(POCKETSTATION_PS2_LINK_SMOKE PRIVATE
        pocketstation-host
        ${CMAKE_SOURCE_DIR}
        ${CMAKE_SOURCE_DIR}/common
        ${CMAKE_SOURCE_DIR}/pcsx2
        ${CMAKE_SOURCE_DIR}/3rdparty/SDL3/include
        ${CMAKE_SOURCE_DIR}/3rdparty/fmt/include
        ${CMAKE_SOURCE_DIR}/3rdparty/simpleini/include
    )
    set_target_properties(POCKETSTATION_PS2_LINK_SMOKE PROPERTIES
        CXX_STANDARD 20
        CXX_STANDARD_REQUIRED YES
    )
endif()
'''
if cmake_text.count(adapter_marker) != 1:
    raise SystemExit("Host adapter CMake patch failed: expected one PCSX2 target declaration")
if "POCKETSTATION_PS2_HOST_ADAPTER" not in cmake_text:
    cmake_text = cmake_text.replace(adapter_marker, adapter_marker + "\n" + adapter_cmake, 1)
    cmake_file.write_text(cmake_text)
if "add_library(POCKETSTATION_PS2_HOST_ADAPTER STATIC" not in cmake_text:
    raise SystemExit("Host adapter CMake target was not added")
if "target_compile_options(POCKETSTATION_PS2_HOST_ADAPTER PRIVATE -fexceptions)" not in cmake_text:
    raise SystemExit("Host adapter CMake audit failed: C++ exceptions are disabled")
if "pocketstation-host/HostRuntime.cpp" not in cmake_text or "pocketstation-host/HostBootstrap.cpp" not in cmake_text or "pocketstation-host/HostCallbacks.cpp" not in cmake_text or "pocketstation-host/PS2BridgeCHeaderSmoke.c" not in cmake_text or "HostCpuQueue.cpp" not in cmake_text or "HostSettings.cpp" not in cmake_text:
    raise SystemExit("Host adapter CMake audit failed: CPU queue/settings sources are missing")
if "pocketstation-host/PS2IOSMetalHost.mm" not in cmake_text or "pocketstation-host/PS2MetalViewBridge.mm" not in cmake_text or "OBJCXX_STANDARD 20" not in cmake_text:
    raise SystemExit("Host adapter CMake audit failed: Objective-C++ Metal host source is missing")
if "pocketstation-host/PS2SDLHost.mm" not in cmake_text or "pocketstation-host/PS2MetalViewBridge.mm" not in cmake_text or "pocketstation-host/HostIOSCompatibility.cpp" not in cmake_text:
    raise SystemExit("Host adapter CMake audit failed: SDL3 audio/gamepad host source is missing")
if "SDL3::SDL3" not in cmake_text or "framework Metal" not in cmake_text or "framework AVFoundation" not in cmake_text or "framework CoreText" not in cmake_text:
    raise SystemExit("Host adapter CMake audit failed: SDL3/Metal/audio dependencies are missing")
if "${CMAKE_SOURCE_DIR}/3rdparty/SDL3/include" not in cmake_text:
    raise SystemExit("Host adapter CMake audit failed: SDL3 headers are missing")

print("POCKETSTATION No-JIT audit passed: EE, IOP, VU0 and VU1 JIT modes are clamped to IV2.")
print("iOS app target language audit passed: Objective-C and Objective-C++ enabled.")
PY

# The pinned upstream SwiftUI target declares Swift 6.0. Xcode 16.4 diagnoses
# Timer closures as Sendable, so UI state mutations must hop explicitly to MainActor.
# Apply narrow, exact compatibility patches rather than weakening concurrency checking.
python3 - "$SOURCE_DIR" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1]) / "src/swift"

cover = root / "Views/CoverDownloadView.swift"
text = cover.read_text()
old = """        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            progress = Int(iPSX2Bridge.coverDownloadProgress())
        }
"""
new = """        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            let currentProgress = Int(iPSX2Bridge.coverDownloadProgress())
            Task { @MainActor in
                progress = currentProgress
            }
        }
"""
if text.count(old) != 1:
    raise SystemExit("Swift 6 compatibility patch failed: CoverDownloadView timer block changed")
cover.write_text(text.replace(old, new, 1))

gamepad = root / "Views/Settings/GamepadSettingsView.swift"
text = gamepad.read_text()
old = """            let captured = iPSX2Bridge.capturedButton()
            if captured >= 0 {
                iPSX2Bridge.setButtonMapping(Int32(ps2Index), toSDLButton: captured)
                stopCapture()
                mappingVersion += 1
            }
"""
new = """            let captured = iPSX2Bridge.capturedButton()
            if captured >= 0 {
                Task { @MainActor in
                    iPSX2Bridge.setButtonMapping(Int32(ps2Index), toSDLButton: captured)
                    stopCapture()
                    mappingVersion += 1
                }
            }
"""
if text.count(old) != 1:
    raise SystemExit("Swift 6 compatibility patch failed: GamepadSettingsView capture block changed")
gamepad.write_text(text.replace(old, new, 1))
print("Swift 6 MainActor callback audit passed for the two upstream Timer closures.")
PY

# This builds the PCSX2 engine library only, not the upstream iPSX2 app.
# The upstream App Store configuration uses IV2/interpreter modes and removes
# JIT from the UI. The library is not linked into POCKETSTATION until its
# Objective-C++ bridge and runtime lifecycle have been adapted and tested.
cmake -S "$SOURCE_DIR/src/cpp" -B "$BUILD_DIR" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
  -DiPSX2_REAL_DEVICE=ON \
  -DUSE_VULKAN=OFF \
  -DLTO_PCSX2_CORE=OFF \
  -DENABLE_TESTS=OFF \
  -DENABLE_GSRUNNER=OFF \
  -DCMAKE_BUILD_TYPE=Release

cmake --build "$BUILD_DIR" --target PCSX2 --config Release --parallel 3

# Compile the POCKETSTATION-owned VM worker against the exact pinned PCSX2 headers.
# This is a native compile milestone, not proof that the app host callbacks are linked.
cmake --build "$BUILD_DIR" --target POCKETSTATION_PS2_HOST_ADAPTER --config Release --parallel 3

# Unlike archive compilation, this resolves the full transitive PCSX2/SDL3
# dependency graph and the adapter host symbols in one iOS arm64 link.
ARTIFACT_DIR="$PWD/build/ps2-nojit"
LINK_SMOKE_LOG="$BUILD_DIR/PS2-LINK-SMOKE-BUILD.log"
cmake --build "$BUILD_DIR" --target POCKETSTATION_PS2_LINK_SMOKE --config Release --verbose --parallel 3 2>&1 | tee "$LINK_SMOKE_LOG"
python3 scripts/extract-ps2-link-manifest.py "$LINK_SMOKE_LOG" "$BUILD_DIR" "$BUILD_DIR"
LINK_SMOKE_BINARY="$(find "$BUILD_DIR" -type f -name 'POCKETSTATION_PS2_LINK_SMOKE' -print -quit)"
if [[ -z "$LINK_SMOKE_BINARY" || ! -s "$LINK_SMOKE_BINARY" ]]; then
  echo "PS2 final-link smoke executable was not produced."
  find "$BUILD_DIR" -maxdepth 7 -type f -name '*LINK_SMOKE*' -print
  exit 1
fi
lipo "$LINK_SMOKE_BINARY" -verify_arch arm64

HOST_ADAPTER_LIBRARY="$(find "$BUILD_DIR" -type f -name 'libPOCKETSTATION_PS2_HOST_ADAPTER.a' -print -quit)"
if [[ -z "$HOST_ADAPTER_LIBRARY" || ! -s "$HOST_ADAPTER_LIBRARY" ]]; then
  echo "POCKETSTATION PS2 VM coordinator archive was not produced."
  find "$BUILD_DIR" -maxdepth 7 -type f -name '*.a' -print
  exit 1
fi
lipo "$HOST_ADAPTER_LIBRARY" -verify_arch arm64

LIBRARY="$(find "$BUILD_DIR" -type f -name 'libPCSX2.a' -print -quit)"
if [[ -z "$LIBRARY" || ! -s "$LIBRARY" ]]; then
  echo "PCSX2 static library was not produced."
  find "$BUILD_DIR" -maxdepth 5 -type f \( -name '*.a' -o -name '*.dylib' \) -print
  exit 1
fi

lipo "$LIBRARY" -verify_arch arm64

# Produce a concrete inventory of unresolved upstream Host callbacks and which
# ones the current POCKETSTATION adapter already supplies. This is diagnostic:
# missing callbacks are expected until the Metal/SDL/input/audio host is complete.
xcrun nm -u "$LIBRARY" > "$BUILD_DIR/pcsx2-undefined-symbols.txt"
# PCSX2 itself implements many Host namespace functions in Host.cpp. Include
# those definitions as well as adapter definitions, otherwise the report would
# incorrectly label core-internal references as missing frontend callbacks.
xcrun nm -gU "$LIBRARY" > "$BUILD_DIR/pcsx2-defined-symbols.txt"
xcrun nm -gU "$HOST_ADAPTER_LIBRARY" > "$BUILD_DIR/host-adapter-defined-symbols.txt"
python3 - "$BUILD_DIR/pcsx2-undefined-symbols.txt" "$BUILD_DIR/pcsx2-defined-symbols.txt" "$BUILD_DIR/host-adapter-defined-symbols.txt" "$BUILD_DIR/PS2-HOST-SYMBOL-AUDIT.txt" <<'PY'
from pathlib import Path
import sys

undefined_path, core_defined_path, adapter_defined_path, report_path = map(Path, sys.argv[1:])
def host_symbols(path):
    found = set()
    for line in path.read_text(errors="replace").splitlines():
        fields = line.split()
        if not fields:
            continue
        symbol = fields[-1]
        if symbol.startswith(("__ZN4Host", "_ZN4Host")):
            found.add(symbol)
    return found

undefined = host_symbols(undefined_path)
core_defined = host_symbols(core_defined_path)
adapter_defined = host_symbols(adapter_defined_path)
provided_by_core = undefined & core_defined
provided_by_adapter = (undefined - core_defined) & adapter_defined
missing = sorted(undefined - core_defined - adapter_defined)
lines = [
    "PCSX2 unresolved Host namespace symbol audit",
    f"Referenced Host symbols: {len(undefined)}",
    f"Resolved inside PCSX2 archive: {len(provided_by_core)}",
    f"Resolved by POCKETSTATION adapter: {len(provided_by_adapter)}",
    f"Still missing after core + adapter: {len(missing)}",
    "",
    "RESOLVED INSIDE PCSX2:",
    *sorted(provided_by_core),
    "",
    "RESOLVED BY POCKETSTATION ADAPTER:",
    *sorted(provided_by_adapter),
    "",
    "MISSING:",
    *missing,
]
report_path.write_text("\n".join(lines) + "\n")
print("\n".join(lines[:5]))
PY

ARTIFACT_DIR="$PWD/build/ps2-nojit"
mkdir -p "$ARTIFACT_DIR/lib"
for manifest in PS2-LINK-DEPENDENCIES.txt PS2-LINK-SYSTEM-FLAGS.txt PS2-LINK-COMMAND-AUDIT.txt; do
  test -s "$BUILD_DIR/$manifest"
  cp "$BUILD_DIR/$manifest" "$ARTIFACT_DIR/$manifest"
done
cp "$BUILD_DIR/PS2-HOST-SYMBOL-AUDIT.txt" "$ARTIFACT_DIR/PS2-HOST-SYMBOL-AUDIT.txt"
cp "$LIBRARY" "$ARTIFACT_DIR/libPCSX2.a"
cp "$HOST_ADAPTER_LIBRARY" "$ARTIFACT_DIR/libPOCKETSTATION_PS2_HOST_ADAPTER.a"
{
  echo "Final-link smoke: SUCCESS"
  echo "Target: POCKETSTATION_PS2_LINK_SMOKE"
  echo "Architecture: arm64"
  echo "Linked: POCKETSTATION_PS2_HOST_ADAPTER + PCSX2 + transitive SDL3/static dependencies"
  echo "Role: link-only probe; executable is NOT shipped or launched"
} > "$ARTIFACT_DIR/PS2-LINK-SMOKE-REPORT.txt"

# Ship the public C headers beside the archives so the app target can consume
# the exact ABI that was compiled and audited in this build.
mkdir -p "$ARTIFACT_DIR/include"
cp "$PWD/native/ps2/PS2Bridge.h" "$ARTIFACT_DIR/include/PS2Bridge.h"
cp "$PWD/native/ps2/PS2IOSMetalHost.h" "$ARTIFACT_DIR/include/PS2IOSMetalHost.h"

# Verify the platform-host exports in the adapter archive. The Swift-facing
# lifecycle bridge is compiled directly into the app and link-smoke target, not
# force-loaded from this archive (which would create duplicate definitions).
xcrun nm -gU "$ARTIFACT_DIR/libPOCKETSTATION_PS2_HOST_ADAPTER.a" > "$ARTIFACT_DIR/PS2-ADAPTER-EXPORTED-SYMBOLS.txt"
required_bridge_symbols=(
  ps2_host_initialize_platform
  ps2_host_pump_events
  ps2_host_touch_button
  ps2_host_touch_axis
  ps2_host_shutdown_platform
)
for symbol in "${required_bridge_symbols[@]}"; do
  if ! grep -Eq "[[:space:]]_?${symbol}$" "$ARTIFACT_DIR/PS2-ADAPTER-EXPORTED-SYMBOLS.txt"; then
    echo "PS2 adapter is missing exported C ABI symbol: $symbol"
    exit 1
  fi
done
public_abi_symbols=(
  ps2_host_initialize_platform ps2_host_pump_events ps2_host_touch_button
  ps2_host_touch_axis ps2_host_shutdown_platform ps2_host_initialize
  ps2_host_prepare_runtime ps2_host_select_bios ps2_host_start_game
  ps2_host_request_stop ps2_host_join ps2_host_state
  ps2_host_set_callbacks ps2_host_clear_callbacks
)
printf '%s\n' "${public_abi_symbols[@]}" > "$ARTIFACT_DIR/PS2-PUBLIC-ABI-SYMBOLS.txt"
{
  echo "POCKETSTATION VM coordinator: COMPILED against pinned PCSX2 headers"
  echo "Archive: libPOCKETSTATION_PS2_HOST_ADAPTER.a"
  echo "C ABI ownership: platform SDL/Metal functions live in this archive; VM lifecycle bridge is app-compiled"
  echo "Integration: host adapter archive is linked in exact dependency order; Swift-facing PS2Bridge.cpp is compiled directly into the app target"
  echo "Included host support: CPU-thread pump/queue, sandbox and BIOS/ISO bootstrap, no-JIT settings, app callback bridge, SDL3 audio/gamepad, main-thread event pump and AVAudioSession initialization"
  echo "Included Metal host: POCKETSTATION-owned CAMetalLayer UIView factory, UIKit-safe render-window acquisition and GS lifecycle callbacks"
  echo "Included app bridge: SwiftUI UIViewRepresentable + UIKit CAMetalLayer view factory in the POCKETSTATION app target"
  echo "Swift app bridge: initializes SDL/audio, prepares PCSX2, selects user BIOS, starts/stops VM and pumps SDL events on main thread"
  echo "Included touch input: SDL virtual DualShock 2 gamepad buttons and analog axes; remaining validation: physical GameController mapping, PCM audio and on-device rendering/game validation"
} > "$ARTIFACT_DIR/POCKETSTATION-HOST-ADAPTER-REPORT.txt"

# Collect static dependencies emitted by the PCSX2 target's build graph.
python3 - "$BUILD_DIR" "$ARTIFACT_DIR/lib" "$ARTIFACT_DIR/STATIC-LIBRARIES.txt" <<'PY'
from pathlib import Path
import shutil
import subprocess
import sys

build, out, manifest = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
libraries = sorted(p for p in build.rglob("*.a") if p.is_file())
if not libraries:
    raise SystemExit("No static libraries found in the Xcode build tree")
seen = {}
lines = []
for source in libraries:
    subprocess.run(["lipo", str(source), "-verify_arch", "arm64"], check=True)
    name = source.name
    if name in seen and seen[name] != source:
        raise SystemExit(f"Duplicate static library basename: {name}")
    seen[name] = source
    if name != "libPCSX2.a":
        shutil.copy2(source, out / name)
    lines.append(f"{name}\t{source.relative_to(build)}")
manifest.write_text("\n".join(lines) + "\n")
print(f"Collected {len(libraries)} static libraries (including PCSX2).")
PY

printf '%s\n' "$ACTUAL_REVISION" > "$ARTIFACT_DIR/UPSTREAM-REVISION.txt"
cat > "$ARTIFACT_DIR/BUILD-CONFIG.txt" <<'CONFIG'
Target: iOS device / arm64
Configuration: Release
Upstream: otti83/iPSX2
CPU execution policy: hard-patched interpreter/IV2 only; JIT mode parser is clamped
Renderer: upstream PCSX2 Metal backend; POCKETSTATION CAMetalLayer host surface compiled into adapter, SwiftUI registration pending
Deployment target: iOS 18.0
Artifact: PCSX2 engine, static dependencies in actual link order, runtime resources, public C headers and exported ABI audit; consumed by POCKETSTATION IPA workflow
No-JIT enforcement: DarwinMisc force flag + JIT INI mode mapped to IV2
CONFIG

# Validate the produced archive rather than trusting the CMake exit code alone.
ARCHIVE_MEMBERS="$ARTIFACT_DIR/PCSX2-ARCHIVE-MEMBERS.txt"
xcrun ar -t "$ARTIFACT_DIR/libPCSX2.a" > "$ARCHIVE_MEMBERS"
if [[ ! -s "$ARCHIVE_MEMBERS" ]]; then
  echo "PCSX2 archive is empty."
  exit 1
fi

# Record exported symbols for later host-adapter work and reproducible audits.
xcrun nm -gU "$ARTIFACT_DIR/libPCSX2.a" > "$ARTIFACT_DIR/PCSX2-EXPORTED-SYMBOLS.txt"
if [[ ! -s "$ARTIFACT_DIR/PCSX2-EXPORTED-SYMBOLS.txt" ]]; then
  echo "PCSX2 archive contains no exported symbols."
  exit 1
fi

{
  echo "Archive: libPCSX2.a"
  echo "Architecture: arm64"
  echo "Archive members: $(wc -l < "$ARCHIVE_MEMBERS" | tr -d ' ')"
  echo "Exported symbol records: $(wc -l < "$ARTIFACT_DIR/PCSX2-EXPORTED-SYMBOLS.txt" | tr -d ' ')"
  echo "Upstream revision: $ACTUAL_REVISION"
  echo "No-JIT policy: interpreter/IV2 selection enforced for EE, IOP, VU0, VU1"
  echo "Runtime proof: NOT PERFORMED; no game boot or FPS claim"
} > "$ARTIFACT_DIR/PS2-CORE-REPORT.txt"

# SHA-256 manifest is generated after every artifact/report has been staged.
file "$ARTIFACT_DIR/libPCSX2.a"
# Build the complete upstream iPSX2 iOS app as a separate reference artifact.
# This intentionally does NOT embed its app entry point into POCKETSTATION. It validates
# the upstream SDL3/Metal host, ObjC++ bridge, Swift frontend and bundled resources so
# a POCKETSTATION-owned adapter can be designed against a known-good reference build.
echo "Building upstream iPSX2 app reference target (separate app bundle)..."
cmake --build "$BUILD_DIR" --target iPSX2 --config Release --parallel 3

UPSTREAM_APP="$(find "$BUILD_DIR" -type d -name 'iPSX2.app' -print -quit)"
if [[ -z "$UPSTREAM_APP" || ! -d "$UPSTREAM_APP" ]]; then
  echo "Upstream iPSX2 app target built but its .app bundle was not found."
  find "$BUILD_DIR" -maxdepth 7 -type d -name '*.app' -print
  exit 1
fi

APP_EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$UPSTREAM_APP/Info.plist")"
if [[ -z "$APP_EXECUTABLE" || ! -s "$UPSTREAM_APP/$APP_EXECUTABLE" ]]; then
  echo "Upstream iPSX2 app bundle has no valid executable."
  exit 1
fi
lipo "$UPSTREAM_APP/$APP_EXECUTABLE" -verify_arch arm64
mkdir -p "$ARTIFACT_DIR/upstream-reference"
ditto "$UPSTREAM_APP" "$ARTIFACT_DIR/upstream-reference/iPSX2.app"
UPSTREAM_RESOURCES="$(find "$UPSTREAM_APP" -maxdepth 3 -type d -name Resources -print -quit)"
mkdir -p "$ARTIFACT_DIR/resources"
if [[ -n "$UPSTREAM_RESOURCES" && -d "$UPSTREAM_RESOURCES" ]]; then
  # Some iOS Xcode configurations place bundle resources directly at the
  # .app root instead of creating a Resources/ directory.
  RESOURCE_ROOT="$UPSTREAM_RESOURCES"
else
  echo "Upstream iPSX2 app has no Resources directory; checking its bundle root."
  RESOURCE_ROOT="$UPSTREAM_APP"
fi
for resource in GameIndex.yaml game_controller_db.txt cover-placeholder.png patches.zip; do
  if [[ ! -s "$RESOURCE_ROOT/$resource" ]]; then
    echo "Required PCSX2 runtime resource is missing from app bundle: $resource"
    exit 1
  fi
  cp "$RESOURCE_ROOT/$resource" "$ARTIFACT_DIR/resources/$resource"
done
for directory in sounds fullscreenui fonts icons; do
  if [[ -d "$RESOURCE_ROOT/$directory" ]]; then
    ditto "$RESOURCE_ROOT/$directory" "$ARTIFACT_DIR/resources/$directory"
  fi
done
for resource in GameIndex.yaml game_controller_db.txt cover-placeholder.png; do
  if [[ ! -s "$ARTIFACT_DIR/resources/$resource" ]]; then
    echo "Required PCSX2 runtime resource is missing: $resource"
    exit 1
  fi
done
if [[ ! -s "$ARTIFACT_DIR/resources/patches.zip" ]]; then
  echo "Required PCSX2 patches.zip resource is missing."
  exit 1
fi

{
  echo "Upstream iOS app target: BUILD SUCCEEDED"
  echo "Bundle: upstream-reference/iPSX2.app"
  echo "Executable: $APP_EXECUTABLE"
  echo "Architecture: arm64"
  echo "Role: reference-only; NOT embedded in POCKETSTATION"
  echo "Runtime resources: copied to resources/ for POCKETSTATION app target"
  echo "Contains upstream app entry point and lifecycle; do not merge as a second app."
} > "$ARTIFACT_DIR/UPSTREAM-APP-REFERENCE-REPORT.txt"
# Generate the manifest only after the engine, adapter, reports, manifests and
# upstream reference bundle are all present. The verifier requires every
# required top-level artifact to be covered by this final checksum list.
find "$ARTIFACT_DIR" -type f ! -name 'SHA256SUMS.txt' -exec shasum -a 256 {} \; > "$ARTIFACT_DIR/SHA256SUMS.txt"

echo "PS2 engine and separate upstream iPSX2 reference app built. Neither proves POCKETSTATION runtime integration or game boot."
