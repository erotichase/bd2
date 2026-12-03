#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/ApplicationServices.h>
#import <signal.h>

static CGRect windowBounds(pid_t pid) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *window in windows) {
        if ([window[(id)kCGWindowOwnerPID] intValue] != pid || [window[(id)kCGWindowLayer] intValue] != 0) continue;
        CGRect box = CGRectZero;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(id)kCGWindowBounds], &box);
        if (box.size.width > 200 && box.size.height > 120) return box;
    }
    return CGRectNull;
}
static CGDirectDisplayID windowDisplay(CGRect bounds) {
    CGDirectDisplayID display = 0;
    uint32_t count = 0;
    if (!CGRectIsNull(bounds)) {
        CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        CGGetDisplaysWithPoint(center, 1, &display, &count);
        if (!count) CGGetDisplaysWithRect(bounds, 1, &display, &count);
    }
    return display;
}
static NSNumber *windowAttribute(pid_t pid, CFStringRef attribute, NSNumber *setValue) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    CFTypeRef value = NULL;
    NSNumber *answer = nil;
    if (AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&value) == kAXErrorSuccess && value) {
        CFArrayRef windows = (CFArrayRef)value;
        if (CFArrayGetCount(windows)) {
            AXUIElementRef window = (AXUIElementRef)CFArrayGetValueAtIndex(windows,0);
            if (setValue) AXUIElementSetAttributeValue(window,attribute,(__bridge CFTypeRef)setValue);
            CFTypeRef state = NULL;
            if (AXUIElementCopyAttributeValue(window,attribute,&state) == kAXErrorSuccess) answer=CFBridgingRelease(state);
        }
        CFRelease(value);
    }
    CFRelease(app);
    return answer;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) return 2;
        pid_t pid = atoi(argv[1]);
        NSRunningApplication *target = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (![target.bundleIdentifier isEqual:@"local.bd2.offline-performance-probe"] ||
            ![target.executableURL.lastPathComponent isEqual:@"UnityPlayer"]) return 2;
        NSString *mode = @(argv[2]);
        if ([mode isEqual:@"focus"]) {
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            double idle = MIN(CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState,kCGEventKeyDown),
                              CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState,kCGEventLeftMouseDown));
            if (front.processIdentifier != pid && [front.executableURL.lastPathComponent isEqual:@"UnityPlayer"] && idle < 30) {
                puts("busy"); return 0;
            }
            [target activateWithOptions:0];
            AXUIElementRef app = AXUIElementCreateApplication(pid);
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute, kCFBooleanTrue);
            CFTypeRef windows = NULL;
            if (AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &windows) == kAXErrorSuccess && windows) {
                if (CFArrayGetCount((CFArrayRef)windows) > 0) {
                    AXUIElementRef window = (AXUIElementRef)CFArrayGetValueAtIndex((CFArrayRef)windows,0);
                    AXUIElementPerformAction(window,kAXRaiseAction);
                }
                CFRelease(windows);
            }
            CFRelease(app);
            // NSRunningApplication 的激活状态在主运行循环的下一轮才会刷新。
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.4];
            do {
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.025]];
            } while (!target.active && deadline.timeIntervalSinceNow > 0);
        } else if ([mode isEqual:@"hold-background"]) {
            if (!target.isActive) return 0;
            // 只激活测量器，用一扇空白小窗保持游戏可见但不在前台。
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            [NSApp finishLaunching];
            NSRect work = NSScreen.mainScreen.visibleFrame;
            NSWindow *panel = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(work)+8,NSMaxY(work)-65,120,28)
                                  styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
            panel.title = @"离线性能测量";
            [NSApp activateIgnoringOtherApps:YES];
            [panel makeKeyAndOrderFront:nil];
            [NSApp run];
            return 0;
        } else if ([mode isEqual:@"hide"]) {
            [target hide];
        } else if ([mode isEqual:@"show"]) {
            [target unhide];
        } else if ([mode isEqual:@"minimize"] || [mode isEqual:@"unminimize"]) {
            windowAttribute(pid,kAXMinimizedAttribute,@([mode isEqual:@"minimize"]));
        } else if ([mode isEqual:@"fullscreen"] || [mode isEqual:@"windowed"]) {
            windowAttribute(pid,CFSTR("AXFullScreen"),@([mode isEqual:@"fullscreen"]));
        } else if ([mode isEqual:@"geometry"]) {
            CGRect b = windowBounds(pid);
            if (!CGRectIsNull(b)) {
                CGDirectDisplayID display = windowDisplay(b);
                NSNumber *full = windowAttribute(pid,CFSTR("AXFullScreen"),nil);
                CGFloat scale=1;
                int maximumHz=0;
                for (NSScreen *screen in NSScreen.screens) {
                    if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue]==display) {
                        scale=screen.backingScaleFactor;
                        maximumHz=(int)screen.maximumFramesPerSecond;
                    }
                }
                printf("{\"width_points\":%.0f,\"height_points\":%.0f,\"x\":%.0f,\"y\":%.0f,\"scale\":%.1f,"
                       "\"display_id\":%u,\"built_in\":%s,\"maximum_hz\":%d,\"fullscreen\":%s}\n",
                       b.size.width,b.size.height,b.origin.x,b.origin.y,scale,display,
                       CGDisplayIsBuiltin(display)?"true":"false",maximumHz,full.boolValue?"true":"false");return 0;
            }
            puts("null");return 0;
        } else if (![mode isEqual:@"status"]) {
            return 2;
        }
        CGRect bounds = windowBounds(pid);
        printf("{\"minimized\":%s,\"active\":%s,\"hidden\":%s,\"onscreen\":%s,\"display_id\":%u}\n",
               windowAttribute(pid,kAXMinimizedAttribute,nil).boolValue?"true":"false",target.active?"true":"false",
               target.hidden?"true":"false",CGRectIsNull(bounds)?"false":"true",windowDisplay(bounds));
    }
    return 0;
}
