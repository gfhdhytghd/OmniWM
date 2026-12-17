// SPDX-License-Identifier: GPL-2.0-only
extern AXError _AXUIElementGetWindow(AXUIElementRef, CGWindowID *);

static void refreshFloatingOrder(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:@"HyprVRefreshOrder" object:nil];
}
