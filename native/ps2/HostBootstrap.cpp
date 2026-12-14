// SPDX-License-Identifier: GPL-3.0-or-later
#include "HostBootstrap.hpp"

#include "common/Error.h"
#include "pcsx2/CDVD/CDVDcommon.h"
#include "pcsx2/Config.h"
#include "pcsx2/Host.h"
#include "pcsx2/INISettingsInterface.h"
#include "pcsx2/VMManager.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <system_error>
#include <utility>

namespace
{
namespace fs = std::filesystem;

std::mutex s_bootstrap_mutex;
std::unique_ptr<INISettingsInterface> s_settings;
std::string s_data_root;
bool s_runtime_prepared = false;
bool s_runtime_preparing = false;
std::string s_resources_root;

bool Fail(std::string* error, const std::string& message)
{
    if (error)
        *error = message;
    return false;
}

bool MakeDirectory(const fs::path& path, std::string* error)
{
    std::error_code ec;
    fs::create_directories(path, ec);
    if (ec)
        return Fail(error, "Cannot create PS2 directory '" + path.string() + "': " + ec.message());

    if (!fs::is_directory(path, ec) || ec)
        return Fail(error, "PS2 path is not a directory: " + path.string());

    return true;
}

bool ResolveDirectory(const std::string& input, bool create,
                      fs::path* output, std::string* error)
{
    if (input.empty())
        return Fail(error, "A required PS2 directory path is empty.");

    std::error_code ec;
    fs::path path = fs::absolute(fs::path(input), ec);
    if (ec)
        return Fail(error, "Cannot resolve PS2 path '" + input + "': " + ec.message());

    path = path.lexically_normal();
    if (create && !MakeDirectory(path, error))
        return false;

    const fs::path canonical = fs::canonical(path, ec);
    if (ec)
        return Fail(error, "Cannot canonicalize PS2 path '" + path.string() + "': " + ec.message());

    if (!fs::is_directory(canonical, ec) || ec)
        return Fail(error, "PS2 resource path is not a directory: " + canonical.string());

    *output = canonical;
    return true;
}

bool ApplyEmuFolderOverrides(const fs::path& data, const fs::path& resources,
                             std::string* error)
{
    if (!ApplyEmuFolderOverrides(data, resources, error))
        return false;

    auto settings_interface = std::make_unique<INISettingsInterface>(
        (settings / "PCSX2.ini").string());

    // A missing or unreadable INI starts from upstream defaults. Existing settings
    // are preserved, except the four CPU execution modes which are always clamped.
    if (!settings_interface->Load())
    {
        VMManager::SetDefaultSettings(*settings_interface, true, true, true, true, true);
    }

    settings_interface->SetStringValue("EmuCore/CPU", "EEMode", "iv2");
    settings_interface->SetStringValue("EmuCore/CPU", "IOPMode", "iv2");
    settings_interface->SetStringValue("EmuCore/CPU", "VU0Mode", "iv2");
    settings_interface->SetStringValue("EmuCore/CPU", "VU1Mode", "iv2");
    settings_interface->SetBoolValue("EmuCore/CPU", "UseArm64Dynarec", false);

    Error save_error;
    if (!settings_interface->Save(&save_error))
        return Fail(error, "Cannot save initial PS2 settings: " + save_error.GetDescription());

    s_data_root = data.string();
    s_resources_root = resources.string();
    s_settings = std::move(settings_interface);
    Host::Internal::SetBaseSettingsLayer(s_settings.get());

    if (error)
        error->clear();
    return true;
}

bool PrepareRuntime(std::string* error)
{
    {
        std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
        if (!s_settings)
            return Fail(error, "PS2 host bootstrap must complete before runtime preparation.");
        if (s_runtime_prepared)
        {
            if (error)
                error->clear();
            return true;
        }
        if (s_runtime_preparing)
            return Fail(error, "PS2 runtime preparation is already in progress.");
        s_runtime_preparing = true;
    }

    // Do not hold the bootstrap mutex across PCSX2 calls: applying settings can
    // invoke host callbacks which may query POCKETSTATION's path/lifecycle state.
    // The app must have initialized SDL and attached its Metal surface first.
    VMManager::Internal::LoadStartupSettings();

    // LoadStartupSettings reads folder overrides from PCSX2.ini. Re-apply the
    // app sandbox mapping afterwards so legacy desktop paths can never redirect
    // BIOS, saves, memory cards or caches outside Application Support.
    std::string folder_error;
    if (!ApplyEmuFolderOverrides(fs::path(s_data_root), fs::path(s_resources_root), &folder_error))
    {
        std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
        s_runtime_preparing = false;
        return Fail(error, folder_error);
    }

    VMManager::ApplySettings();

    {
        std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
        s_runtime_preparing = false;
        s_runtime_prepared = true;
    }

    if (error)
        error->clear();
    return true;
}

bool SelectBIOSFile(const std::string& filename, std::string* error)
{
    std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
    if (!s_settings)
        return Fail(error, "PS2 host bootstrap must complete before selecting a BIOS.");

    const fs::path name(filename);
    if (filename.empty() || name.has_parent_path() || name.filename().string() != filename ||
        filename.find('\\') != std::string::npos || filename == "." || filename == "..")
        return Fail(error, "Select a BIOS by filename only; directory paths are not accepted.");

    std::string extension = name.extension().string();
    std::transform(extension.begin(), extension.end(), extension.begin(),
                   [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });
    if (extension != ".bin" && extension != ".rom")
        return Fail(error, "PS2 BIOS must use a .bin or .rom file.");

    const fs::path bios_path = fs::path(EmuFolders::Bios) / name;
    std::error_code ec;
    if (!fs::is_regular_file(bios_path, ec) || ec)
        return Fail(error, "The selected PS2 BIOS file does not exist in the app BIOS folder.");

    const fs::path bios_root = fs::canonical(EmuFolders::Bios, ec);
    if (ec)
        return Fail(error, "The PS2 BIOS directory cannot be resolved.");
    const fs::path resolved_bios = fs::canonical(bios_path, ec);
    if (ec || resolved_bios.parent_path() != bios_root)
        return Fail(error, "The selected PS2 BIOS resolves outside the app BIOS directory.");

    const auto size = fs::file_size(resolved_bios, ec);
    if (ec || size < 512 * 1024 || size > 16 * 1024 * 1024)
        return Fail(error, "The selected PS2 BIOS file has an unsupported size (expected 512 KB–16 MB).");

    std::ifstream input(resolved_bios, std::ios::binary);
    if (!input.good())
        return Fail(error, "The selected PS2 BIOS file cannot be read.");

    EmuConfig.BaseFilenames.Bios = filename;
    Host::SetBaseStringSettingValue("Filenames", "BIOS", filename.c_str());
    Host::CommitBaseSettingChanges();

    if (error)
        error->clear();
    return true;
}

bool CreateBootParameters(const std::string& iso_path, bool fast_boot,
                          VMBootParameters* output, std::string* error)
{
    if (!output)
        return Fail(error, "A PS2 boot-parameter output pointer is required.");

    std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
    if (!s_settings || !s_runtime_prepared)
        return Fail(error, "Prepare the PS2 host runtime before creating boot parameters.");

    if (EmuConfig.BaseFilenames.Bios.empty())
        return Fail(error, "No PS2 BIOS has been selected.");

    const fs::path bios_path = fs::path(EmuFolders::Bios) / EmuConfig.BaseFilenames.Bios;
    std::error_code ec;
    const fs::path bios_root = fs::canonical(EmuFolders::Bios, ec);
    if (ec)
        return Fail(error, "The PS2 BIOS directory cannot be resolved.");
    const fs::path resolved_bios = fs::canonical(bios_path, ec);
    if (ec || !fs::is_regular_file(resolved_bios, ec) || ec ||
        resolved_bios.parent_path() != bios_root)
        return Fail(error, "The selected PS2 BIOS is missing or resolves outside the app BIOS folder.");

    if (iso_path.empty())
        return Fail(error, "Select a PS2 disc image first.");

    const fs::path disc_path = fs::canonical(fs::path(iso_path), ec);
    if (ec || !fs::is_regular_file(disc_path, ec) || ec)
        return Fail(error, "The selected PS2 disc image does not exist or cannot be opened.");

    const std::string canonical_disc = disc_path.string();
    if (!VMManager::IsDiscFileName(canonical_disc))
        return Fail(error, "The selected file is not a supported PCSX2 disc image.");

    VMBootParameters parameters;
    parameters.filename = canonical_disc;
    parameters.source_type = CDVD_SourceType::Iso;
    parameters.fast_boot = fast_boot;
    *output = std::move(parameters);

    if (error)
        error->clear();
    return true;
}

std::string GetHostDataRoot()
{
    std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
    return s_data_root;
}
} // namespace PocketStation::PS2
