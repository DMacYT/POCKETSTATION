// SPDX-License-Identifier: GPL-3.0-or-later
// POCKETSTATION-owned iOS Metal surface. Deliberately does not own UIApplication,
// UIWindow, SceneDelegate, or SDL's application lifecycle.
#import <UIKit/UIKit.h>
#import <QuartzCore/CAMetalLayer.h>
#import <Metal/Metal.h>

#include "PS2IOSMetalHost.h"
#include "common/WindowInfo.h"
#include "pcsx2/Host.h"
#include "pcsx2/GS/GS.h"

#include <dispatch/dispatch.h>
#include <optional>

namespace
{
__strong PS2MetalRenderView* s_render_view = nil;
std::mutex s_render_view_mutex;

void OnMainThread(dispatch_block_t block)
{
    if ([NSThread isMainThread])
        block();
    else
        dispatch_sync(dispatch_get_main_queue(), block);
}
} // namespace

// PCSX2 asks the host for the render target on the VM/GS startup path. The
// UIView is SwiftUI-owned; UIKit access and geometry reads stay on main.
namespace Host
{
std::optional<WindowInfo> AcquireRenderWindow(bool)
{
    __block WindowInfo info = {};
    __block bool available = false;
    OnMainThread(^{
        UIView* view = (__bridge UIView*)ps2_metal_host_get_render_view();
        if (!view || ![view.layer isKindOfClass:[CAMetalLayer class]])
            return;

        const CGFloat scale = view.contentScaleFactor > 0.0 ? view.contentScaleFactor : UIScreen.mainScreen.scale;
        info.type = WindowInfo::Type::iOS;
        info.window_handle = (__bridge void*)view;
        info.surface_width = static_cast<u32>(view.bounds.size.width * scale);
        info.surface_height = static_cast<u32>(view.bounds.size.height * scale);
        info.surface_scale = static_cast<float>(scale);
        info.surface_refresh_rate = UIScreen.mainScreen.maximumFramesPerSecond > 0
            ? static_cast<float>(UIScreen.mainScreen.maximumFramesPerSecond) : 60.0f;
        available = (info.surface_width > 0 && info.surface_height > 0);
    });

    if (!available)
        return std::nullopt;
    return info;
}

void BeginPresentFrame()
{
    // The SwiftUI surface is presented by Metal; no separate native UI frame is needed.
}

void ReleaseRenderWindow()
{
    // SwiftUI owns the UIView. GSDeviceMTL releases its retained CAMetalLayer
    // reference; the host view remains mounted until the emulator screen closes.
}

bool IsFullscreen()
{
    return true;
}

void SetFullscreen(bool)
{
    // POCKETSTATION owns layout; fullscreen changes are expressed by SwiftUI.
}

void OnCaptureStarted(const std::string&)
{
}

void OnCaptureStopped()
{
}
} // namespace Host
