// SPDX-License-Identifier: GPL-3.0-or-later
// POCKETSTATION-owned VM worker. This deliberately does not own UIApplication,
// SDL, Metal, audio, input, or host callbacks.
#pragma once

#include <atomic>
#include <mutex>
#include <thread>

#include "pcsx2/VMManager.h"

namespace PocketStation::PS2
{
enum class RuntimeState
{
    Stopped,
    Starting,
    Running,
    Stopping,
    Failed,
};

class VMCoordinator final
{
public:
    VMCoordinator() = default;
    ~VMCoordinator();

    VMCoordinator(const VMCoordinator&) = delete;
    VMCoordinator& operator=(const VMCoordinator&) = delete;

    // The caller must complete PCSX2 host/settings/resource bootstrap first.
    // VMManager calls are then confined to the owned worker thread.
    bool Start(VMBootParameters boot_parameters);
    void RequestStop();
    void Join();

    RuntimeState State() const noexcept { return m_state.load(std::memory_order_acquire); }
    bool IsRunning() const noexcept { return State() == RuntimeState::Running; }

private:
    void WorkerMain(VMBootParameters boot_parameters);

    mutable std::mutex m_lifecycle_mutex;
    std::thread m_worker;
    std::atomic<bool> m_stop_requested{false};
    std::atomic<RuntimeState> m_state{RuntimeState::Stopped};
};
} // namespace PocketStation::PS2
