// SPDX-License-Identifier: GPL-3.0-or-later
#include "VMCoordinator.hpp"
#include "HostCpuQueue.h"

#include "common/Console.h"
#include "pcsx2/Host.h"

#include <chrono>
#include <exception>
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
    try
    {
        m_worker = std::thread(&VMCoordinator::WorkerMain, this, std::move(boot_parameters));
    }
    catch (const std::exception& exception)
    {
        Console.Error("[POCKETSTATION PS2] Could not create VM worker: %s", exception.what());
        m_state.store(RuntimeState::Failed, std::memory_order_release);
        return false;
    }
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
    // Keep the lifecycle lock until the worker has fully exited. Moving the
    // thread out and unlocking before join allowed Start() to launch a second
    // VM while the previous worker was still unwinding VMManager::Shutdown().
    // WorkerMain never takes this mutex, so joining while holding it is safe.
    std::lock_guard<std::mutex> lock(m_lifecycle_mutex);
    if (!m_worker.joinable() || m_worker.get_id() == std::this_thread::get_id())
        return;
    m_worker.join();
}

void VMCoordinator::WorkerMain(VMBootParameters boot_parameters)
{
    bool cpu_thread_initialized = false;
    bool vm_initialized = false;
    bool failed = false;

    try
    {
        if (!VMManager::Internal::CPUThreadInitialize())
        {
            m_state.store(RuntimeState::Failed, std::memory_order_release);
            return;
        }
        cpu_thread_initialized = true;

        if (!m_stop_requested.load(std::memory_order_acquire))
        {
            vm_initialized = VMManager::Initialize(std::move(boot_parameters));
            if (!vm_initialized)
            {
                failed = true;
            }
            else
            {
                VMManager::SetState(VMState::Running);
                m_state.store(RuntimeState::Running, std::memory_order_release);

                while (!m_stop_requested.load(std::memory_order_acquire))
                {
                    const VMState vm_state = VMManager::GetState();
                    if (vm_state == VMState::Stopping || vm_state == VMState::Shutdown)
                        break;

                    if (vm_state == VMState::Running)
                    {
                        VMManager::Execute();
                    }
                    else
                    {
                        // Execute() pumps Host messages while running, but a paused
                        // VM does not enter it. Keep queued UI/VM work and controller
                        // polling alive while paused instead of starving the CPU queue.
                        Host::PumpMessagesOnCPUThread();
                        VMManager::IdlePollUpdate();
                        std::this_thread::sleep_for(std::chrono::milliseconds(10));
                    }
                }

                // Shutdown is performed on the same CPU thread that initialized and executed the VM.
                if (VMManager::GetState() != VMState::Shutdown)
                    VMManager::SetState(VMState::Stopping);
                VMManager::Shutdown(false);
            }
        }
    }
    catch (const std::exception& exception)
    {
        Console.Error("[POCKETSTATION PS2] VM worker failed: %s", exception.what());
        failed = true;
        try
        {
            if (VMManager::GetState() != VMState::Shutdown)
            {
                VMManager::SetState(VMState::Stopping);
                VMManager::Shutdown(false);
            }
        }
        catch (...)
        {
            Console.Error("[POCKETSTATION PS2] VM cleanup also raised an exception.");
        }
    }
    catch (...)
    {
        Console.Error("[POCKETSTATION PS2] VM worker failed with an unknown exception.");
        failed = true;
        try
        {
            if (VMManager::GetState() != VMState::Shutdown)
            {
                VMManager::SetState(VMState::Stopping);
                VMManager::Shutdown(false);
            }
        }
        catch (...)
        {
            Console.Error("[POCKETSTATION PS2] VM cleanup also raised an unknown exception.");
        }
    }

    // Discard queued work before the CPU thread disappears. This also wakes
    // any blocking RunOnCPUThread callers waiting for work that cannot run now.
    if (cpu_thread_initialized)
    {
        iPSX2::ResetCPUThreadQueue();
        VMManager::Internal::CPUThreadShutdown();
    }

    const RuntimeState final_state = failed
        ? RuntimeState::Failed
        : ((vm_initialized || m_stop_requested.load(std::memory_order_acquire))
            ? RuntimeState::Stopped
            : RuntimeState::Failed);
    m_state.store(final_state, std::memory_order_release);
}

} // namespace PocketStation::PS2
