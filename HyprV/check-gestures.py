# SPDX-License-Identifier: GPL-2.0-only
"""Replay contacts through the integrated classifier without sending desktop actions."""
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "Sources/HyprVInput/HyprV.m").read_text()
end = source.index("static int listenTouches(")
classifier = source[source.rindex("typedef struct {", 0, source.index("} Vec;")):end]
harness = r"""
#import <Cocoa/Cocoa.h>
#include <assert.h>
static BOOL option;
static int actions, begins, commits, cancels;
static double dx, dy;
static NSString *last;
static void action(NSString *name) { actions++; last = name; }
static void command(NSArray *args) { action(args.firstObject); }
static int dragHandler(uint32_t w, int phase, double x, double y, bool resize) {
    if (phase == 6) begins++;
    if (phase == 7) { dx=x; dy=y; }
    if (phase == 8) commits++;
    if (phase == 9) cancels++;
    return 0;
}
#define CGEventSourceFlagsState(source) (option ? kCGEventFlagMaskAlternate : 0)
#define dispatch_async(queue, block) (block)()
"""
# Suppress gesture logging as well as real shortcuts.
classifier = classifier[:classifier.index("[[NSString stringWithFormat:")] + classifier[classifier.index("if (n == 3 && !opt)"):]
extras = (Path(__file__).resolve().parents[1] / "Sources/HyprVInput/Extras.h").read_text()
resize = extras[extras.index("static CGRect resizedBounds"):extras.index("static void writeLatestFrame")]
cases = r"""
static double clockTime;
static void sendContacts(int n, float x, float y) {
    Touch t[4] = {0};
    for(int i=0;i<n;i++) t[i].pos=(Vec){.5+x,.5+y};
    clockTime+=.06;
    fingers(NULL,t,n,clockTime,0);
}
static void start(int n, BOOL alt) {
    sendContacts(0,0,0);
    actions=begins=commits=cancels=0;
    option=alt; last=nil; clockTime+=2;
    sendContacts(n,0,0);
}
int main(void) { @autoreleasepool {
    for(int s=-1;s<=1;s+=2) {
        start(3,NO); sendContacts(3,.11*s,0); sendContacts(3,.2*s,0);
        assert(actions==1 && [last isEqual:@"hub"]);
        start(3,NO); sendContacts(3,0,.11*s);
        assert(actions==1 && [last isEqual:@"term"]);
        start(3,YES); sendContacts(3,0,.11*s);
        assert(actions==1 && [last isEqual:@"calendar"]);
        start(4,YES); sendContacts(4,0,.11*s);
        assert(actions==1 && [last isEqual:@"overview"]);
        start(4,NO); sendContacts(4,.11*s,0); sendContacts(3,.2*s,0);
        assert(!actions && !begins);
        start(4,NO); sendContacts(4,0,.12*s);
        assert(!actions && !begins);
        start(3,YES); sendContacts(3,.07*s,0); sendContacts(3,.01*s,.11*s);
        sendContacts(0,0,0);
        assert(begins==1 && commits==1 && !cancels && !actions);
        assert(fabs(dx-.01*s)<.001 && fabs(dy-.11*s)<.001);
        start(3,YES); sendContacts(3,.07*s,0); sendContacts(4,.07*s,0);
        sendContacts(0,0,0);
        assert(begins==1 && !commits && cancels==1 && !actions);
    }
    for (int left=0;left<=1;left++) for (int top=0;top<=1;top++) {
        CGPoint origin=CGPointMake(100,200);
        CGSize size=CGSizeMake(800,600);
        CGPoint start=CGPointMake(left?120:880,top?220:780);
        CGRect result=resizedBounds(origin,size,start,CGPointMake(start.x+35,start.y-20));
        assert(CGRectGetWidth(result)==(left?765:835));
        assert(CGRectGetHeight(result)==(top?620:580));
        assert((left?CGRectGetMaxX(result):CGRectGetMinX(result))==(left?900:100));
        assert((top?CGRectGetMaxY(result):CGRectGetMinY(result))==(top?800:200));
        assert(CGRectEqualToRect(resizedBounds(origin,size,start,start),CGRectMake(100,200,800,600)));
    }
    puts("PASS: four resize corners, fixed opposite edge and zero displacement");
    puts("PASS: panel routing, native overview, four-finger pass-through, net travel, cancellation");
} }
"""
with tempfile.TemporaryDirectory() as directory:
    binary = Path(directory) / "check"
    subprocess.run(
        ["clang", "-x", "objective-c", "-fobjc-arc", "-framework", "Cocoa", "-", "-o", binary],
        input=harness + classifier + resize + cases, text=True, check=True,
    )
    subprocess.run([binary], check=True)
