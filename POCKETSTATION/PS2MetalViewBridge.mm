// SPDX-License-Identifier: GPL-3.0-or-later
// UIKit-only view factory used by the POCKETSTATION SwiftUI app target.
#import <UIKit/UIKit.h>
#import <QuartzCore/CAMetalLayer.h>
#import <Metal/Metal.h>
#import <dispatch/dispatch.h>

#include "../native/ps2/PS2IOSMetalHost.h"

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
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    const CGFloat screen_scale = self.window.screen.scale;
    const CGFloat scale = screen_scale > 0.0 ? screen_scale : UIScreen.mainScreen.scale;
    self.contentScaleFactor = scale;
    CAMetalLayer* metal_layer = (CAMetalLayer*)self.layer;
    metal_layer.contentsScale = scale;
    metal_layer.drawableSize = CGSizeMake(self.bounds.size.width * scale,
                                           self.bounds.size.height * scale);
}
@end

namespace
{
__strong UIView* s_render_view = nil;
}

extern "C" void* ps2_metal_host_create_view(void)
{
    if (![NSThread isMainThread])
        return nullptr;
    UIView* view = [[PS2MetalRenderView alloc] initWithFrame:CGRectZero];
    return (__bridge_retained void*)view;
}

extern "C" void ps2_metal_host_release_view(void* opaque_view)
{
    if (!opaque_view)
        return;
    UIView* view = (__bridge_transfer UIView*)opaque_view;
    if ([NSThread isMainThread])
    {
        if (s_render_view == view)
            s_render_view = nil;
        [view removeFromSuperview];
    }
    else
    {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (s_render_view == view)
                s_render_view = nil;
            [view removeFromSuperview];
        });
    }
}

extern "C" int ps2_metal_host_set_render_view(void* opaque_view)
{
    if (!opaque_view)
        return 0;
    __block int valid = 0;
    void (^register_view)(void) = ^{
        UIView* view = (__bridge UIView*)opaque_view;
        if ([view.layer isKindOfClass:[CAMetalLayer class]])
        {
            s_render_view = view;
            valid = 1;
        }
    };
    if ([NSThread isMainThread])
        register_view();
    else
        dispatch_sync(dispatch_get_main_queue(), register_view);
    return valid;
}

extern "C" void ps2_metal_host_clear_render_view(void)
{
    if ([NSThread isMainThread])
        s_render_view = nil;
    else
        dispatch_sync(dispatch_get_main_queue(), ^{
            s_render_view = nil;
        });
}

extern "C" void* ps2_metal_host_get_render_view(void)
{
    if (![NSThread isMainThread])
        return nullptr;
    return (__bridge void*)s_render_view;
}
