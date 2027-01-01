// Display, pointer and accessibility queries for mac.blood. Call them on the main thread.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ServiceManagement/ServiceManagement.h>
#include <stdint.h>

void notch_mac_mouse(float *out, size_t len) {
    if (len < 2) return;
    @autoreleasepool {
        NSPoint p = [NSEvent mouseLocation];
        out[0] = (float)p.x;
        out[1] = (float)p.y;
    }
}

bool notch_mac_reduce_motion(void) {
    @autoreleasepool {
        return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    }
}

// Writes x, y, w, h, notch width, notch height. Returns 0 without a screen, 1 without a notch,
// 2 with one.
uint32_t notch_mac_display(float *out, size_t len) {
    if (len < 6) return 0;
    @autoreleasepool {
        NSArray<NSScreen *> *screens = NSScreen.screens;
        // screens[0] holds the menu bar; mainScreen would follow keyboard focus between displays.
        NSScreen *pick = screens.firstObject;
        BOOL notched = NO;
        for (NSScreen *s in screens) {
            if (s.safeAreaInsets.top > 0) {
                pick = s;
                notched = YES;
                break;
            }
        }
        if (!pick) return 0;
        NSRect f = pick.frame;
        out[0] = (float)f.origin.x;
        out[1] = (float)f.origin.y;
        out[2] = (float)f.size.width;
        out[3] = (float)f.size.height;
        out[4] = notched ? (float)(f.size.width - pick.auxiliaryTopLeftArea.size.width
                                   - pick.auxiliaryTopRightArea.size.width) : 0;
        out[5] = notched ? (float)pick.safeAreaInsets.top : 0;
        return notched ? 2 : 1;
    }
}

// Blood's view reacts to moves only, so a pointer that enters in one jump and stops would go unnoticed.
@interface NotchEntry : NSResponder
@end

@implementation NotchEntry
- (void)mouseEntered:(NSEvent *)e {
    NSEvent *move = [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:e.locationInWindow modifierFlags:0
                                      timestamp:e.timestamp windowNumber:e.windowNumber context:nil
                                    eventNumber:0 clickCount:0 pressure:0];
    if (move) [NSApp postEvent:move atStart:NO];
}
@end

static void watch_entry(NSWindow *w) {
    static NotchEntry *entry;
    if (entry || !w.contentView) return;
    entry = [NotchEntry new];
    [w.contentView addTrackingArea:[[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
               owner:entry userInfo:nil]];
}

// Moves the window titled `Notch` so its top edge sits at `top`, centred on `mid`. Blood's own
// call refuses a frame that lies wholly inside the menu bar.
void notch_mac_place(float mid, float top) {
    @autoreleasepool {
        for (NSWindow *w in NSApp.windows) {
            if (![w.title isEqualToString:@"Notch"]) continue;
            watch_entry(w);
            NSRect f = w.frame;
            NSPoint want = NSMakePoint(round(mid - f.size.width / 2), top - f.size.height);
            if (!NSEqualPoints(f.origin, want)) [w setFrameOrigin:want];
            return;
        }
    }
}

#include "notch_logos.h"

// Draws provider logo `ix` into `px` by `px` straight-alpha RGBA.
bool notch_mac_logo(uint32_t ix, uint32_t px, uint8_t *out, size_t len) {
    if (ix >= sizeof notch_logos / sizeof *notch_logos || len < (size_t)px * px * 4) return false;
    @autoreleasepool {
        NSData *svg = [NSData dataWithBytes:notch_logos[ix] length:strlen(notch_logos[ix])];
        NSImage *image = [[NSImage alloc] initWithData:svg];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(out, px, px, 8, px * 4, space,
                                               kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if (!image || !c) { CGContextRelease(c); return false; }
        memset(out, 0, (size_t)px * px * 4);
        NSGraphicsContext *was = NSGraphicsContext.currentContext;
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:NO];
        [image drawInRect:NSMakeRect(0, 0, px, px)];
        NSGraphicsContext.currentContext = was;
        CGContextRelease(c);
        for (size_t i = 0; i < (size_t)px * px * 4; i += 4) {
            uint32_t a = out[i + 3];
            if (a == 0 || a == 255) continue;
            for (int k = 0; k < 3; k++) {
                uint32_t v = (out[i + k] * 255u + a / 2) / a;
                out[i + k] = (uint8_t)(v > 255 ? 255 : v);
            }
        }
        return true;
    }
}

// The working rings. Core Animation turns them in the window server, so this process stays asleep.
enum { RINGS = 8 };
static CALayer *rings[RINGS];

static CALayer *make_ring(CGFloat size) {
    CALayer *ring = [CALayer layer];
    ring.bounds = CGRectMake(0, 0, size, size);
    ring.zPosition = 1000;
    ring.opacity = 0;
    for (int i = 0; i < 2; i++) {
        CAShapeLayer *arc = [CAShapeLayer layer];
        CGMutablePathRef p = CGPathCreateMutable();
        CGPathAddArc(p, NULL, size / 2, size / 2, size / 2 - 1, M_PI_2, M_PI_2 - (i ? 1.7 : 2 * M_PI), true);
        arc.path = p;
        CGPathRelease(p);
        arc.fillColor = NULL;
        arc.strokeColor = CGColorGetConstantColor(kCGColorWhite);
        arc.opacity = i ? 0.95 : 0.18;
        arc.lineWidth = 1.75;
        arc.lineCap = kCALineCapRound;
        arc.contentsScale = 2;
        [ring addSublayer:arc];
    }
    return ring;
}

// Shows one ring `size` points wide per pair in `at`: points right of the window's middle, and below its top.
void notch_mac_rings(const float *at, size_t len, bool still, float size) {
    @autoreleasepool {
        size_t n = MIN(len / 2, (size_t)RINGS);
        NSView *root = nil;
        for (NSWindow *w in NSApp.windows) {
            if ([w.title isEqualToString:@"Notch"]) { root = w.contentView; break; }
        }
        if (!root.layer) return;
        CGSize box = root.bounds.size;
        bool down = root.isFlipped || root.layer.geometryFlipped;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        for (size_t i = 0; i < RINGS; i++) {
            CALayer *ring = rings[i];
            if (i >= n) {
                if (ring.opacity > 0) {
                    ring.opacity = 0;
                    [ring removeAllAnimations];
                }
                continue;
            }
            if (!ring) ring = rings[i] = make_ring(size);
            if (ring.superlayer != root.layer) [root.layer addSublayer:ring];
            // Kept to tell a ring that moved in the notch from one whose window only grew.
            NSPoint spot = NSMakePoint(at[2 * i], at[2 * i + 1]), was = [[ring valueForKey:@"spot"] pointValue];
            CGPoint place = CGPointMake(box.width / 2 + spot.x, down ? spot.y : box.height - spot.y);
            if (!CGPointEqualToPoint(ring.position, place)) ring.position = place;
            if (ring.opacity == 0 || hypot(spot.x - was.x, spot.y - was.y) > 1) {
                [ring setValue:[NSValue valueWithPoint:spot] forKey:@"spot"];
                ring.opacity = 1;
                CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
                fade.fromValue = @0;
                fade.duration = 0.2;
                fade.beginTime = CACurrentMediaTime() + 0.25;  // After the shape has opened
                fade.fillMode = kCAFillModeBackwards;
                [ring addAnimation:fade forKey:@"fade"];
            }
            bool turning = [ring animationForKey:@"turn"] != nil;
            if (!still && !turning) {
                CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
                turn.fromValue = @0;
                turn.toValue = @(-2 * M_PI);
                turn.duration = 1.4;
                turn.repeatCount = HUGE_VALF;
                turn.removedOnCompletion = NO;
                turn.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
                [ring addAnimation:turn forKey:@"turn"];
            } else if (still && turning) {
                [ring removeAnimationForKey:@"turn"];
            }
        }
        [CATransaction commit];
    }
}

// Lights the box at `at` (x, y from the top, w, h) in the notch window, or nothing for a `level` of 0. `moved` says the
// box is another one than before, so the old light fades out where it was while the new one fades in.
void notch_mac_highlight(const float *at, size_t len, float radius, float level, bool moved) {
    static CALayer *lights[2];
    static int now;
    static float was;
    if (len < 4 || (level == 0 && was == 0)) return;
    @autoreleasepool {
        NSView *root = nil;
        for (NSWindow *w in NSApp.windows) {
            if ([w.title isEqualToString:@"Notch"]) { root = w.contentView; break; }
        }
        if (!root.layer) return;
        if (moved && level > 0 && was > 0) {
            [CATransaction begin];
            [CATransaction setAnimationDuration:0.32];
            lights[now].opacity = 0;
            [CATransaction commit];
            now = !now;
        }
        if (!lights[now]) {
            lights[now] = [CALayer layer];
            lights[now].backgroundColor = CGColorGetConstantColor(kCGColorWhite);
            lights[now].cornerCurve = kCACornerCurveContinuous;
            lights[now].zPosition = 999;
            lights[now].opacity = 0;
        }
        CALayer *light = lights[now];
        if (level > 0) {
            CGFloat y = root.isFlipped || root.layer.geometryFlipped ? at[1] : root.bounds.size.height - at[1] - at[3];
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (light.superlayer != root.layer) [root.layer addSublayer:light];
            light.frame = CGRectMake(at[0], y, at[2], at[3]);
            light.cornerRadius = radius;
            [CATransaction commit];
        }
        [CATransaction begin];
        [CATransaction setAnimationDuration:level > 0 ? 0.16 : 0.32];
        light.opacity = level;
        [CATransaction commit];
        was = level;
    }
}

// Native glass behind the open panel, `h` high from `top` and centred on `mid`. It has a window of its own, outside
// Blood's loop: a second Blood window would make that loop poll 60 times a second.
void notch_mac_glass(bool on, float mid, float top, float w, float h, float radius) {
    static NSPanel *panel;
    static bool shown;
    if (!on && !shown) return;
    @autoreleasepool {
        if (!panel) {
            panel = [[NSPanel alloc] initWithContentRect:NSZeroRect
                                               styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered defer:NO];
            panel.level = NSStatusWindowLevel;  // Below the shape, above the menu bar
            panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary
                                       | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle;
            panel.opaque = NO;
            panel.backgroundColor = NSColor.clearColor;
            panel.hasShadow = NO;
            panel.hidesOnDeactivate = NO;
            panel.ignoresMouseEvents = YES;
            panel.animationBehavior = NSWindowAnimationBehaviorNone;
            panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            if (@available(macOS 26.0, *)) {
                NSGlassEffectView *glass = [NSGlassEffectView new];
                glass.cornerRadius = radius;
                panel.contentView = glass;
            } else {
                NSVisualEffectView *blur = [NSVisualEffectView new];
                blur.material = NSVisualEffectMaterialHUDWindow;
                blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
                blur.state = NSVisualEffectStateActive;
                blur.wantsLayer = YES;
                blur.layer.cornerRadius = radius;
                blur.layer.masksToBounds = YES;
                panel.contentView = blur;
            }
        }
        if (on) {
            NSRect want = NSMakeRect(round(mid - w / 2), top - h, w, h);
            if (!NSEqualRects(panel.frame, want)) [panel setFrame:want display:YES];
        }
        if (on == shown) return;
        shown = on;
        static int turn;
        int mine = ++turn;
        panel.alphaValue = 0;
        if (!on) { [panel orderOut:nil]; return; }
        [panel orderFrontRegardless];
        // Once the shape has mostly opened over it
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 160 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (mine != turn) return;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
                c.duration = 0.18;
                panel.animator.alphaValue = 1;
            }];
        });
    }
}

void notch_mac_sound(bool needs) {
    @autoreleasepool {
        NSSound *s = [NSSound soundNamed:needs ? @"Ping" : @"Glass"];
        // A sound that is still playing would ignore the second call.
        [s stop];
        s.volume = 0.5;
        [s play];
    }
}

// 0 off, 1 on, 2 waiting for the user's approval in System Settings.
uint32_t notch_mac_login(void) {
    @autoreleasepool {
        switch (SMAppService.mainAppService.status) {
            case SMAppServiceStatusEnabled: return 1;
            case SMAppServiceStatusRequiresApproval: return 2;
            default: return 0;
        }
    }
}

void notch_mac_set_login(bool on) {
    @autoreleasepool {
        SMAppService *app = SMAppService.mainAppService;
        NSError *error = nil;
        BOOL ok = on ? [app registerAndReturnError:&error] : [app unregisterAndReturnError:&error];
        if (on && app.status == SMAppServiceStatusRequiresApproval) [SMAppService openSystemSettingsLoginItems];
        else if (!ok) NSLog(@"bloodline: could not change opening at login: %@", error.localizedDescription);
    }
}

// Writes the bundle path of the app in front and returns its length, or 0.
uint32_t notch_mac_front(uint8_t *out, size_t len) {
    @autoreleasepool {
        const char *path = NSWorkspace.sharedWorkspace.frontmostApplication.bundleURL.path.UTF8String;
        size_t n = path ? strlen(path) : 0;
        if (n == 0 || n > len) return 0;
        memcpy(out, path, n);
        return (uint32_t)n;
    }
}
