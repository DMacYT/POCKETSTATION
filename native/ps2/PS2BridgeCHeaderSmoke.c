// SPDX-License-Identifier: GPL-3.0-or-later
// Compiled as C to guarantee both public bridge headers remain C-compatible.
#include "PS2Bridge.h"
#include "PS2IOSMetalHost.h"

int ps2_bridge_c_header_smoke(void)
{
    PS2HostRuntimeState state = PS2_HOST_STOPPED;
    PS2HostCallbacks callbacks = {0};

    int (*initialize_platform)(char*, size_t) = ps2_host_initialize_platform;
    void (*pump_events)(void) = ps2_host_pump_events;
    int (*touch_button)(int, bool) = ps2_host_touch_button;
    int (*touch_axis)(int, float) = ps2_host_touch_axis;
    void (*shutdown_platform)(void) = ps2_host_shutdown_platform;
    int (*initialize)(const char*, const char*, char*, size_t) = ps2_host_initialize;
    int (*prepare_runtime)(char*, size_t) = ps2_host_prepare_runtime;
    int (*select_bios)(const char*, char*, size_t) = ps2_host_select_bios;
    int (*start_game)(const char*, bool, char*, size_t) = ps2_host_start_game;
    void (*request_stop)(void) = ps2_host_request_stop;
    void (*join)(void) = ps2_host_join;
    PS2HostRuntimeState (*get_state)(void) = ps2_host_state;
    void (*set_callbacks)(const PS2HostCallbacks*) = ps2_host_set_callbacks;
    void (*clear_callbacks)(void) = ps2_host_clear_callbacks;

    void* (*create_metal_view)(void) = ps2_metal_host_create_view;
    void (*release_metal_view)(void*) = ps2_metal_host_release_view;
    int (*register_metal_view)(void*) = ps2_metal_host_set_render_view;
    void (*clear_metal_view)(void) = ps2_metal_host_clear_render_view;
    void* (*get_metal_view)(void) = ps2_metal_host_get_render_view;

    (void)initialize_platform;
    (void)pump_events;
    (void)touch_button;
    (void)touch_axis;
    (void)shutdown_platform;
    (void)callbacks;
    (void)initialize;
    (void)prepare_runtime;
    (void)select_bios;
    (void)start_game;
    (void)request_stop;
    (void)join;
    (void)get_state;
    (void)set_callbacks;
    (void)clear_callbacks;
    (void)create_metal_view;
    (void)release_metal_view;
    (void)register_metal_view;
    (void)clear_metal_view;
    (void)get_metal_view;
    return (int)state;
}
