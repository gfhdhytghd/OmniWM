// SPDX-License-Identifier: GPL-2.0-only
// Only auto-hide a side panel opened by this edge.
static void checkEdges(NSEvent *event) {
    static BOOL sideLatch, edgeOpened;
    static double sideSince;
    NSPoint p = NSEvent.mouseLocation;
    double now = NSProcessInfo.processInfo.systemUptime;
    for (NSScreen *s in NSScreen.screens) {
        if (!NSPointInRect(p, s.frame))
            continue;
        CGFloat right = NSMaxX(s.frame) - p.x;
        if (right > 80) {
            sideLatch = NO;
            sideSince = 0;
        }
        if (right <= 2 && !sideLatch && event.deltaX > 0) {
            if (!sideSince)
                sideSince = now;
            if (now - sideSince > .20) {
                sideLatch = YES;
                NSRunningApplication *a = panel(@"hub");
                if (!a || a.hidden) {
                    edgeOpened = YES;
                    action(@"hub");
                }
            }
        } else if (right > 2)
            sideSince = 0;
        if (edgeOpened && right > 450) {
            edgeOpened = NO;
            [panel(@"hub") hide];
        }
        break;
    }
}
