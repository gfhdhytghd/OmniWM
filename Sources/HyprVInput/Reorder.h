// SPDX-License-Identifier: GPL-2.0-only
// Only reorder windows belonging to the active workspace; never send an activation.
extern AXError _AXUIElementGetWindow(AXUIElementRef, CGWindowID *);
static BOOL hasModalChild(AXUIElementRef window) {
    if (!window) return YES;
    NSString *role = attr(window, kAXRoleAttribute);
    NSString *subrole = attr(window, kAXSubroleAttribute);
    if (![role isEqual:@"AXWindow"] || ![subrole isEqual:@"AXStandardWindow"] ||
        [attr(window, kAXModalAttribute) boolValue]) return YES;
    for (id child in attr(window, kAXChildrenAttribute)) {
        if ([attr((__bridge AXUIElementRef)child, kAXRoleAttribute) isEqual:@"AXSheet"]) return YES;
    }
    return NO;
}
static void raiseWithoutFocus(NSString *request) {
    if (!AXIsProcessTrusted())
        return;
    NSArray *groups = [request componentsSeparatedByString:@":"];
    if (groups.count != 4)
        return;
    NSSet *owners = [NSSet setWithArray:[groups[3] componentsSeparatedByString:@","]];
    NSSet *tiles = [NSSet setWithArray:[groups[1] componentsSeparatedByString:@","]];
    NSSet *floats = [NSSet setWithArray:[groups[2] componentsSeparatedByString:@","]];
    NSArray *list =
        CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    BOOL seen = NO;
    NSMutableArray *behind = [NSMutableArray array];
    for (NSDictionary *w in list) {
        if ([w[@"kCGWindowLayer"] intValue] != 0)
            continue;
        NSString *num = [w[@"kCGWindowNumber"] stringValue];
        if ([tiles containsObject:num])
            seen = YES;
        if (seen && [floats containsObject:num])
            [behind addObject:w];
    }
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (!behind.count || !front) return;
    AXUIElementRef owner = AXUIElementCreateApplication(front.processIdentifier);
    AXUIElementSetMessagingTimeout(owner, .08);
    id focused = attr(owner, kAXFocusedWindowAttribute);
    CFRelease(owner);
    CGWindowID active = 0;
    if (!focused || [attr((__bridge AXUIElementRef)focused, kAXModalAttribute) boolValue] ||
        _AXUIElementGetWindow((__bridge AXUIElementRef)focused, &active) != kAXErrorSuccess ||
        ![owners containsObject:@(active).stringValue]) return;
    for (id child in attr((__bridge AXUIElementRef)focused, kAXChildrenAttribute))
        if ([attr((__bridge AXUIElementRef)child, kAXRoleAttribute) isEqual:@"AXSheet"]) return;
    for (NSDictionary *entry in behind.reverseObjectEnumerator) {
        pid_t pid = [entry[@"kCGWindowOwnerPID"] intValue];
        if (pid == front.processIdentifier ||
            NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != front.processIdentifier)
            continue;
        AXUIElementRef app = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(app, .1);
        NSArray *wins = attr(app, kAXWindowsAttribute);
        CFRelease(app);
        for (id obj in wins) {
            CGWindowID wid = 0;
            AXUIElementRef el = (__bridge AXUIElementRef)obj;
            if (_AXUIElementGetWindow(el, &wid) != kAXErrorSuccess ||
                wid != [entry[@"kCGWindowNumber"] unsignedIntValue])
                continue;
            AXUIElementSetMessagingTimeout(el, .1);
            if (!hasModalChild(el)) {
                AXError result = AXUIElementPerformAction(el, kAXRaiseAction);
                if (result != kAXErrorSuccess) NSLog(@"HyprV raise %u: %d", wid, result);
            }
            break;
        }
    }
}
static void refreshFloatingOrder(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:@"HyprVRefreshOrder" object:nil];
}
// Re-read the actual order on the worker. A submitted WindowServer transaction
// can succeed without changing the relative order of another process's windows.
void HyprVVerifyOrder(const char *request) {
    static NSUInteger generation;
    static dispatch_queue_t queue;
    if (!queue) queue = dispatch_queue_create("app.hyprv.verify-order", DISPATCH_QUEUE_SERIAL);
    NSUInteger ticket = ++generation;
    if (!request) return;
    NSString *key = @(request);
    // Native activation may reorder windows again after the first click.
    // Re-read actual ranks on each pass. A settled order costs no AX calls.
    for (NSNumber *delay in @[@0, @0.085, @0.22]) {
        later(delay.doubleValue, ^{
            if (ticket != generation) return;
            dispatch_async(queue, ^{ @autoreleasepool { raiseWithoutFocus(key); } });
        });
    }
}
