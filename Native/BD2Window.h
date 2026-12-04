#import <AppKit/AppKit.h>

static inline NSWindow *BD2GameWindow(void) {
    return NSApp.mainWindow ?: NSApp.keyWindow;
}
