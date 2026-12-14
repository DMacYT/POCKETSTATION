// SPDX-License-Identifier: GPL-3.0-or-later
// C ABI between the SwiftUI host view and the POCKETSTATION PS2 Metal adapter.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

// Creates a UIKit UIView backed by CAMetalLayer. The returned object is retained;
// release it with ps2_metal_host_release_view after detaching it from SwiftUI.
void* ps2_metal_host_create_view(void);
void ps2_metal_host_release_view(void* view);

// Registers the SwiftUI-owned UIView for PCSX2 Host::AcquireRenderWindow.
// The adapter retains the view until it is cleared or replaced.
int ps2_metal_host_set_render_view(void* view);
void ps2_metal_host_clear_render_view(void);
// Borrowed pointer to the currently registered SwiftUI view; valid until cleared.
void* ps2_metal_host_get_render_view(void);

#ifdef __cplusplus
}
#endif
