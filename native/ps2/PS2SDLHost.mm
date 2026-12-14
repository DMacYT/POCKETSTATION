// SPDX-License-Identifier: GPL-3.0-or-later
// SDL3 audio/gamepad subsystem and iOS audio-session lifecycle.
// Deliberately does not initialize SDL video or create another UIWindow: GS
// renders directly into the SwiftUI-owned CAMetalLayer supplied by the app.
#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>

#include "PS2Bridge.h"
#include <SDL3/SDL.h>

#include <algorithm>
#include <cstring>
#include <mutex>
#include <string>

namespace
{
std::mutex s_platform_mutex;
bool s_platform_initialized = false;

void CopyPlatformError(const std::string& message, char* destination, size_t capacity)
{
    if (!destination || capacity == 0)
        return;
    const size_t count = std::min(message.size(), capacity - 1);
    std::memcpy(destination, message.data(), count);
    destination[count] = '\0';
}

bool ConfigureAudioSession(std::string* error)
{
    __block bool success = false;
    __block std::string message;
    void (^configure)(void) = ^{
        @autoreleasepool {
            AVAudioSession* session = AVAudioSession.sharedInstance;
            NSError* native_error = nil;
            if (![session setCategory:AVAudioSessionCategoryPlayback
                                 mode:AVAudioSessionModeDefault
                              options:0
                                error:&native_error]) {
                message = native_error.localizedDescription.UTF8String ?: "AVAudioSession category setup failed.";
                return;
            }
            if (![session setActive:YES error:&native_error]) {
                message = native_error.localizedDescription.UTF8String ?: "AVAudioSession activation failed.";
                return;
            }
            success = true;
        }
    };
    if ([NSThread isMainThread])
        configure();
    else
        dispatch_sync(dispatch_get_main_queue(), configure);

    if (!success && error)
        *error = message;
    return success;
}

void DeactivateAudioSession()
{
    void (^deactivate)(void) = ^{
        @autoreleasepool {
            NSError* ignored = nil;
            [AVAudioSession.sharedInstance setActive:NO
                                         withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                                               error:&ignored];
        }
    };
    if ([NSThread isMainThread])
        deactivate();
    else
        dispatch_sync(dispatch_get_main_queue(), deactivate);
}
} // namespace

extern "C" int ps2_host_initialize_platform(char* error_buffer, size_t error_capacity)
{
    std::lock_guard<std::mutex> lock(s_platform_mutex);
    if (s_platform_initialized) {
        CopyPlatformError({}, error_buffer, error_capacity);
        return 1;
    }

    std::string error;
    if (!ConfigureAudioSession(&error)) {
        CopyPlatformError(error, error_buffer, error_capacity);
        return 0;
    }

    SDL_SetMainReady();
    if (!SDL_Init(SDL_INIT_AUDIO | SDL_INIT_GAMEPAD)) {
        error = std::string("SDL3 audio/gamepad initialization failed: ") + SDL_GetError();
        DeactivateAudioSession();
        CopyPlatformError(error, error_buffer, error_capacity);
        return 0;
    }

    s_platform_initialized = true;
    CopyPlatformError({}, error_buffer, error_capacity);
    return 1;
}

extern "C" void ps2_host_pump_events(void)
{
    // SDL event pumping is kept on the iOS main thread; Swift calls this from
    // its main-actor VM monitor so GameController state stays current.
    std::lock_guard<std::mutex> lock(s_platform_mutex);
    if (s_platform_initialized && [NSThread isMainThread])
        SDL_PumpEvents();
}

extern "C" void ps2_host_shutdown_platform(void)
{
    std::lock_guard<std::mutex> lock(s_platform_mutex);
    if (!s_platform_initialized)
        return;
    SDL_QuitSubSystem(SDL_INIT_GAMEPAD | SDL_INIT_AUDIO);
    DeactivateAudioSession();
    s_platform_initialized = false;
}
