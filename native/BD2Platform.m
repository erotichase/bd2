#import <AppKit/AppKit.h>
#include <stdint.h>
#include <math.h>
#include <stdlib.h>

// 这些调用来自 Unity 的桌面窗口更新循环。坐标使用显示器左上角为原点的点数。
typedef struct { int32_t left, top, right, bottom; } BD2Rect;

// 当前进程固定使用启动时已经发布的 generation。调用方释放 realpath 的返回值。
char *BD2MetalGenerationPath(void) {
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"];
    if (![build isKindOfClass:NSString.class] || build.length == 0 || build.length > 32 ||
        [build rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location != NSNotFound)
        return NULL;
    NSString *home = NSProcessInfo.processInfo.environment[@"HOME"];
    if (!home.isAbsolutePath) home = NSHomeDirectory();
    NSString *root = [home stringByAppendingPathComponent:@"Library/Application Support/BD2Starter/MetalCache"];
    NSString *current = [[root stringByAppendingPathComponent:build] stringByAppendingPathComponent:@"current"];
    return realpath(current.fileSystemRepresentation, NULL);
}

static NSWindow *gameWindow(void) {
    return NSApp.mainWindow ?: NSApp.keyWindow;
}

void BD2ConfigureWindow(void) {
    NSWindow *window = gameWindow();
    window.styleMask |= NSWindowStyleMaskResizable;
    window.contentResizeIncrements = NSMakeSize(1, 1);
    window.collectionBehavior = (window.collectionBehavior & ~(NSWindowCollectionBehaviorFullScreenNone |
                                NSWindowCollectionBehaviorFullScreenAuxiliary)) | NSWindowCollectionBehaviorFullScreenPrimary;
    [window standardWindowButton:NSWindowZoomButton].enabled = YES;
}

int BD2WindowFrame(void *unused, BD2Rect *out) {
    NSWindow *window = gameWindow();
    if (!out || !window || !NSScreen.screens.count) return 0;
    NSRect rect = window.frame;
    CGFloat top = NSMaxY(NSScreen.screens[0].frame);
    *out = (BD2Rect){lround(NSMinX(rect)), lround(top - NSMaxY(rect)),
                     lround(NSMaxX(rect)), lround(top - NSMinY(rect))};
    return 1;
}

int BD2ContentFrame(void *unused, BD2Rect *out) {
    NSWindow *window = gameWindow();
    if (!out || !window) return 0;
    NSSize size = window.contentView.bounds.size;
    *out = (BD2Rect){0, 0, lround(size.width), lround(size.height)};
    return 1;
}

int BD2PositionWindow(void *unused, void *insertAfter, int x, int y, int width, int height, unsigned flags) {
    NSWindow *window = gameWindow();
    if (!window || !NSScreen.screens.count) return 0;
    NSRect frame = window.frame;
    if (!(flags & 1) && width > 0 && height > 0) frame.size = NSMakeSize(width, height);
    if (!(flags & 2)) {
        frame.origin.x = x;
        frame.origin.y = NSMaxY(NSScreen.screens[0].frame) - y - frame.size.height;
    }
    [window setFrame:frame display:YES];
    return 1;
}
