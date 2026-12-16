// SPDX-License-Identifier: GPL-2.0-only
#import <stdatomic.h>
static CFMachPortRef tap;
static id managedDragElement;
void HyprVSetDragElement(void *element) { managedDragElement = (__bridge id)element; }
// A slow AX client must not accumulate a FIFO of stale pointer coordinates.
static void writeLatestFrame(id window, BOOL resize, CGPoint position, CGSize size) {
    static dispatch_queue_t queue;
    static atomic_ulong sequence;
    if (!queue)
        queue = dispatch_queue_create("app.hyprv.floating-drag", DISPATCH_QUEUE_SERIAL);
    unsigned long ticket = atomic_fetch_add(&sequence, 1) + 1;
    dispatch_async(queue, ^{
      if (ticket != atomic_load(&sequence))
          return;
      AXValueRef value =
          resize ? AXValueCreate(kAXValueCGSizeType, &size) : AXValueCreate(kAXValueCGPointType, &position);
      if (!value)
          return;
      AXUIElementSetAttributeValue((__bridge AXUIElementRef)window,
                                   resize ? kAXSizeAttribute : kAXPositionAttribute, value);
      CFRelease(value);
    });
}
static CGEventRef mouse(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *data) {
    static CGWindowID target;
    static id w;
    static CGPoint origin, start;
    static CGSize size;
    static BOOL resize, tiled;
    static BOOL tracking, pendingAxis;
    static double last;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (tiled && tracking)
            dragHandler(target, 4, 0, 0, resize);
        tracking = tiled = NO;
        w = nil;
        CGEventTapEnable(tap, true);
        return event;
    }
    if (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseUp)
        dispatch_async(dispatch_get_main_queue(), ^{ refreshFloatingOrder(); });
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
        start = p;
        resize = shift;
        tracking = pendingAxis = NO;
        tiled = NO;
        w = nil;
        target = (CGWindowID)CGEventGetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer);
        managedDragElement = nil;
        int mode = target ? dragHandler(target, 0, p.x, p.y, resize) : -1;
        if (mode == 2) {
            tracking = tiled = pendingAxis = YES;
            return NULL;
        }
        if (mode != 1) {
            w = managedDragElement;
            managedDragElement = nil;
            if (!w) {
                AXUIElementRef system = AXUIElementCreateSystemWide(), hit = NULL;
                AXUIElementSetMessagingTimeout(system, .04);
                AXUIElementCopyElementAtPosition(system, p.x, p.y, &hit);
                CFRelease(system);
                if (!hit)
                    return event;
                w = attr(hit, kAXWindowAttribute);
                if (!w && [attr(hit, kAXRoleAttribute) isEqual:@"AXWindow"])
                    w = (__bridge id)hit;
                CFRelease(hit);
            }
            if (!w)
                return event;
            AXUIElementRef el = (__bridge AXUIElementRef)w;
            AXUIElementSetMessagingTimeout(el, .04);
            if (_AXUIElementGetWindow(el, &target) != kAXErrorSuccess || !target) {
                w = nil;
                return event;
            }
            if (mode != 0) mode = dragHandler(target, 0, p.x, p.y, resize);
            managedDragElement = nil;
            if (mode < 0) {
                w = nil;
                return event;
            }
            if (mode == 0) {
                id a = attr(el, resize ? kAXSizeAttribute : kAXPositionAttribute);
                BOOL ok =
                    a && (resize ? AXValueGetValue((__bridge AXValueRef)a, kAXValueCGSizeType, &size)
                                 : AXValueGetValue((__bridge AXValueRef)a, kAXValueCGPointType, &origin));
                if (!ok) {
                    w = nil;
                    return event;
                }
            }
        }
        tiled = mode == 1;
        tracking = YES;
        if (tiled && dragHandler(target, 1, p.x, p.y, resize) < 0) {
            tracking = NO;
            w = nil;
            return event;
        }
        return NULL;
    }
    if (tracking && (type == kCGEventLeftMouseDragged || type == kCGEventLeftMouseUp)) {
        BOOL end = type == kCGEventLeftMouseUp;
        if (pendingAxis) {
            CGFloat dx = fabs(p.x - start.x), dy = fabs(p.y - start.y);
            if (MAX(dx, dy) < 4) {
                if (end) tracking = tiled = pendingAxis = NO;
                return NULL;
            }
            pendingAxis = NO;
            if (dragHandler(target, dy > dx ? 5 : 1, start.x, start.y, false) < 0) {
                tracking = tiled = NO;
                return NULL;
            }
        }
        if (tiled) {
            dragHandler(target, end ? 3 : 2, p.x, p.y, resize);
        } else {
            CGFloat dx = p.x - start.x, dy = p.y - start.y;
            writeLatestFrame(w, resize, CGPointMake(origin.x + dx, origin.y + dy),
                             CGSizeMake(MAX(180, size.width + dx), MAX(100, size.height + dy)));
        }
        if (end) {
            tracking = NO;
            w = nil;
        }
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
