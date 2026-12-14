// SPDX-License-Identifier: GPL-3.0-or-later
// C ABI boundary for Swift/Objective-C++ callers. VM lifecycle, SDL host,
// Metal surface and touch virtual-gamepad APIs are supplied by the platform adapter.
#include "PS2Bridge.h"

#include "HostBootstrap.hpp"
#include "HostServices.hpp"
#include "VMCoordinator.hpp"

#include <algorithm>
#include <cstring>
#include <exception>
#include <string>
#include <utility>

static_assert(static_cast<int>(PocketStation::PS2::RuntimeState::Stopped) == PS2_HOST_STOPPED);
static_assert(static_cast<int>(PocketStation::PS2::RuntimeState::Starting) == PS2_HOST_STARTING);
static_assert(static_cast<int>(PocketStation::PS2::RuntimeState::Running) == PS2_HOST_RUNNING);
static_assert(static_cast<int>(PocketStation::PS2::RuntimeState::Stopping) == PS2_HOST_STOPPING);
static_assert(static_cast<int>(PocketStation::PS2::RuntimeState::Failed) == PS2_HOST_FAILED);

namespace
{
PocketStation::PS2::VMCoordinator s_vm;

void CopyError(const std::string& message, char* destination, size_t capacity)
{
    if (!destination || capacity == 0)
        return;
    const size_t count = std::min(message.size(), capacity - 1);
    std::memcpy(destination, message.data(), count);
    destination[count] = '\0';
}

bool RequireString(const char* value, const char* label, std::string* output,
                   char* error_buffer, size_t error_capacity)
{
    if (!value || value[0] == '\0')
    {
        CopyError(std::string(label) + " is required.", error_buffer, error_capacity);
        return false;
    }
    *output = value;
    return true;
}

template <typename Function>
int GuardedCall(char* error_buffer, size_t error_capacity, Function&& function)
{
    try
    {
        if (!function())
            return 0;
        CopyError({}, error_buffer, error_capacity);
        return 1;
    }
    catch (const std::exception& exception)
    {
        CopyError(std::string("PS2 host exception: ") + exception.what(),
                  error_buffer, error_capacity);
        return 0;
    }
    catch (...)
    {
        CopyError("Unknown exception in PS2 host bridge.", error_buffer, error_capacity);
        return 0;
    }
}
} // namespace

extern "C"
{
int ps2_host_initialize(const char* data_root, const char* bundled_resources,
                        char* error_buffer, size_t error_capacity)
{
    return GuardedCall(error_buffer, error_capacity, [&] {
        std::string data;
        std::string resources;
        if (!RequireString(data_root, "PS2 data root", &data, error_buffer, error_capacity) ||
            !RequireString(bundled_resources, "PS2 bundled resources path", &resources,
                           error_buffer, error_capacity))
            return false;
        std::string error;
        if (!PocketStation::PS2::InitializeHostBootstrap(data, resources, &error))
        {
            CopyError(error, error_buffer, error_capacity);
            return false;
        }
        return true;
    });
}

int ps2_host_prepare_runtime(char* error_buffer, size_t error_capacity)
{
    return GuardedCall(error_buffer, error_capacity, [&] {
        std::string error;
        if (!PocketStation::PS2::PrepareRuntime(&error))
        {
            CopyError(error, error_buffer, error_capacity);
            return false;
        }
        return true;
    });
}

int ps2_host_select_bios(const char* filename, char* error_buffer, size_t error_capacity)
{
    return GuardedCall(error_buffer, error_capacity, [&] {
        std::string name;
        if (!RequireString(filename, "PS2 BIOS filename", &name, error_buffer, error_capacity))
            return false;
        std::string error;
        if (!PocketStation::PS2::SelectBIOSFile(name, &error))
        {
            CopyError(error, error_buffer, error_capacity);
            return false;
        }
        return true;
    });
}

int ps2_host_start_game(const char* disc_path, bool fast_boot,
                        char* error_buffer, size_t error_capacity)
{
    return GuardedCall(error_buffer, error_capacity, [&] {
        std::string path;
        if (!RequireString(disc_path, "PS2 disc path", &path, error_buffer, error_capacity))
            return false;
        VMBootParameters parameters;
        std::string error;
        if (!PocketStation::PS2::CreateBootParameters(path, fast_boot, &parameters, &error))
        {
            CopyError(error, error_buffer, error_capacity);
            return false;
        }
        const auto previous_state = s_vm.State();
        if (previous_state == PocketStation::PS2::RuntimeState::Stopped ||
            previous_state == PocketStation::PS2::RuntimeState::Failed)
            s_vm.Join();
        if (!s_vm.Start(std::move(parameters)))
        {
            CopyError("The PS2 VM is already active or its worker could not start.",
                      error_buffer, error_capacity);
            return false;
        }
        return true;
    });
}

void ps2_host_request_stop(void)
{
    try { s_vm.RequestStop(); }
    catch (...) { /* Never allow a C++ exception to cross the C ABI. */ }
}

void ps2_host_join(void)
{
    try { s_vm.Join(); }
    catch (...) { /* Never allow a C++ exception to cross the C ABI. */ }
}

PS2HostRuntimeState ps2_host_state(void)
{
    return static_cast<PS2HostRuntimeState>(s_vm.State());
}

void ps2_host_set_callbacks(const PS2HostCallbacks* callbacks)
{
    try
    {
        if (!callbacks)
        {
            PocketStation::PS2::ClearHostServices();
            return;
        }
        PocketStation::PS2::HostServices services;
        services.report_message = callbacks->report_message;
        services.confirm_message = callbacks->confirm_message;
        services.request_reset_settings = callbacks->request_reset_settings;
        services.request_resize = callbacks->request_resize;
        services.refresh_game_list = callbacks->refresh_game_list;
        services.cancel_game_list_refresh = callbacks->cancel_game_list_refresh;
        services.request_vm_shutdown = callbacks->request_vm_shutdown;
        services.open_url = callbacks->open_url;
        services.copy_text_to_clipboard = callbacks->copy_text_to_clipboard;
        PocketStation::PS2::SetHostServices(services);
    }
    catch (...) { /* Never allow a C++ exception to cross the C ABI. */ }
}

void ps2_host_clear_callbacks(void)
{
    try { PocketStation::PS2::ClearHostServices(); }
    catch (...) { /* Never allow a C++ exception to cross the C ABI. */ }
}
} // extern "C"
