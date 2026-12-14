// SPDX-License-Identifier: GPL-3.0-or-later
// Stable C ABI for the future Swift / Objective-C++ POCKETSTATION frontend.
#pragma once

#include <stddef.h>
#ifndef __cplusplus
#include <stdbool.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PS2HostCallbacks {
    void (*report_message)(const char* title, const char* message, bool is_error);
    bool (*confirm_message)(const char* title, const char* message);
    bool (*request_reset_settings)(bool folders, bool core, bool controllers,
                                   bool hotkeys, bool ui);
    void (*request_resize)(int width, int height);
    void (*refresh_game_list)(bool invalidate_cache);
    void (*cancel_game_list_refresh)(void);
    void (*request_vm_shutdown)(bool allow_confirm, bool allow_save_state,
                                bool default_save_state);
    bool (*open_url)(const char* url);
    bool (*copy_text_to_clipboard)(const char* text);
} PS2HostCallbacks;

typedef enum PS2HostRuntimeState {
    PS2_HOST_STOPPED = 0,
    PS2_HOST_STARTING = 1,
    PS2_HOST_RUNNING = 2,
    PS2_HOST_STOPPING = 3,
    PS2_HOST_FAILED = 4
} PS2HostRuntimeState;

// Initialize iOS AVAudioSession and SDL3 audio/gamepad before the PCSX2 bootstrap.
// This intentionally does not create an SDL video window; Metal uses the SwiftUI view.
int ps2_host_initialize_platform(char* error_buffer, size_t error_capacity);
// Pump SDL events from the iOS main thread while the VM is active.
void ps2_host_pump_events(void);
// Touch controls feed a SDL virtual gamepad, which PCSX2 can enumerate as a controller.
int ps2_host_touch_button(int button, bool pressed);
int ps2_host_touch_axis(int axis, float value);
// Call only after the VM worker has stopped and joined.
void ps2_host_shutdown_platform(void);

// Call initialize once with the app-owned PS2 data folder and bundled resources.
// PrepareRuntime must be called only after the SDL/Metal host surface and audio
// backend have been initialized by the iOS frontend.
int ps2_host_initialize(const char* data_root, const char* bundled_resources,
                        char* error_buffer, size_t error_capacity);
int ps2_host_prepare_runtime(char* error_buffer, size_t error_capacity);
int ps2_host_select_bios(const char* filename, char* error_buffer, size_t error_capacity);
int ps2_host_start_game(const char* disc_path, bool fast_boot,
                        char* error_buffer, size_t error_capacity);
void ps2_host_request_stop(void);
// Join can block. Invoke it from a background queue, never the main UI thread.
void ps2_host_join(void);
PS2HostRuntimeState ps2_host_state(void);
void ps2_host_set_callbacks(const PS2HostCallbacks* callbacks);
void ps2_host_clear_callbacks(void);

#ifdef __cplusplus
}
#endif
