// Display, pointer and accessibility queries for mac.blood. Call them on the main thread.
#import <AppKit/AppKit.h>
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
