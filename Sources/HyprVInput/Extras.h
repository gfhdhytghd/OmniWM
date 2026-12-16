// SPDX-License-Identifier: GPL-2.0-only
static CFMachPortRef tap;
static CGEventRef mouse(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *data) {
    static CGWindowID target;
    static id w;
    static CGPoint origin, start;
    static CGSize size;
    static BOOL resize, tiled;
    static double lastResize;
    static double last;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        CGEventTapEnable(tap, true);
        return event;
    }
    CGEventFlags flags = CGEventGetFlags(event);
    BOOL opt = flags & kCGEventFlagMaskAlternate, shift = flags & kCGEventFlagMaskShift;
    CGPoint p = CGEventGetLocation(event);
    if (type == kCGEventScrollWheel && opt &&
        !(flags & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl))) {
        int dy = (int)CGEventGetIntegerValueField(event, kCGScrollWheelEventDeltaAxis1);
        if (!dy)
            return event;
        double now = NSProcessInfo.processInfo.systemUptime;
        if (now - last > .25) {
            last = now;
            dispatch_async(dispatch_get_main_queue(), ^{
              command(shift ? @[ @"move-to-workspace", dy > 0 ? @"down" : @"up" ]
                            : @[ @"switch-workspace", dy > 0 ? @"prev" : @"next" ]);
            });
        }
        return NULL;
    }
    if (type == kCGEventLeftMouseDown && opt &&
        !(flags & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl))) {
        AXUIElementRef system = AXUIElementCreateSystemWide(), hit = NULL;
        AXUIElementSetMessagingTimeout(system, .1);
        AXUIElementCopyElementAtPosition(system, p.x, p.y, &hit);
        CFRelease(system);
        if (!hit)
            return event;
        w = attr(hit, kAXWindowAttribute);
        if (!w && [attr(hit, kAXRoleAttribute) isEqual:@"AXWindow"])
            w = (__bridge id)hit;
        CFRelease(hit);
        if (!w)
            return event;
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)w, .08);
        target = 0;
        _AXUIElementGetWindow((__bridge AXUIElementRef)w, &target);
        id a = attr((__bridge AXUIElementRef)w, kAXPositionAttribute),
           b = attr((__bridge AXUIElementRef)w, kAXSizeAttribute);
        if (!a || !b || !AXValueGetValue((__bridge AXValueRef)a, kAXValueCGPointType, &origin) ||
            !AXValueGetValue((__bridge AXValueRef)b, kAXValueCGSizeType, &size)) {
            w = nil;
            return event;
        }
        if (!target) {
            w = nil;
            return event;
        }
        int mode = dragHandler(target, 0, 0, 0, 0, 0);
        if (mode < 0) {
            w = nil;
            return event;
        }
        tiled = mode == 1;
        start = p;
        resize = shift;
        lastResize = 0;
        return NULL;
    }
    if (w && type == kCGEventLeftMouseDragged) {
        CGFloat x = p.x - start.x, y = p.y - start.y;
        if (tiled) {
            double now = NSProcessInfo.processInfo.systemUptime;
            if (resize && now - lastResize > 1.0 / 30) {
                lastResize = now;
                dragHandler(target, 2, x, y, size.width, size.height);
            }
        } else {
            CGPoint pos = {origin.x + x, origin.y + y};
            CGSize sz = {MAX(180, size.width + x), MAX(100, size.height + y)};
            AXValueRef value =
                resize ? AXValueCreate(kAXValueCGSizeType, &sz) : AXValueCreate(kAXValueCGPointType, &pos);
            if (value) {
                AXUIElementSetAttributeValue((__bridge AXUIElementRef)w,
                                             resize ? kAXSizeAttribute : kAXPositionAttribute, value);
                CFRelease(value);
            }
        }
        return NULL;
    }
    if (w && type == kCGEventLeftMouseUp) {
        if (tiled)
            dragHandler(target, resize ? 2 : 1, p.x - start.x, p.y - start.y, size.width, size.height);
        w = nil;
        return NULL;
    }
    return event;
}
static void enableMouse(void) {
    if (tap || !AXIsProcessTrusted())
        return;
    tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
                           CGEventMaskBit(kCGEventScrollWheel) | CGEventMaskBit(kCGEventLeftMouseDown) |
                               CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventLeftMouseUp),
                           mouse, NULL);
    if (tap) {
        CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
        CFRelease(source);
    }
}
