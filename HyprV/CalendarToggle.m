// SPDX-License-Identifier: GPL-2.0-only
#import <Cocoa/Cocoa.h>
int main(void) {
    @autoreleasepool {
        NSString *bundle = @"com.apple.iCal";
        NSRunningApplication *app = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle].firstObject;
        NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:@".config/hyprv/calendar.pid"];
        if (app) {
            [@(app.processIdentifier).stringValue writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
            if (!app.hidden) {
                NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, 0));
                for (NSDictionary *w in windows) {
                    if ([w[@"kCGWindowOwnerPID"] intValue] == app.processIdentifier &&
                        [w[@"kCGWindowLayer"] intValue] == 0 && [w[@"kCGWindowBounds"][@"Width"] doubleValue] > 180)
                        { [app hide]; return 0; }
                }
            }
            if (app.hidden) {
                [app unhide];
                [app activateWithOptions:0];
                return 0;
            }
        }
        execl("/usr/bin/open", "open", "-b", "com.apple.iCal", NULL);
        return 1;
    }
}
