#!/usr/bin/env python3
"""Static contract tests for the POCKETSTATION-owned PCSX2 bootstrap."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
HEADER = (ROOT / "native/ps2/HostBootstrap.hpp").read_text()
SOURCE = (ROOT / "native/ps2/HostBootstrap.cpp").read_text()
COORDINATOR = (ROOT / "native/ps2/VMCoordinator.cpp").read_text()
SCRIPT = (ROOT / "scripts/build-ps2-nojit-ios.sh").read_text()
PS2_WORKFLOW_FILE = ROOT / ".github/workflows/ps2-nojit-core.yml"
PS2_WORKFLOW = PS2_WORKFLOW_FILE.read_text()
IPA_WORKFLOW = (ROOT / ".github/workflows/ios-ipa.yml").read_text()
PROJECT_SPEC = (ROOT / "project.yml").read_text()
LINK_EXTRACTOR = (ROOT / "scripts/extract-ps2-link-manifest.py").read_text()
XCCONFIG_GENERATOR = (ROOT / "scripts/generate-ps2-xcconfig.py").read_text()
APP_VIEW = (ROOT / "POCKETSTATION/ContentView.swift").read_text()
SWIFT_PS2_CONTROLLER = (ROOT / "POCKETSTATION/PS2RuntimeController.swift").read_text()
PS2_PLATFORM_SOURCE = (ROOT / "native/ps2/PS2SDLHost.mm").read_text()
BIOS_SETTINGS_VIEW = APP_VIEW[APP_VIEW.index('section("PlayStation 2 BIOS"'):APP_VIEW.index('section("Режим без JIT"')]
CALLBACKS = (ROOT / "native/ps2/HostCallbacks.cpp").read_text()
SERVICES = (ROOT / "native/ps2/HostServices.hpp").read_text()

required_api = (
    "InitializeHostBootstrap",
    "PrepareRuntime",
    "SelectBIOSFile",
    "CreateBootParameters",
    "GetHostDataRoot",
)
for name in required_api:
    assert re.search(r"\b" + name + r"\s*\(", HEADER), f"missing declaration: {name}"
    assert re.search(r"\b" + name + r"\s*\(", SOURCE), f"missing implementation: {name}"

# The Swift importer stores BIOS under Application Support/POCKETSTATION/PS2/BIOS.
# The bridge passes the PS2 directory as data_root, so the native folder must be BIOS.
assert '"BIOS"' in SOURCE and '(data / "BIOS")' in SOURCE
assert 'filename.find(\'\\\\\')' in SOURCE, "BIOS path traversal guard missing"
assert "fs::canonical(bios_path" in SOURCE, "BIOS symlink escape check missing"
assert "fs::canonical(bios_path, ec)" in SOURCE, "boot-time BIOS canonicalization missing"
assert "resolved_bios.parent_path() != bios_root" in SOURCE, "boot-time BIOS containment check missing"
assert "size < 512 * 1024 || size > 16 * 1024 * 1024" in SOURCE

# Every execution engine is clamped in persisted settings, and the build source
# itself also applies a hard no-JIT patch.
for key in ("EEMode", "IOPMode", "VU0Mode", "VU1Mode"):
    assert f'"{key}", "iv2"' in SOURCE, f"missing no-JIT setting: {key}"
assert 'v == "jit"' in SCRIPT and "return ENG_IV2" in SCRIPT

# Startup settings can contain desktop paths. The app-owned sandbox must be
# restored after loading them, before applying runtime settings.
prepare = SOURCE[SOURCE.index("bool PrepareRuntime"):SOURCE.index("bool SelectBIOSFile")]
assert prepare.index("LoadStartupSettings") < prepare.index("ApplyEmuFolderOverrides")
assert prepare.index("ApplyEmuFolderOverrides") < prepare.index("VMManager::ApplySettings")
assert "catch (const std::exception& exception)" in prepare
assert prepare.count("s_runtime_preparing = false;") >= 3, "runtime preparation must clear its in-progress flag on every failure path"

# The first-run PS2 profile prioritizes compatibility/performance at native resolution.
for setting in (
    "EmuConfig.GS.UpscaleMultiplier = 1.0f;",
    "EmuConfig.GS.MaxAnisotropy = 0;",
    "EmuConfig.GS.TexturePreloading = TexturePreloadingLevel::Off;",
    "EmuConfig.GS.HWMipmap = false;",
    "EmuConfig.GS.FXAA = false;",
    "EmuConfig.GS.ShadeBoost = false;",
    "EmuConfig.SPU2.Backend = AudioBackend::SDL;",
):
    assert setting in SOURCE, f"missing lightweight PS2 default: {setting}"

metal_header = (ROOT / "native/ps2/PS2IOSMetalHost.h").read_text()
metal_host = (ROOT / "native/ps2/PS2IOSMetalHost.mm").read_text()
assert "PS2_METAL_NULLABLE" in metal_header, "Metal C ABI pointers must carry Swift nullability annotations"
app_metal_bridge = (ROOT / "POCKETSTATION/PS2MetalViewBridge.mm").read_text()
swift_metal_view = (ROOT / "POCKETSTATION/PS2MetalHostView.swift").read_text()
for symbol in ("ps2_metal_host_create_view", "ps2_metal_host_release_view",
               "ps2_metal_host_set_render_view", "ps2_metal_host_clear_render_view",
               "ps2_metal_host_get_render_view"):
    assert symbol in metal_header and symbol in app_metal_bridge, f"missing app Metal view C ABI symbol: {symbol}"
assert "ps2_metal_host_get_render_view" in metal_host, "native GS host must obtain the registered SwiftUI surface"
for symbol in ("CAMetalLayer", "AcquireRenderWindow", "WindowInfo::Type::iOS",
               "surface_width", "surface_height", "dispatch_get_main_queue"):
    assert symbol in metal_host, f"missing iOS Metal host implementation: {symbol}"
# Ignore comments when checking for forbidden app-entrypoint symbols: the file header documents these ownership boundaries.
metal_host_code = re.sub(r"/\*[\s\S]*?\*/|//[^\n]*", "", metal_host)
assert "UIApplicationMain" not in metal_host_code and "SceneDelegate" not in metal_host_code, "Metal host must not introduce a second iOS app lifecycle"
for symbol in ("AcquireRenderWindow", "BeginPresentFrame", "ReleaseRenderWindow",
               "IsFullscreen", "SetFullscreen", "OnCaptureStarted", "OnCaptureStopped"):
    assert symbol in metal_host, f"missing PCSX2 GS host callback: {symbol}"
assert "ps2_metal_host_create_view" in swift_metal_view and "ps2_metal_host_set_render_view" in swift_metal_view
assert "POCKETSTATION-Bridging-Header.h" in (ROOT / "project.yml").read_text()
# SwiftUI must consume the retained UIView exactly once and clear the native registration on teardown.
assert "takeRetainedValue()" in swift_metal_view
assert "Unmanaged.passUnretained(view).toOpaque()" in swift_metal_view
assert "static func dismantleUIView" in swift_metal_view
assert "ps2_metal_host_clear_render_view()" in swift_metal_view
assert "if (![NSThread isMainThread])" in app_metal_bridge
assert "dispatch_sync(dispatch_get_main_queue(), register_view)" in app_metal_bridge
assert "dispatch_sync(dispatch_get_main_queue(), ^{" in app_metal_bridge
assert "metal_layer.drawableSize" in app_metal_bridge
BRIDGING_HEADER = (ROOT / "POCKETSTATION/POCKETSTATION-Bridging-Header.h").read_text()
assert '#include "../native/ps2/PS2IOSMetalHost.h"' in BRIDGING_HEADER
assert '#include "../native/ps2/PS2Bridge.h"' in BRIDGING_HEADER, "Swift target must import the PS2 runtime C ABI"
project_settings = (ROOT / "project.yml").read_text()
assert project_settings.count("SWIFT_OBJC_BRIDGING_HEADER:") == 1, "Swift bridging header must be declared exactly once"
content_view = (ROOT / "POCKETSTATION/ContentView.swift").read_text()
assert content_view.count('Label("PS2 Metal Host", systemImage: "display")') == 1, "PS2 Metal preview panel must appear exactly once"
assert "PS2RuntimePanel(gameURL: fileURL)" in content_view, "PS2 details must mount the native runtime panel"
assert "PS2IOSMetalHost.mm" in SCRIPT and "PS2IOSMetalHost.h" in SCRIPT, "native Metal host files must be staged for the iOS build"
assert "PS2MetalViewBridge.mm" in SCRIPT, "UIKit Metal view factory must be compiled into the PS2 host adapter"
assert "HostIOSCompatibility.cpp" in SCRIPT, "iOS PCSX2 host callbacks and ISO-only optical-drive boundary must be compiled"
assert "framework CoreText" in SCRIPT, "CoreText framework must be linked for HarfBuzz CoreText symbols"
c_header_smoke = (ROOT / "native/ps2/PS2BridgeCHeaderSmoke.c").read_text()
assert '#include "PS2IOSMetalHost.h"' in c_header_smoke, "Metal C ABI must be included in the C header smoke test"
assert "ps2_metal_host_create_view" in c_header_smoke and "ps2_metal_host_set_render_view" in c_header_smoke
for symbol in (
    "ps2_host_initialize_platform", "ps2_host_pump_events", "ps2_host_touch_button", "ps2_host_touch_axis", "ps2_host_shutdown_platform",
    "ps2_host_initialize", "ps2_host_prepare_runtime", "ps2_host_select_bios",
    "ps2_host_start_game", "ps2_host_request_stop", "ps2_host_join",
    "ps2_host_state", "ps2_host_set_callbacks", "ps2_host_clear_callbacks",
    "ps2_metal_host_release_view", "ps2_metal_host_get_render_view",
):
    assert symbol in c_header_smoke, f"C compilation smoke test does not reference {symbol}"

# ISO paths are canonical regular files and must be recognized by PCSX2.
assert "fs::canonical(fs::path(iso_path)" in SOURCE
assert "VMManager::IsDiscFileName(canonical_disc)" in SOURCE
assert "CDVD_SourceType::Iso" in SOURCE
boot_parameters = SOURCE[SOURCE.index("bool CreateBootParameters"):SOURCE.index("std::string GetHostDataRoot")]
for required in ("if (!output)", "if (!s_settings || !s_runtime_prepared)",
                 "if (EmuConfig.BaseFilenames.Bios.empty())",
                 "fs::canonical(fs::path(iso_path)", "fs::is_regular_file(disc_path, ec)",
                 "VMManager::IsDiscFileName(canonical_disc)", "parameters.fast_boot = fast_boot"):
    assert required in boot_parameters, f"boot parameter validation missing: {required}"
assert boot_parameters.index("fs::canonical(fs::path(iso_path)") < boot_parameters.index("VMManager::IsDiscFileName(canonical_disc)")
assert boot_parameters.index("VMManager::IsDiscFileName(canonical_disc)") < boot_parameters.index("*output = std::move(parameters)")

# PS2 import must preserve related CUE/BIN tracks and multi-disc playlists.
GAME_LIBRARY = (ROOT / "POCKETSTATION/GameLibrary.swift").read_text()
assert 'if system == "PlayStation 2"' in GAME_LIBRARY
assert '["iso", "chd"]' in GAME_LIBRARY
assert 'pathExtension.lowercased() == "cue"' in GAME_LIBRARY
assert 'pathExtension.lowercased() == "m3u"' in GAME_LIBRARY
assert 'storedFilename: batchFolder + "/" + name' in GAME_LIBRARY

# PS2 import rejects colliding filenames and incomplete CUE/M3U disc sets.
assert "normalizedNames.insert(normalized).inserted" in GAME_LIBRARY
assert "let validCueFiles = cueFiles.filter" in GAME_LIBRARY
assert "referenced.allSatisfy { reference in" in GAME_LIBRARY
assert "let validPlaylists = playlists.filter" in GAME_LIBRARY
assert "copiedNames.contains(where: { $0.caseInsensitiveCompare(reference) == .orderedSame })" in GAME_LIBRARY

# The app-side BIOS picker accepts only formats the native bootstrap can select.
CONTENT_VIEW = (ROOT / "POCKETSTATION/ContentView.swift").read_text()
assert 'extensionName == "bin" || extensionName == "rom"' in CONTENT_VIEW
assert 'PCSX2 arm64 • сборка проверяется' in CONTENT_VIEW
assert 'PCSX2 arm64 • собрано, не встроено' not in CONTENT_VIEW

# VM lifecycle must remain on the coordinator-owned CPU worker.
assert "CPUThreadInitialize()" in COORDINATOR
assert "VMManager::Initialize" in COORDINATOR
assert "VMManager::Execute()" in COORDINATOR
assert "Host::PumpMessagesOnCPUThread()" in COORDINATOR
assert "VMManager::IdlePollUpdate()" in COORDINATOR
assert "VMManager::Shutdown(false)" in COORDINATOR
assert "ResetCPUThreadQueue()" in COORDINATOR
assert "catch (const std::exception& exception)" in COORDINATOR
assert "VM cleanup also raised" in COORDINATOR
# Stop/join semantics must not detach or destroy a VM while its CPU thread is unwinding.
stop_body = COORDINATOR[COORDINATOR.index("void VMCoordinator::RequestStop()"):COORDINATOR.index("void VMCoordinator::Join()")]
assert "m_stop_requested.store(true" in stop_body
assert "RuntimeState::Running" in stop_body and "RuntimeState::Starting" in stop_body
assert "compare_exchange_strong" in stop_body
assert "m_worker.get_id() == std::this_thread::get_id()" in COORDINATOR
assert "m_worker.detach()" not in COORDINATOR
assert "m_worker.join();" in COORDINATOR
worker_body = COORDINATOR[COORDINATOR.index("void VMCoordinator::WorkerMain"):COORDINATOR.rindex("} // namespace")]
assert worker_body.index("VMManager::Shutdown(false)") < worker_body.index("CPUThreadShutdown()")
assert worker_body.index("ResetCPUThreadQueue()") < worker_body.index("CPUThreadShutdown()")
assert "m_state.store(final_state" in worker_body

# Host callbacks must fail closed when no app service is registered.
for symbol in ("ReportInfoAsync", "ReportErrorAsync", "ConfirmMessage", "RequestVMShutdown", "RequestResizeHostDisplay", "RefreshGameListAsync", "CancelGameListRefresh", "RequestResetSettings", "OpenURL", "CopyTextToClipboard", "CreateHostProgressCallback"):
    assert f"Host::{symbol}" in CALLBACKS, f"missing host callback: {symbol}"
assert "return false;" in CALLBACKS, "confirmation/reset callbacks must fail closed"
assert "CreateNullProgressCallback" in CALLBACKS, "progress fallback must be safe"
# Host callbacks are copied under the mutex, then invoked after unlocking.
for function_name in ("ReportInfoAsync", "ReportErrorAsync", "ConfirmMessage", "OpenURL",
                      "CopyTextToClipboard", "RequestResetSettings", "RequestResizeHostDisplay",
                      "RefreshGameListAsync", "CancelGameListRefresh", "RequestVMShutdown"):
    start = CALLBACKS.index("Host::" + function_name)
    next_function = CALLBACKS.find("\n}", start) + 2
    body = CALLBACKS[start:next_function]
    assert "CopyHostServices()" in body, f"{function_name} must snapshot callbacks under lock"
    assert "s_host_services_mutex" not in body, f"{function_name} must not invoke app code while holding the callback mutex"
assert "confirm_message" in SERVICES and "request_vm_shutdown" in SERVICES

# A stable C ABI exposes the bootstrap and VM lifecycle to the future iOS host.
BRIDGE_HEADER = (ROOT / "native/ps2/PS2Bridge.h").read_text()
BRIDGE_SOURCE = (ROOT / "native/ps2/PS2Bridge.cpp").read_text()
for symbol in (
    "ps2_host_initialize", "ps2_host_prepare_runtime", "ps2_host_select_bios",
    "ps2_host_start_game", "ps2_host_request_stop", "ps2_host_join",
    "ps2_host_state", "ps2_host_set_callbacks", "ps2_host_clear_callbacks",
):
    assert symbol in BRIDGE_HEADER and symbol in BRIDGE_SOURCE, f"missing C ABI: {symbol}"
assert "CreateBootParameters" in BRIDGE_SOURCE
assert "s_vm.Start" in BRIDGE_SOURCE
assert "previous_state == PocketStation::PS2::RuntimeState::Stopped" in BRIDGE_SOURCE
assert "s_vm.Join();" in BRIDGE_SOURCE
COORDINATOR_HEADER = (ROOT / "native/ps2/VMCoordinator.hpp").read_text()
join_body = COORDINATOR[COORDINATOR.index("void VMCoordinator::Join()"):COORDINATOR.index("void VMCoordinator::WorkerMain")]
assert "std::lock_guard<std::mutex> lock(m_lifecycle_mutex);" in join_body
assert "m_worker.join();" in join_body
assert "worker = std::move(m_worker);" not in join_body, "Join must not permit Start while previous VM worker is unwinding"
# No C++ exception may unwind through Swift's imported C ABI.
assert "GuardedCall" in BRIDGE_SOURCE
assert r"value[0] == '\0'" in BRIDGE_SOURCE, "empty C string must be rejected using a real NUL character comparison"
assert "catch (const std::exception& exception)" in BRIDGE_SOURCE
assert "Unknown exception in PS2 host bridge." in BRIDGE_SOURCE
for function_name in ("ps2_host_request_stop", "ps2_host_join", "ps2_host_set_callbacks", "ps2_host_clear_callbacks"):
    function_start = BRIDGE_SOURCE.index("void " + function_name)
    function_end = BRIDGE_SOURCE.find("\n}", function_start) + 2
    assert "catch (...)" in BRIDGE_SOURCE[function_start:function_end], f"C ABI exception guard missing: {function_name}"
assert "s_vm.RequestStop" in BRIDGE_SOURCE
assert "s_vm.Join" in BRIDGE_SOURCE
for state in ("Stopped", "Starting", "Running", "Stopping", "Failed"):
    assert f"RuntimeState::{state}) ==" in BRIDGE_SOURCE, f"runtime-state ABI mapping missing: {state}"
assert "PS2BridgeCHeaderSmoke.c" in SCRIPT
assert "pocketstation-host/PS2BridgeCHeaderSmoke.c" in SCRIPT

# Bootstrap must be compiled into the host adapter archive; the Swift-facing
# bridge is compiled once into each final-link target to avoid duplicate symbols.
assert "pocketstation-host/HostBootstrap.cpp" in SCRIPT
assert "pocketstation-host/HostCallbacks.cpp" in SCRIPT
assert "pocketstation-host/PS2Bridge.cpp" in SCRIPT
assert "pocketstation-host/PS2LinkSmoke.cpp" in SCRIPT
assert "add_executable(POCKETSTATION_PS2_LINK_SMOKE pocketstation-host/PS2LinkSmoke.cpp pocketstation-host/PS2Bridge.cpp)" in SCRIPT
assert "target_link_libraries(POCKETSTATION_PS2_LINK_SMOKE PRIVATE POCKETSTATION_PS2_HOST_ADAPTER)" in SCRIPT
assert 'cmake --build "$BUILD_DIR" --target POCKETSTATION_PS2_LINK_SMOKE' in SCRIPT
assert "PS2-LINK-SMOKE-REPORT.txt" in SCRIPT
assert 'lipo "$LINK_SMOKE_BINARY" -verify_arch arm64' in SCRIPT
assert 'cp "$LINK_SMOKE_BINARY"' not in SCRIPT, "link-only smoke executable must never be shipped in the app artifact"
LINK_SMOKE = (ROOT / "native/ps2/PS2LinkSmoke.cpp").read_text()
for symbol in ("ps2_host_initialize", "ps2_host_prepare_runtime", "ps2_host_select_bios",
               "ps2_host_start_game", "ps2_host_request_stop", "ps2_host_join",
               "ps2_host_state", "ps2_host_set_callbacks", "ps2_host_clear_callbacks",
               "ps2_metal_host_create_view", "ps2_metal_host_release_view",
               "ps2_metal_host_set_render_view", "ps2_metal_host_clear_render_view",
               "ps2_metal_host_get_render_view"):
    assert symbol in LINK_SMOKE, f"final-link probe does not reference {symbol}"
assert "libPOCKETSTATION_PS2_HOST_ADAPTER.a" in SCRIPT
assert 'mkdir -p "$ARTIFACT_DIR/include"' in SCRIPT
assert 'include/PS2Bridge.h' in SCRIPT and 'include/PS2IOSMetalHost.h' in SCRIPT
assert 'PS2-ADAPTER-EXPORTED-SYMBOLS.txt' in SCRIPT
assert 'PS2-PUBLIC-ABI-SYMBOLS.txt' in SCRIPT
assert 'required_bridge_symbols=(' in SCRIPT, "native build must verify every exported PS2 C ABI entry point"
assert "3rdparty/simpleini/include" in SCRIPT, "SimpleIni include path missing from adapter target"
assert "target_compile_options(POCKETSTATION_PS2_HOST_ADAPTER PRIVATE -fexceptions)" in SCRIPT, "adapter exception handling must be enabled"
assert "PUBLIC PCSX2 SDL3::SDL3" in SCRIPT, "PS2 host adapter must expose the pinned SDL3 target"
for framework in ("UIKit", "Metal", "MetalKit", "QuartzCore", "CoreGraphics", "AudioToolbox", "AVFoundation", "GameController"):
    assert f'"-framework {framework}"' in SCRIPT, f"missing iOS host framework: {framework}"
assert "${CMAKE_SOURCE_DIR}/3rdparty/SDL3/include" in SCRIPT, "SDL3 include directory missing from adapter target"

PS2_WORKFLOW = (ROOT / ".github/workflows/ps2-nojit-core.yml").read_text()
ARTIFACT_VERIFIER = (ROOT / "scripts/verify-ps2-artifact.py").read_text()
for detail in (
    "PS2-ADAPTER-EXPORTED-SYMBOLS.txt",
    "PS2-PUBLIC-ABI-SYMBOLS.txt",
    "STATIC-LIBRARIES.txt",
    "lipo",
    "hashlib.sha256",
    "libPOCKETSTATION_PS2_HOST_ADAPTER.a",
    "Required PS2 artifact is absent from SHA256SUMS.txt",
    "PS2-LINK-SMOKE-REPORT.txt",
    "Final-link smoke: SUCCESS",
):
    assert detail in ARTIFACT_VERIFIER, f"artifact verifier missing check: {detail}"
assert "bash -n scripts/build-ps2-nojit-ios.sh" in PS2_WORKFLOW
assert "python3 scripts/test-ps2-bootstrap-contract.py" in PS2_WORKFLOW
assert "python3 scripts/verify-ps2-artifact.py build/ps2-nojit" in PS2_WORKFLOW
assert "find \"$ARTIFACT_DIR\" -type f ! -name 'SHA256SUMS.txt'" in SCRIPT
checksum_generation = SCRIPT.index("find \"$ARTIFACT_DIR\" -type f ! -name 'SHA256SUMS.txt'")
upstream_report = SCRIPT.index("UPSTREAM-APP-REFERENCE-REPORT.txt")
assert checksum_generation > upstream_report, "final checksum manifest must be generated after all reports and app bundles"
assert SCRIPT.count("find \"$ARTIFACT_DIR\" -type f ! -name 'SHA256SUMS.txt'") == 1
assert "path: build/ps2-nojit/**" in PS2_WORKFLOW, "PS2 workflow must upload the complete engine/adapter package"
assert "name: pocketstation-ps2-nojit-arm64" in PS2_WORKFLOW

# Keep the iOS host boundary explicit: no second UIApplication entry point;
# VM lifecycle is wired, while touch, audio and render output need device validation.
HOST_DOC = (ROOT / "docs/PS2-IOS-HOST-ADAPTER-RU.md").read_text()
for detail in ("CAMetalLayer", "UIApplicationMain", "AVAudioSession",
               "ps2_host_initialize", "ps2_host_start_game", "SDL3 audio/gamepad"):
    assert detail in HOST_DOC, f"missing iOS host integration constraint: {detail}"
assert not any("ios_main.mm" in line.split("//", 1)[0] for line in SCRIPT.splitlines() if not line.lstrip().startswith("#")), "upstream app entrypoint must not enter the POCKETSTATION adapter"

# Keep the PS2 import path aligned with the native BIOS sandbox and avoid exposing a fake launch action.
assert 'appendingPathComponent("PS2", isDirectory: true)' in APP_VIEW
assert 'appendingPathComponent("BIOS", isDirectory: true)' in APP_VIEW
assert "importPS2BIOS(from: url)" in APP_VIEW
launch_gate_start = APP_VIEW.index('if ["PlayStation", "PSP",')
launch_gate_end = APP_VIEW.index("Button { showingGameSettings = true }", launch_gate_start)
launch_gate = APP_VIEW[launch_gate_start:launch_gate_end]
assert "PlayStation 2" not in launch_gate, "PS2 must not appear as a runnable Libretro core"
assert "PS2RuntimePanel(gameURL: fileURL)" in APP_VIEW
assert "PS2GameScreen" in SWIFT_PS2_CONTROLLER and ".fullScreenCover(isPresented: $showingGameScreen)" in SWIFT_PS2_CONTROLLER
assert ".interactiveDismissDisabled(controller.isStarting || controller.isRunning)" in SWIFT_PS2_CONTROLLER
assert "shouldDismissAfterStop" in SWIFT_PS2_CONTROLLER
assert "controller.stopGame()" in SWIFT_PS2_CONTROLLER and "cancelRequested" in SWIFT_PS2_CONTROLLER
assert "PS2MetalHostView()" in SWIFT_PS2_CONTROLLER
assert "ps2_host_initialize(" in SWIFT_PS2_CONTROLLER, "Swift app must make a real call into the native PS2 C ABI"
assert "ps2_host_initialize_platform(" in SWIFT_PS2_CONTROLLER, "Swift app must initialize SDL3/AVAudioSession before PCSX2"
assert "ps2_host_pump_events()" in SWIFT_PS2_CONTROLLER, "Swift main actor must pump SDL3 events for GameController"
assert "ps2_host_prepare_runtime(" in SWIFT_PS2_CONTROLLER, "Swift app must prepare the native PCSX2 runtime"
assert "ps2_host_select_bios(" in SWIFT_PS2_CONTROLLER, "Swift app must select the imported user BIOS"
assert "ps2_host_start_game(" in SWIFT_PS2_CONTROLLER, "Swift app must call the native VM game boot API"
assert "ps2_host_request_stop()" in SWIFT_PS2_CONTROLLER and "ps2_host_join()" in SWIFT_PS2_CONTROLLER
assert "ps2_host_shutdown_platform()" in SWIFT_PS2_CONTROLLER
assert "ps2_host_pump_events" in (ROOT / "native/ps2/PS2Bridge.h").read_text()
assert "ps2_host_pump_events" in c_header_smoke and "ps2_host_pump_events" in LINK_SMOKE
assert "ps2_host_touch_button" in c_header_smoke and "ps2_host_touch_axis" in c_header_smoke
assert "ps2_host_touch_button" in LINK_SMOKE and "ps2_host_touch_axis" in LINK_SMOKE
assert "SDL_AttachVirtualJoystick" in PS2_PLATFORM_SOURCE
assert "SDL_SetJoystickVirtualButton" in PS2_PLATFORM_SOURCE
assert "SDL_SetJoystickVirtualAxis" in PS2_PLATFORM_SOURCE
assert "SDL_PumpEvents()" in PS2_PLATFORM_SOURCE
assert "dispatch_sync(dispatch_get_main_queue(), initialize_sdl)" in PS2_PLATFORM_SOURCE, "SDL iOS backends must initialize on the main thread"
assert "SDL_PeepEvents" in SCRIPT and "TARGET_OS_IPHONE" in SCRIPT, "PCSX2 SDL input must consume the main-thread-pumped queue on its VM thread"
assert "SDL_EVENT_JOYSTICK_AXIS_MOTION" in SCRIPT and "SDL_EVENT_GAMEPAD_AXIS_MOTION" in SCRIPT, "SDL queue must filter to controller events only"
assert "PS2TouchControllerView(isEnabled: controller.isRunning)" in SWIFT_PS2_CONTROLLER
assert 'label: "L3", button: 8' in SWIFT_PS2_CONTROLLER and 'label: "R3", button: 9' in SWIFT_PS2_CONTROLLER
assert "ps2_host_touch_button" in SWIFT_PS2_CONTROLLER and "ps2_host_touch_axis" in SWIFT_PS2_CONTROLLER
assert "startGame(at: gameURL" in SWIFT_PS2_CONTROLLER
assert "BIOS" in SWIFT_PS2_CONTROLLER and "resourceURL" in SWIFT_PS2_CONTROLLER
assert "SDL_INIT_AUDIO | SDL_INIT_GAMEPAD" in PS2_PLATFORM_SOURCE
assert "AVAudioSessionCategoryPlayback" in PS2_PLATFORM_SOURCE
assert "SDL_INIT_AUDIO | SDL_INIT_GAMEPAD" in PS2_PLATFORM_SOURCE
assert "AVAudioSessionCategoryPlayback" in PS2_PLATFORM_SOURCE
assert "SDL_INIT_VIDEO" not in PS2_PLATFORM_SOURCE and "SDL_CreateWindow" not in PS2_PLATFORM_SOURCE
assert "PS2SDLHost.mm" in SCRIPT and "ps2_host_initialize_platform" in SCRIPT
assert "ps2_host_initialize_platform" in LINK_SMOKE and "ps2_host_shutdown_platform" in (ROOT / "native/ps2/PS2BridgeCHeaderSmoke.c").read_text()
assert "ps2_host_initialize_platform" in (ROOT / "native/ps2/PS2Bridge.h").read_text()

# The IPA workflow must consume the exact verified artifact produced by the reusable PS2 build.
assert "workflow_call:" in PS2_WORKFLOW, "PS2 workflow must be callable from the IPA workflow"
assert "name: Build verified PS2 runtime artifacts" in IPA_WORKFLOW
assert "runs-on: macos-15" in IPA_WORKFLOW and "bash scripts/build-ps2-nojit-ios.sh" in IPA_WORKFLOW
assert "python3 -m py_compile scripts/extract-ps2-link-manifest.py" in IPA_WORKFLOW
assert "needs: build-ps2" in IPA_WORKFLOW, "IPA build must wait for the PS2 artifact job"
assert "name: pocketstation-ps2-nojit-arm64" in PS2_WORKFLOW
assert "name: pocketstation-ps2-nojit-arm64" in IPA_WORKFLOW
assert "actions/download-artifact@v4" in IPA_WORKFLOW
assert "python3 scripts/verify-ps2-artifact.py build/ps2-nojit" in IPA_WORKFLOW
assert "build/ps2-nojit" in IPA_WORKFLOW, "PS2 artifacts must be downloaded into a stable build path"
assert "workflow_dispatch:" in PS2_WORKFLOW, "PS2 workflow must remain manually runnable"
assert "github.workflow" in PS2_WORKFLOW, "manual and reusable PS2 build concurrency groups must remain isolated"

# Native app integration is driven by the real CMake smoke-link order, never a sorted archive list.
assert '--verbose --parallel 3' in SCRIPT and 'PS2-LINK-SMOKE-BUILD.log' in SCRIPT
assert 'extract-ps2-link-manifest.py' in SCRIPT
assert 'PS2-LINK-DEPENDENCIES.txt' in SCRIPT and 'PS2-LINK-SYSTEM-FLAGS.txt' in SCRIPT
assert 'UPSTREAM_RESOURCES=' in SCRIPT and 'RESOURCE_ROOT="$UPSTREAM_APP"' in SCRIPT
assert 'cp "$RESOURCE_ROOT/$resource" "$ARTIFACT_DIR/resources/$resource"' in SCRIPT
assert 'ditto "$RESOURCE_ROOT/$directory" "$ARTIFACT_DIR/resources/$directory"' in SCRIPT
for resource in ("GameIndex.yaml", "patches.zip", "game_controller_db.txt", "cover-placeholder.png"):
    assert resource in SCRIPT, f"upstream runtime resource is not required: {resource}"
for manifest in ("PS2-LINK-DEPENDENCIES.txt", "PS2-LINK-SYSTEM-FLAGS.txt", "PS2-LINK-COMMAND-AUDIT.txt"):
    assert manifest in ARTIFACT_VERIFIER, f"artifact verifier does not require {manifest}"
assert "PS2-LINK-DEPENDENCIES.txt" in ARTIFACT_VERIFIER
for symbol in ("ps2_host_pump_events", "ps2_host_touch_button", "ps2_host_touch_axis"):
    assert f'"{symbol}"' in ARTIFACT_VERIFIER, f"artifact verifier omits public touch/event API: {symbol}"
assert "exact archive order extracted from the successful" in ARTIFACT_VERIFIER, "artifact verifier must preserve the real final-link archive order"
assert "resources/GameIndex.yaml" in ARTIFACT_VERIFIER
assert "PS2-LINK-DEPENDENCIES.txt" in LINK_EXTRACTOR and "POCKETSTATION_PS2_LINK_SMOKE" in LINK_EXTRACTOR
assert "libPCSX2.a" in LINK_EXTRACTOR and "libPOCKETSTATION_PS2_HOST_ADAPTER.a" in LINK_EXTRACTOR
assert "read_link_filelist" in LINK_EXTRACTOR and '-filelist' in LINK_EXTRACTOR
assert '-force_load' in XCCONFIG_GENERATOR, "generated app link settings must preserve force-load semantics"
assert "PS2-LINK-DEPENDENCIES.txt" in XCCONFIG_GENERATOR
assert "OTHER_LDFLAGS = $(inherited)" in XCCONFIG_GENERATOR
assert "configFiles:" in PROJECT_SPEC and "POCKETSTATION/PS2Runtime.xcconfig" in PROJECT_SPEC
assert "POCKETSTATION/Resources/PS2" in PROJECT_SPEC
assert "type: folder" in PROJECT_SPEC, "PCSX2 resources must retain their PS2 subdirectory in the app bundle"
assert 'generate-ps2-xcconfig.py build/ps2-nojit POCKETSTATION/PS2Runtime.xcconfig' in IPA_WORKFLOW
assert 'ditto build/ps2-nojit/resources POCKETSTATION/Resources/PS2' in IPA_WORKFLOW
assert "Verify native PS2 linkage and bundled runtime resources" in IPA_WORKFLOW
assert "_ps2_host_initialize" in IPA_WORKFLOW and "GameIndex.yaml" in IPA_WORKFLOW
print("PS2 bootstrap contract: PASS")
print(f"Validated {len(required_api)} public APIs, BIOS/ISO guards, no-JIT policy, sandbox restore and VM lifecycle.")
