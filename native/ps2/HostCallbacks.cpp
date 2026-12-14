// SPDX-License-Identifier: GPL-3.0-or-later
#include "HostServices.hpp"

#include "common/Console.h"
#include "common/ProgressCallback.h"
#include "pcsx2/Host.h"
#include "pcsx2/VMManager.h"

#include <mutex>
#include <string>

namespace
{
std::mutex s_host_services_mutex;
PocketStation::PS2::HostServices s_host_services;

PocketStation::PS2::HostServices CopyHostServices()
{
    std::lock_guard<std::mutex> guard(s_host_services_mutex);
    return s_host_services;
}
} // namespace

namespace PocketStation::PS2
{
void SetHostServices(const HostServices& services)
{
    std::lock_guard<std::mutex> guard(s_host_services_mutex);
    s_host_services = services;
}

void ClearHostServices()
{
    std::lock_guard<std::mutex> guard(s_host_services_mutex);
    s_host_services = {};
}
} // namespace PocketStation::PS2

void Host::ReportInfoAsync(const std::string_view title, const std::string_view message)
{
    const auto services = CopyHostServices();
    const std::string title_copy(title);
    const std::string message_copy(message);
    if (services.report_message)
        services.report_message(title_copy.c_str(), message_copy.c_str(), false);
    else
        Console.WriteLn("[POCKETSTATION] %s: %s", title_copy.c_str(), message_copy.c_str());
}

void Host::ReportErrorAsync(const std::string_view title, const std::string_view message)
{
    const auto services = CopyHostServices();
    const std::string title_copy(title);
    const std::string message_copy(message);
    if (services.report_message)
        services.report_message(title_copy.c_str(), message_copy.c_str(), true);
    else
        Console.Error("[POCKETSTATION] %s: %s", title_copy.c_str(), message_copy.c_str());
}

bool Host::ConfirmMessage(const std::string_view title, const std::string_view message)
{
    const auto services = CopyHostServices();
    if (!services.confirm_message)
    {
        Console.Warning("[POCKETSTATION] Confirmation rejected because no UI handler is registered: %s",
                        std::string(title).c_str());
        return false;
    }

    const std::string title_copy(title);
    const std::string message_copy(message);
    return services.confirm_message(title_copy.c_str(), message_copy.c_str());
}

bool Host::InBatchMode()
{
    return false;
}

bool Host::InNoGUIMode()
{
    return false;
}

void Host::OpenURL(const std::string_view url)
{
    const auto services = CopyHostServices();
    const std::string url_copy(url);
    if (!services.open_url || !services.open_url(url_copy.c_str()))
        Console.Warning("[POCKETSTATION] URL could not be opened by the app host.");
}

bool Host::CopyTextToClipboard(const std::string_view text)
{
    const auto services = CopyHostServices();
    const std::string text_copy(text);
    return services.copy_text_to_clipboard && services.copy_text_to_clipboard(text_copy.c_str());
}

bool Host::RequestResetSettings(bool folders, bool core, bool controllers, bool hotkeys, bool ui)
{
    const auto services = CopyHostServices();
    if (!services.request_reset_settings)
        return false;
    return services.request_reset_settings(folders, core, controllers, hotkeys, ui);
}

void Host::RequestResizeHostDisplay(s32 width, s32 height)
{
    if (width <= 0 || height <= 0)
        return;

    const auto services = CopyHostServices();
    if (services.request_resize)
        services.request_resize(width, height);
}

void Host::RefreshGameListAsync(bool invalidate_cache)
{
    const auto services = CopyHostServices();
    if (services.refresh_game_list)
        services.refresh_game_list(invalidate_cache);
}

void Host::CancelGameListRefresh()
{
    const auto services = CopyHostServices();
    if (services.cancel_game_list_refresh)
        services.cancel_game_list_refresh();
}

void Host::RequestVMShutdown(bool allow_confirm, bool allow_save_state, bool default_save_state)
{
    const auto services = CopyHostServices();
    if (services.request_vm_shutdown)
    {
        services.request_vm_shutdown(allow_confirm, allow_save_state, default_save_state);
        return;
    }

    // Without an app lifecycle handler, only enqueue a stop while the VM is
    // already executing and therefore guaranteed to pump the CPU task queue.
    // During initialization there may be no safe pump yet, so fail closed.
    const VMState state = VMManager::GetState();
    if (state == VMState::Running || state == VMState::Paused || state == VMState::Resetting)
    {
        Host::RunOnCPUThread([] {
            const VMState current = VMManager::GetState();
            if (current != VMState::Shutdown && current != VMState::Stopping)
                VMManager::SetState(VMState::Stopping);
        });
    }
    else
    {
        Console.Warning("[POCKETSTATION] VM shutdown requested without a registered app lifecycle handler.");
    }
}

std::unique_ptr<ProgressCallback> Host::CreateHostProgressCallback()
{
    // A real cancellable SwiftUI progress surface is supplied by the app bridge
    // in a later integration stage. The upstream null callback is safe meanwhile.
    return ProgressCallback::CreateNullProgressCallback();
}
