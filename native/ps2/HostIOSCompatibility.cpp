// SPDX-License-Identifier: GPL-3.0-or-later
// iOS host compatibility for PCSX2 paths that are not owned by POCKETSTATION.
// The app boots ISO/CHD files and uses its own SwiftUI/Metal host; desktop-only
// UI callbacks and physical optical-drive access are intentionally unavailable.
#include "pcsx2/Host.h"
#include "pcsx2/Config.h"
#include "pcsx2/Achievements.h"
#include "pcsx2/VMManager.h"
#include "pcsx2/Input/InputManager.h"
#include "pcsx2/CDVD/CDVDdiscReader.h"
#include "common/FileSystem.h"
#include "pcsx2/Host/AudioStream.h"
#include "pcsx2/DEV9/pcap_io.h"
#include "pcsx2/Input/InputManager.h"
#include <SDL3/SDL.h>
#include <memory>
#include <optional>
#include <vector>


#include <algorithm>
#include <cstring>
#include <string>
#include <string_view>

namespace Host
{
void OnVMPaused() {}
void OnVMResumed() {}
void OnVMStarted() {}
void OnVMStarting() {}
void OnVMDestroyed() {}
void BeginTextInput() {}
void EndTextInput() {}
void SetMouseMode(bool, bool) {}
bool LocaleCircleConfirm() { return false; }
void OnGameChanged(const std::string&, const std::string&, const std::string&,
                   const std::string&, unsigned int, unsigned int) {}
void OnSaveStateSaved(std::string_view) {}
void OnSaveStateLoaded(std::string_view, bool) {}
void OnSaveStateLoading(std::string_view) {}
void SetDefaultUISettings(SettingsInterface&) {}
void LoadSettings(SettingsInterface&, std::unique_lock<std::mutex>&) {}
void CheckForSettingsChanges(const Pcsx2Config&) {}
void RequestExitBigPicture() {}
void RequestExitApplication(bool)
{
    // This host is embedded in an app; request a VM stop without terminating
    // the containing iOS process.
    Host::RequestVMShutdown(false, false, false);
}
void OnInputDeviceConnected(std::string_view, std::string_view) {}
void OnInputDeviceDisconnected(InputBindingKey, std::string_view) {}
void OnAchievementsLoginSuccess(const char*, unsigned int, unsigned int, unsigned int) {}
void OnAchievementsLoginRequested(Achievements::LoginRequestReason) {}
void OnAchievementsHardcoreModeChanged(bool) {}
void OnAchievementsRefreshed() {}
void OnPerformanceMetricsUpdated() {}
void OnCoverDownloaderOpenRequested() {}
void OnCreateMemoryCardOpenRequested() {}
bool ShouldPreferHostFileSelector() { return false; }
void OpenHostFileSelectorAsync(std::string_view, bool,
    std::function<void(const std::string&)> callback,
    std::vector<std::string>, std::string_view)
{
    // No desktop file dialog: game and BIOS selection belong to SwiftUI.
    if (callback)
        callback(std::string());
}
std::string TranslatePluralToString(const char*, const char* message, const char*, int count)
{
    std::string result = message ? message : "";
    const std::string replacement = std::to_string(count);
    std::size_t position = 0;
    while ((position = result.find("%n", position)) != std::string::npos)
    {
        result.replace(position, 2, replacement);
        position += replacement.size();
    }
    return result;
}
} // namespace Host

namespace Host::Internal
{
s32 GetTranslatedStringImpl(std::string_view, std::string_view message,
                            char* destination, size_t capacity)
{
    if (!destination || capacity == 0)
        return -1;
    const size_t count = std::min(message.size(), capacity - 1);
    std::memcpy(destination, message.data(), count);
    destination[count] = '\0';
    return static_cast<s32>(count);
}
} // namespace Host::Internal

namespace Common
{
bool PlaySoundAsync(const char*) { return false; }
}

// ISO/CHD images are handled by PCSX2's file-backed disc reader. The physical
// optical-drive reader is unsupported on iOS, matching the upstream iOS host.
IOCtlSrc::IOCtlSrc(std::string filename) : m_filename(std::move(filename)) {}
IOCtlSrc::~IOCtlSrc() = default;
bool IOCtlSrc::Reopen(Error*) { return false; }
u32 IOCtlSrc::GetSectorCount() const { return 0; }
const std::vector<toc_entry>& IOCtlSrc::ReadTOC() const
{
    static const std::vector<toc_entry> empty;
    return empty;
}
bool IOCtlSrc::ReadSectors2048(u32, u32, u8*) const { return false; }
bool IOCtlSrc::ReadSectors2352(u32, u32, u8*) const { return false; }
bool IOCtlSrc::ReadTrackSubQ(cdvdSubQ*) const { return false; }
u32 IOCtlSrc::GetLayerBreakAddress() const { return 0; }
s32 IOCtlSrc::GetMediaType() const { return 0; }
void IOCtlSrc::SetSpindleSpeed(bool) const {}
bool IOCtlSrc::DiscReady() { return false; }


// iOS has no physical optical-drive picker; game images are imported by SwiftUI.
std::vector<std::string> GetOpticalDriveList() { return {}; }
void GetValidDrive(std::string& drive) { drive.clear(); }

// Android content:// descriptors are not used by the iOS document importer.
int FileSystem::OpenFDFileContent(const char*) { return -1; }

// POCKETSTATION uses SDL3 for iOS audio; Oboe is Android-only.
std::unique_ptr<AudioStream> AudioStream::CreateOboeAudioStream(
    u32, const AudioStreamParameters&, bool, Error* error)
{
    Error::SetStringView(error, "Oboe audio backend is unavailable on iOS.");
    return nullptr;
}

std::optional<u32> InputManager::ConvertHostKeyboardStringToCode(const std::string_view value)
{
    const std::string name(value);
    const SDL_Keycode key = SDL_GetKeyFromName(name.c_str());
    if (key == SDLK_UNKNOWN)
        return std::nullopt;
    return static_cast<u32>(key);
}

std::optional<std::string> InputManager::ConvertHostKeyboardCodeToString(u32 code)
{
    const char* name = SDL_GetKeyName(static_cast<SDL_Keycode>(code));
    if (!name || !*name)
        return std::nullopt;
    return std::string(name);
}

const char* InputManager::ConvertHostKeyboardCodeToIcon(u32)
{
    return nullptr;
}
