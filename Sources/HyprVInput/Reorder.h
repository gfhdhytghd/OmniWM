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
    if (groups.count != 3)
        return;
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
    if (hasModalChild((__bridge AXUIElementRef)focused) ||
        _AXUIElementGetWindow((__bridge AXUIElementRef)focused, &active) != kAXErrorSuccess ||
        ![tiles containsObject:@(active).stringValue]) return;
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
            if (!hasModalChild(el)) AXUIElementPerformAction(el, kAXRaiseAction);
            break;
        }
    }
}
static void scheduleOrder(NSString *key) {
    static NSUInteger latest;
    NSUInteger ticket = ++latest;
    later(.04, ^{
      if (ticket == latest)
          raiseWithoutFocus(key);
    });
    later(.32, ^{
      if (ticket == latest)
          raiseWithoutFocus(key);
    });
}
