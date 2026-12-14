// SPDX-License-Identifier: GPL-3.0-or-later
// Minimal CPU-thread host pump owned by POCKETSTATION.
//
// VMManager::Execute() calls Host::PumpMessagesOnCPUThread() from its input
// polling path. The shared upstream queue must be drained before any stop or
// early-return logic so settings/save-state closures cannot become stranded.

#include "HostCpuQueue.h"

namespace Host
{
void PumpMessagesOnCPUThread()
{
    iPSX2::DrainCPUThreadTasks();
}
} // namespace Host
