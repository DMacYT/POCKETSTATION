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
#include <iterator>
#include <mutex>
#include <string>

namespace
{
std::mutex s_platform_mutex;
bool s_platform_initialized = false;
SDL_JoystickID s_touch_joystick_id = 0;
SDL_Joystick* s_touch_joystick = nullptr;

constexpr SDL_GamepadButton kTouchButtons[] = {
    SDL_GAMEPAD_BUTTON_SOUTH, SDL_GAMEPAD_BUTTON_EAST,
    SDL_GAMEPAD_BUTTON_WEST, SDL_GAMEPAD_BUTTON_NORTH,
    SDL_GAMEPAD_BUTTON_BACK, SDL_GAMEPAD_BUTTON_START,
    SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER,
    SDL_GAMEPAD_BUTTON_LEFT_STICK, SDL_GAMEPAD_BUTTON_RIGHT_STICK,
    SDL_GAMEPAD_BUTTON_DPAD_UP, SDL_GAMEPAD_BUTTON_DPAD_DOWN,
    SDL_GAMEPAD_BUTTON_DPAD_LEFT, SDL_GAMEPAD_BUTTON_DPAD_RIGHT,
    SDL_GAMEPAD_BUTTON_GUIDE
};

constexpr SDL_GamepadAxis kTouchAxes[] = {
    SDL_GAMEPAD_AXIS_LEFTX, SDL_GAMEPAD_AXIS_LEFTY,
    SDL_GAMEPAD_AXIS_RIGHTX, SDL_GAMEPAD_AXIS_RIGHTY,
    SDL_GAMEPAD_AXIS_LEFT_TRIGGER, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER
};

bool CreateTouchGamepad(std::string* error)
{
    SDL_VirtualJoystickDesc desc;
    SDL_INIT_INTERFACE(&desc);
    desc.type = SDL_JOYSTICK_TYPE_GAMEPAD;
    desc.naxes = SDL_GAMEPAD_AXIS_COUNT;
    desc.nbuttons = SDL_GAMEPAD_BUTTON_COUNT;
    desc.button_mask = (1u << SDL_GAMEPAD_BUTTON_COUNT) - 1u;
    desc.axis_mask = (1u << SDL_GAMEPAD_AXIS_COUNT) - 1u;
    desc.name = "POCKETSTATION Virtual DualShock 2";
    s_touch_joystick_id = SDL_AttachVirtualJoystick(&desc);
    if (s_touch_joystick_id == 0) {
        if (error) *error = std::string("SDL virtual DualShock 2 creation failed: ") + SDL_GetError();
        return false;
    }
    s_touch_joystick = SDL_OpenJoystick(s_touch_joystick_id);
    if (!s_touch_joystick) {
        SDL_DetachVirtualJoystick(s_touch_joystick_id);
        s_touch_joystick_id = 0;
        if (error) *error = std::string("SDL virtual DualShock 2 open failed: ") + SDL_GetError();
        return false;
    }
    for (int axis = 0; axis < SDL_GAMEPAD_AXIS_COUNT; ++axis) {
        const Sint16 initial = axis >= SDL_GAMEPAD_AXIS_LEFT_TRIGGER
            ? SDL_JOYSTICK_AXIS_MIN : 0;
        SDL_SetJoystickVirtualAxis(s_touch_joystick, axis, initial);
    }
    return true;
}

void DestroyTouchGamepad()
{
    if (s_touch_joystick) {
        SDL_CloseJoystick(s_touch_joystick);
        s_touch_joystick = nullptr;
    }
    if (s_touch_joystick_id != 0) {
        SDL_DetachVirtualJoystick(s_touch_joystick_id);
        s_touch_joystick_id = 0;
    }
}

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

    __block bool initialized = false;
    __block std::string sdl_error;
    void (^initialize_sdl)(void) = ^{
        // SDL3 initializes its platform entrypoint internally; initialize its
        // iOS joystick/GameController backends on the main thread.
        if (!SDL_Init(SDL_INIT_AUDIO | SDL_INIT_GAMEPAD | SDL_INIT_JOYSTICK)) {
            sdl_error = std::string("SDL3 audio/gamepad initialization failed: ") + SDL_GetError();
            return;
        }

        if (!CreateTouchGamepad(&sdl_error)) {
            SDL_QuitSubSystem(SDL_INIT_GAMEPAD | SDL_INIT_JOYSTICK | SDL_INIT_AUDIO);
            return;
        }

        s_platform_initialized = true;
        initialized = true;
    };
    if ([NSThread isMainThread])
        initialize_sdl();
    else
        dispatch_sync(dispatch_get_main_queue(), initialize_sdl);

    if (!initialized) {
        DeactivateAudioSession();
        CopyPlatformError(sdl_error, error_buffer, error_capacity);
        return 0;
    }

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

extern "C" int ps2_host_touch_button(int button, bool pressed)
{
    std::lock_guard<std::mutex> lock(s_platform_mutex);
    if (!s_platform_initialized || !s_touch_joystick || button < 0 ||
        button >= static_cast<int>(std::size(kTouchButtons)))
        return 0;
    return SDL_SetJoystickVirtualButton(s_touch_joystick, kTouchButtons[button], pressed) ? 1 : 0;
}

extern "C" int ps2_host_touch_axis(int axis, float value)
{
    std::lock_guard<std::mutex> lock(s_platform_mutex);
    if (!s_platform_initialized || !s_touch_joystick || axis < 0 ||
        axis >= static_cast<int>(std::size(kTouchAxes)))
        return 0;
    const Sint16 scaled = axis >= 4
        ? static_cast<Sint16>(SDL_JOYSTICK_AXIS_MIN +
            std::clamp(value, 0.0f, 1.0f) * 65535.0f)
        : static_cast<Sint16>(std::clamp(value, -1.0f, 1.0f) * 32767.0f);
    return SDL_SetJoystickVirtualAxis(s_touch_joystick, kTouchAxes[axis], scaled) ? 1 : 0;
}

extern "C" void ps2_host_shutdown_platform(void)
{
    std::lock_guard<std::mutex> lock(s_platform_mutex);
    if (!s_platform_initialized)
        return;

    void (^shutdown_sdl)(void) = ^{
        DestroyTouchGamepad();
        SDL_QuitSubSystem(SDL_INIT_GAMEPAD | SDL_INIT_JOYSTICK | SDL_INIT_AUDIO);
        DeactivateAudioSession();
        s_platform_initialized = false;
    };
    if ([NSThread isMainThread])
        shutdown_sdl();
    else
        dispatch_sync(dispatch_get_main_queue(), shutdown_sdl);
}
