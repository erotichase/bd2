#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>

typedef void (*BD2PresentationCallback)(int visibility, int refreshRate, int lowPower, int thermal);
static BD2PresentationCallback sink;
static NSMutableArray *observers;
static __weak NSWindow *playerWindow;
static int lastVisibility = -1, lastRefresh, lastLowPower, lastThermal;

static void publishPresentation(void) {
    if (!sink) return;
    NSWindow *window = playerWindow;
    if (!window) {
        window = NSApp.mainWindow ?: NSApp.keyWindow;
        if (window.canBecomeMainWindow && ![window isKindOfClass:NSPanel.class]) playerWindow = window;
    }
    int visibility = NSApp.isActive ? 2 : 1;
    if (NSApp.isHidden || (window && (!window.isVisible || window.isMiniaturized ||
                                     !(window.occlusionState & NSWindowOcclusionStateVisible)))) visibility = 0;
    NSScreen *screen = window.screen ?: NSScreen.mainScreen;
    NSNumber *number = screen.deviceDescription[@"NSScreenNumber"];
    CGDisplayModeRef mode = number ? CGDisplayCopyDisplayMode(number.unsignedIntValue) : NULL;
    double hz = mode ? CGDisplayModeGetRefreshRate(mode) : 0;
    if (mode) CGDisplayModeRelease(mode);
    int refresh = hz >= 1 ? (int)lround(hz) : (int)screen.maximumFramesPerSecond;
    NSProcessInfo *process = NSProcessInfo.processInfo;
    int lowPower = process.lowPowerModeEnabled, thermal = (int)process.thermalState;
    if (lastVisibility == visibility && lastRefresh == refresh && lastLowPower == lowPower && lastThermal == thermal) return;
    lastVisibility = visibility;
    lastRefresh = refresh;
    lastLowPower = lowPower;
    lastThermal = thermal;
    sink(visibility, refresh, lowPower, thermal);
}

void BD2WatchPresentation(BD2PresentationCallback callback) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ BD2WatchPresentation(callback); });
        return;
    }
    if (observers) return;
    sink = callback;
    observers = [NSMutableArray new];
    NSArray *names = @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification,
                       NSApplicationDidHideNotification, NSApplicationDidUnhideNotification,
                       NSApplicationDidChangeScreenParametersNotification, NSWindowDidBecomeMainNotification,
                       NSWindowDidChangeScreenNotification, NSWindowDidChangeOcclusionStateNotification,
                       NSWindowDidMiniaturizeNotification, NSWindowDidDeminiaturizeNotification,
                       NSProcessInfoPowerStateDidChangeNotification, NSProcessInfoThermalStateDidChangeNotification];
    for (NSNotificationName name in names) {
        id token = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *event) {
                publishPresentation();
            }];
        [observers addObject:token];
    }
    publishPresentation();
}

void BD2StopWatchingPresentation(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ BD2StopWatchingPresentation(); });
        return;
    }
    sink = NULL;
    for (id token in observers) [NSNotificationCenter.defaultCenter removeObserver:token];
    observers = nil;
    playerWindow = nil;
    lastVisibility = -1;
}
