// SPDX-License-Identifier: GPL-3.0-or-later
// Compiled as C to guarantee the public bridge header remains C-compatible.
#include "PS2Bridge.h"
#include "PS2IOSMetalHost.h"

int ps2_bridge_c_header_smoke(void)
{
    PS2HostRuntimeState state = PS2_HOST_STOPPED;
    PS2HostCallbacks callbacks = {0};
    void* (*create_metal_view)(void) = ps2_metal_host_create_view;
    int (*register_metal_view)(void*) = ps2_metal_host_set_render_view;
    void (*clear_metal_view)(void) = ps2_metal_host_clear_render_view;
    (void)callbacks;
    (void)create_metal_view;
    (void)register_metal_view;
    (void)clear_metal_view;
    return (int)state;
}
