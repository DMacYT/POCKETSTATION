// SPDX-License-Identifier: GPL-3.0-or-later
// Compiled as C to guarantee the public bridge header remains C-compatible.
#include "PS2Bridge.h"

int ps2_bridge_c_header_smoke(void)
{
    PS2HostRuntimeState state = PS2_HOST_STOPPED;
    PS2HostCallbacks callbacks = {0};
    (void)callbacks;
    return (int)state;
}
