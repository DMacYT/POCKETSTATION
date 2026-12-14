// SPDX-License-Identifier: GPL-3.0-or-later
// POCKETSTATION-owned PCSX2 filesystem/settings/boot bootstrap.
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
#include <exception>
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
std::string s_resources_root;
bool s_runtime_prepared = false;
bool s_runtime_preparing = false;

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
    EmuFolders::AppRoot = data.string();
    EmuFolders::DataRoot = data.string();
    EmuFolders::Settings = (data / "inis").string();
    EmuFolders::Bios = (data / "BIOS").string();
    EmuFolders::Snapshots = (data / "snaps").string();
    EmuFolders::Savestates = (data / "savestates").string();
    EmuFolders::MemoryCards = (data / "memcards").string();
    EmuFolders::Logs = (data / "logs").string();
    EmuFolders::Cheats = (data / "cheats").string();
    EmuFolders::Patches = (data / "patches").string();
    EmuFolders::Resources = resources.string();
    EmuFolders::UserResources = (data / "resources").string();
    EmuFolders::Cache = (data / "cache").string();
    EmuFolders::Covers = (data / "covers").string();
    EmuFolders::GameSettings = (data / "gamesettings").string();
    EmuFolders::Textures = (data / "textures").string();
    EmuFolders::InputProfiles = (data / "inputprofiles").string();
    EmuFolders::Videos = (data / "videos").string();
    EmuFolders::DebuggerLayouts = (data / "debuggerlayouts").string();
    EmuFolders::DebuggerSettings = (data / "debuggersettings").string();

    if (!EmuFolders::EnsureFoldersExist())
        return Fail(error, "PCSX2 could not create or validate its required data folders.");

    return true;
}
} // namespace

namespace PocketStation::PS2
{
bool InitializeHostBootstrap(const std::string& data_root,
                             const std::string& bundled_resources,
                             std::string* error)
{
    std::lock_guard<std::mutex> guard(s_bootstrap_mutex);

    fs::path data;
    fs::path resources;
    if (!ResolveDirectory(data_root, true, &data, error) ||
        !ResolveDirectory(bundled_resources, false, &resources, error))
        return false;

    // This PCSX2 revision exposes a one-way base-settings-layer setter.
    // Keep the object alive for the process lifetime and reject a different root.
    if (s_settings)
    {
        if (s_data_root != data.string())
            return Fail(error, "PS2 host is already initialized with a different data root.");
        if (error)
            error->clear();
        return true;
    }

    constexpr std::array<const char*, 17> writable_directories = {
        "BIOS", "iso", "logs", "memcards", "savestates", "snaps",
        "cheats", "patches", "cache", "covers", "gamesettings",
        "textures", "inputprofiles", "videos", "inis", "resources",
        "debuggerlayouts"
    };
    for (const char* name : writable_directories)
    {
        if (!MakeDirectory(data / name, error))
            return false;
    }
    if (!MakeDirectory(data / "debuggersettings", error))
        return false;

    if (!ApplyEmuFolderOverrides(data, resources, error))
        return false;

    auto settings_interface = std::make_unique<INISettingsInterface>(
        (data / "inis" / "PCSX2.ini").string());

    // Seed upstream defaults for a new/invalid INI. Existing user settings remain
    // intact, except that all four execution engines are always clamped to IV2.
    if (!settings_interface->Load())
        VMManager::SetDefaultSettings(*settings_interface, true, true, true, true, true);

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
    fs::path data;
    fs::path resources;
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
        data = s_data_root;
        resources = s_resources_root;
    }

    try
    {
        // SDL video/audio and the Metal surface must already be initialized by the
        // app before these settings are applied. Never hold our mutex through Host APIs.
        VMManager::Internal::LoadStartupSettings();

        // LoadStartupSettings can restore paths from an older desktop INI. Reassert
        // the app sandbox so BIOS, saves, memory cards and caches stay in Application Support.
        std::string folder_error;
        if (!ApplyEmuFolderOverrides(data, resources, &folder_error))
        {
            std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
            s_runtime_preparing = false;
            return Fail(error, folder_error);
        }

        // First-boot profile prioritizes compatibility over image quality.
        EmuConfig.GS.UpscaleMultiplier = 1.0f;
        EmuConfig.GS.MaxAnisotropy = 0;
        EmuConfig.GS.TexturePreloading = TexturePreloadingLevel::Off;
        EmuConfig.GS.HWMipmap = false;
        EmuConfig.GS.FXAA = false;
        EmuConfig.GS.ShadeBoost = false;
        EmuConfig.GS.VsyncEnable = true;
        // The iOS build uses PCSX2's SDL3 audio backend; do not inherit a desktop Oboe/Cubeb choice.
        EmuConfig.SPU2.Backend = AudioBackend::SDL;

        VMManager::ApplySettings();

        {
            std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
            s_runtime_preparing = false;
            s_runtime_prepared = true;
        }
    }
    catch (const std::exception& exception)
    {
        std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
        s_runtime_preparing = false;
        return Fail(error, std::string("PS2 runtime preparation failed: ") + exception.what());
    }
    catch (...)
    {
        std::lock_guard<std::mutex> guard(s_bootstrap_mutex);
        s_runtime_preparing = false;
        return Fail(error, "PS2 runtime preparation failed with an unknown exception.");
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

    std::error_code ec;
    const fs::path bios_root = fs::canonical(EmuFolders::Bios, ec);
    if (ec)
        return Fail(error, "The PS2 BIOS directory cannot be resolved.");
    const fs::path resolved_bios = fs::canonical(
        fs::path(EmuFolders::Bios) / EmuConfig.BaseFilenames.Bios, ec);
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
