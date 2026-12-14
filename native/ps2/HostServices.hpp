// SPDX-License-Identifier: GPL-3.0-or-later
// C-compatible callback table installed by the POCKETSTATION Objective-C++ bridge.
#pragma once

#include <cstdint>

namespace PocketStation::PS2
{
struct HostServices
{
    // Must enqueue UI work and return immediately.
    void (*report_message)(const char* title, const char* message, bool is_error) = nullptr;
    // Synchronous by contract. The iOS bridge must marshal to main and return the user's choice.
    bool (*confirm_message)(const char* title, const char* message) = nullptr;
    bool (*request_reset_settings)(bool folders, bool core, bool controllers,
                                   bool hotkeys, bool ui) = nullptr;
    void (*request_resize)(std::int32_t width, std::int32_t height) = nullptr;
    void (*refresh_game_list)(bool invalidate_cache) = nullptr;
    void (*cancel_game_list_refresh)() = nullptr;
    void (*request_vm_shutdown)(bool allow_confirm, bool allow_save_state,
                                bool default_save_state) = nullptr;
    bool (*open_url)(const char* url) = nullptr;
    bool (*copy_text_to_clipboard)(const char* text) = nullptr;
};

// Register once during app startup and clear only after the VM has stopped.
void SetHostServices(const HostServices& services);
void ClearHostServices();
} // namespace PocketStation::PS2
