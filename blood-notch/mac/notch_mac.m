// Display, pointer and accessibility queries for mac.blood. Call them on the main thread.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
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
