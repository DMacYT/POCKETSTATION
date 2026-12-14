// SPDX-License-Identifier: GPL-3.0-or-later
#include "VMCoordinator.hpp"
#include "HostCpuQueue.h"

#include <chrono>
#include <utility>

namespace PocketStation::PS2
{
VMCoordinator::~VMCoordinator()
{
    RequestStop();
    Join();
}

bool VMCoordinator::Start(VMBootParameters boot_parameters)
{
    std::lock_guard<std::mutex> lock(m_lifecycle_mutex);
    const RuntimeState current = m_state.load(std::memory_order_acquire);
    if (m_worker.joinable() || (current != RuntimeState::Stopped && current != RuntimeState::Failed))
        return false;

    m_stop_requested.store(false, std::memory_order_release);
    m_state.store(RuntimeState::Starting, std::memory_order_release);
    m_worker = std::thread(&VMCoordinator::WorkerMain, this, std::move(boot_parameters));
    return true;
}

void VMCoordinator::RequestStop()
{
    m_stop_requested.store(true, std::memory_order_release);
    RuntimeState expected = RuntimeState::Running;
    if (!m_state.compare_exchange_strong(expected, RuntimeState::Stopping,
                                         std::memory_order_acq_rel))
    {
        expected = RuntimeState::Starting;
        m_state.compare_exchange_strong(expected, RuntimeState::Stopping,
                                        std::memory_order_acq_rel);
    }
}

void VMCoordinator::Join()
{
    std::thread worker;
    {
        std::lock_guard<std::mutex> lock(m_lifecycle_mutex);
        if (!m_worker.joinable() || m_worker.get_id() == std::this_thread::get_id())
            return;
        worker = std::move(m_worker);
    }
    worker.join();
}

void VMCoordinator::WorkerMain(VMBootParameters boot_parameters)
{
    bool cpu_thread_initialized = false;
    bool vm_initialized = false;

    if (!VMManager::Internal::CPUThreadInitialize())
    {
        m_state.store(RuntimeState::Failed, std::memory_order_release);
        return;
    }
    cpu_thread_initialized = true;

    if (m_stop_requested.load(std::memory_order_acquire))
    {
        iPSX2::ResetCPUThreadQueue();
        VMManager::Internal::CPUThreadShutdown();
        m_state.store(RuntimeState::Stopped, std::memory_order_release);
        return;
    }

    vm_initialized = VMManager::Initialize(std::move(boot_parameters));

    if (vm_initialized)
    {
        VMManager::SetState(VMState::Running);
        m_state.store(RuntimeState::Running, std::memory_order_release);

        while (!m_stop_requested.load(std::memory_order_acquire))
        {
            const VMState vm_state = VMManager::GetState();
            if (vm_state == VMState::Stopping || vm_state == VMState::Shutdown)
                break;

            if (vm_state == VMState::Running)
                VMManager::Execute();
            else
                std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }

        // Shutdown is performed on the same CPU thread that initialized and executed the VM.
        if (VMManager::GetState() != VMState::Shutdown)
            VMManager::SetState(VMState::Stopping);
        VMManager::Shutdown(false);
    }

    // Discard queued work before the CPU thread disappears. This also wakes
    // any blocking RunOnCPUThread callers waiting for work that cannot run now.
    if (cpu_thread_initialized)
    {
        iPSX2::ResetCPUThreadQueue();
        VMManager::Internal::CPUThreadShutdown();
    }

    const RuntimeState final_state =
        (vm_initialized || m_stop_requested.load(std::memory_order_acquire))
            ? RuntimeState::Stopped
            : RuntimeState::Failed;
    m_state.store(final_state, std::memory_order_release);
}
} // namespace PocketStation::PS2
