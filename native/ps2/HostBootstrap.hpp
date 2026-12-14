// SPDX-License-Identifier: GPL-3.0-or-later
// POCKETSTATION-owned PCSX2 filesystem/settings bootstrap.
#pragma once

#include <string>

#include "pcsx2/VMManager.h"

namespace PocketStation::PS2
{
// Initializes PCSX2's writable sandbox folders and read-only bundled resources.
// The settings interface is process-lifetime because PCSX2's Host layer retains
// its pointer and the pinned upstream API has no supported "unset base layer".
bool InitializeHostBootstrap(const std::string& data_root,
                             const std::string& bundled_resources,
                             std::string* error = nullptr);

// Loads startup settings and applies them after the SDL/Metal host surface is ready.
bool PrepareRuntime(std::string* error = nullptr);

// Validates and selects a BIOS file from the app-owned BIOS folder.
bool SelectBIOSFile(const std::string& filename, std::string* error = nullptr);

// Builds validated boot parameters for a user-selected disc image.\nbool CreateBootParameters(const std::string& iso_path, bool fast_boot,\n                          VMBootParameters* output, std::string* error = nullptr);\n\n// Returns the canonical writable PS2 data root after successful initialization.
std::string GetHostDataRoot();
} // namespace PocketStation::PS2
