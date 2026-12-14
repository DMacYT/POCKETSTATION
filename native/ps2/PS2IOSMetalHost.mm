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
#include <mutex>
#include <optional>

@interface PS2MetalRenderView : UIView
@end

@implementation PS2MetalRenderView
+ (Class)layerClass
{
    return [CAMetalLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self)
    {
        self.backgroundColor = UIColor.blackColor;
        self.opaque = YES;
        self.contentScaleFactor = UIScreen.mainScreen.scale;
        CAMetalLayer* metal_layer = (CAMetalLayer*)self.layer;
        metal_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        metal_layer.framebufferOnly = YES;
        metal_layer.contentsScale = self.contentScaleFactor;
        metal_layer.drawableSize = CGSizeMake(frame.size.width * self.contentScaleFactor,
                                               frame.size.height * self.contentScaleFactor);
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    const CGFloat scale = self.window.screen.scale > 0.0 ? self.window.screen.scale : UIScreen.mainScreen.scale;
    self.contentScaleFactor = scale;
    CAMetalLayer* metal_layer = (CAMetalLayer*)self.layer;
    metal_layer.contentsScale = scale;
    metal_layer.drawableSize = CGSizeMake(self.bounds.size.width * scale,
                                           self.bounds.size.height * scale);
}
@end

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

extern "C" void* ps2_metal_host_create_view(void)
{
    __block PS2MetalRenderView* view = nil;
    OnMainThread(^{
        view = [[PS2MetalRenderView alloc] initWithFrame:CGRectZero];
    });
    return (__bridge_retained void*)view;
}

extern "C" void ps2_metal_host_release_view(void* opaque_view)
{
    if (!opaque_view)
        return;
    UIView* view = (__bridge_transfer UIView*)opaque_view;
    OnMainThread(^{
        [view removeFromSuperview];
    });
}

extern "C" int ps2_metal_host_set_render_view(void* opaque_view)
{
    if (!opaque_view)
        return 0;

    __block bool valid = false;
    OnMainThread(^{
        UIView* view = (__bridge UIView*)opaque_view;
        valid = [view.layer isKindOfClass:[CAMetalLayer class]];
        if (valid)
        {
            std::lock_guard<std::mutex> guard(s_render_view_mutex);
            s_render_view = (PS2MetalRenderView*)view;
        }
    });
    return valid ? 1 : 0;
}

extern "C" void ps2_metal_host_clear_render_view(void)
{
    OnMainThread(^{
        std::lock_guard<std::mutex> guard(s_render_view_mutex);
        s_render_view = nil;
    });
}

// PCSX2 asks the host for the render target on the VM/GS startup path. The
// UIView is SwiftUI-owned; UIKit access and geometry reads stay on main.
namespace Host
{
std::optional<WindowInfo> AcquireRenderWindow(bool)
{
    __block WindowInfo info = {};
    __block bool available = false;
    OnMainThread(^{
        PS2MetalRenderView* view = nil;
        {
            std::lock_guard<std::mutex> guard(s_render_view_mutex);
            view = s_render_view;
        }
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
