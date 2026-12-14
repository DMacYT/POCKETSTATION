// SPDX-License-Identifier: GPL-3.0-or-later
// Build-only link probe. This executable is never shipped or launched.
// Its guarded branch forces the linker to pull every POCKETSTATION C ABI object,
// including the VM lifecycle and UIKit/Metal view bridge, into one final link.
#include "PS2Bridge.h"
#include "PS2IOSMetalHost.h"

int main(int argc, char**)
{
    if (argc == 0)
    {
        char error[256] = {};
        (void)ps2_host_initialize_platform(error, sizeof(error));
        ps2_host_pump_events();
        (void)ps2_host_touch_button(0, true);
        (void)ps2_host_touch_axis(0, 0.0f);
        (void)ps2_host_initialize(nullptr, nullptr, error, sizeof(error));
        (void)ps2_host_prepare_runtime(error, sizeof(error));
        (void)ps2_host_select_bios(nullptr, error, sizeof(error));
        (void)ps2_host_start_game(nullptr, false, error, sizeof(error));
        ps2_host_request_stop();
        ps2_host_join();
        (void)ps2_host_state();
        ps2_host_set_callbacks(nullptr);
        ps2_host_clear_callbacks();

        void* view = ps2_metal_host_create_view();
        (void)ps2_metal_host_set_render_view(view);
        (void)ps2_metal_host_get_render_view();
        ps2_metal_host_clear_render_view();
        ps2_metal_host_release_view(view);
    }
    return 0;
}
