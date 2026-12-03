#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <unistd.h>

// 夹具提供 Unity 的宿主窗口和事件接收端，网页和导航走发布版桥接。
typedef void (*NavigationEvent)(int, const char *, const char *);
extern void *BD2WebCreate(int, NavigationEvent, int, int, int, const char *);
extern void BD2WebSetCallbackOwner(void *, int);
extern void WebView_destroy(void *);
extern void WebView_executeJavaScript(void *, const char *, const char *);
extern int sandbox_check(pid_t pid, const char *operation, int filter, ...);

static NSString *const callbackURL = @"neo://success?offline=BD2_FIXTURE_ONLY%2B%2F%3D&blank=&item=a&item=b#fixture";
static NSMutableArray<NSNumber *> *recipients;
static NSMutableSet<NSString *> *scriptResults;
static BOOL payloadUnchanged;
static NSUInteger finishedLoads;

// 固定测试应用的主窗口，使离线导航检查可在后台运行。
@interface CallbackTestApplication : NSApplication
@property(nonatomic, strong) NSWindow *hostWindow;
@end
@implementation CallbackTestApplication
- (NSWindow *)mainWindow { return self.hostWindow; }
@end

static void check(BOOL result, NSString *message) {
    fprintf(result ? stdout : stderr, "%s %s\n", result ? "通过" : "失败", message.UTF8String);
    if (!result) exit(1);
}

static void receiveEvent(int identifier, const char *method, const char *value) {
    if (!strcmp(method, "HandleLoadFinished")) ++finishedLoads;
    if (!strcmp(method, "HandleJavaScriptResult")) [scriptResults addObject:[NSString stringWithUTF8String:value]];
    if (strcmp(method, "HandleUrlChanged") || strncmp(value, "neo:", 4)) return;
    [recipients addObject:@(identifier)];
    payloadUnchanged &= [callbackURL isEqualToString:[NSString stringWithUTF8String:value]];
}

static BOOL waitUntil(BOOL (^condition)(void), NSTimeInterval timeout) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:timeout];
    do {
        if (condition()) return YES;
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
    } while (end.timeIntervalSinceNow > 0);
    return condition();
}

// 记录生产委托的决策，不替它决定回调是否投递。
// 普通 HTTPS 路径仅验证委托返回值；探测地址在交给网络层前由夹具取消。
@interface PolicyObservation : NSObject <WKNavigationDelegate>
@property(nonatomic, strong) id<WKNavigationDelegate> bridge;
@property(nonatomic) NSUInteger callbackDecisions;
@property(nonatomic) NSUInteger blockedCallbacks;
@property(nonatomic) NSUInteger allowedHTTPS;
@end
@implementation PolicyObservation
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self.bridge respondsToSelector:selector];
}
- (id)forwardingTargetForSelector:(SEL)selector {
    return [self.bridge respondsToSelector:selector] ? self.bridge : [super forwardingTargetForSelector:selector];
}
- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action
 decisionHandler:(void (^)(WKNavigationActionPolicy))decision {
    NSURL *url = action.request.URL;
    [self.bridge webView:view decidePolicyForNavigationAction:action decisionHandler:^(WKNavigationActionPolicy policy) {
        if ([url.scheme isEqualToString:@"neo"]) {
            self.callbackDecisions++;
            if (policy == WKNavigationActionPolicyCancel) self.blockedCallbacks++;
        }
        if ([url.absoluteString isEqualToString:@"https://callback.invalid/ordinary"]) {
            if (policy == WKNavigationActionPolicyAllow) self.allowedHTTPS++;
            decision(WKNavigationActionPolicyCancel);
        } else {
            decision(policy);
        }
    }];
}
@end

// 独立的拒绝策略测试仅构造委托输入，不请求外站，也不构造可执行的第三方页面。
@interface FixtureOrigin : NSObject
@property(nonatomic, copy) NSString *protocol;
@property(nonatomic, copy) NSString *host;
@property(nonatomic) NSInteger port;
@end
@implementation FixtureOrigin
@end
@interface FixtureFrame : NSObject
@property(nonatomic, getter=isMainFrame) BOOL mainFrame;
@property(nonatomic, strong) FixtureOrigin *securityOrigin;
@end
@implementation FixtureFrame
@end
@interface FixtureAction : NSObject
@property(nonatomic, strong) NSURLRequest *request;
@property(nonatomic, strong) FixtureFrame *sourceFrame;
@end
@implementation FixtureAction
@end

static void verifyDifferentOrigin(WKWebView *view, id<WKNavigationDelegate> bridge) {
    FixtureOrigin *origin = [FixtureOrigin new];
    origin.protocol = @"https"; origin.host = @"unrelated.invalid"; origin.port = 443;
    FixtureFrame *frame = [FixtureFrame new];
    frame.mainFrame = NO; frame.securityOrigin = origin;
    FixtureAction *action = [FixtureAction new];
    action.sourceFrame = frame;
    action.request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"neo://offline-policy-check"]];
    NSUInteger before = recipients.count;
    __block BOOL cancelled = NO;
    [bridge webView:view decidePolicyForNavigationAction:(id)action decisionHandler:^(WKNavigationActionPolicy policy) {
        cancelled = policy == WKNavigationActionPolicyCancel;
    }];
    check(cancelled && recipients.count == before, @"不同 HTTPS 来源的子帧策略输入被取消且无投递");
}

static void navigate(WKWebView *view, NSString *destination) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:destination options:NSJSONWritingFragmentsAllowed error:nil];
    NSString *literal = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    NSString *js = [NSString stringWithFormat:@"location.assign(%@)", literal];
    [view evaluateJavaScript:js completionHandler:nil];
}

static void *verifyView(NSWindow *window, int identifier, int owner) {
    void *handle = BD2WebCreate(identifier, receiveEvent, 0, 0, 0, NULL);
    check(handle != NULL, @"生产入口创建临时 WKWebView");
    WKWebView *view = (WKWebView *)window.contentView.subviews.lastObject;
    check([view isKindOfClass:WKWebView.class] && view.window == window && !view.configuration.websiteDataStore.isPersistent,
          @"非持久 WebKit 视图已挂到测试窗口");
    if (owner) BD2WebSetCallbackOwner(handle, owner);
    PolicyObservation *observer = [PolicyObservation new];
    observer.bridge = view.navigationDelegate;
    view.navigationDelegate = observer;
    NSUInteger loadsBefore = finishedLoads;
    [view loadHTMLString:@"<!doctype html><meta charset=utf-8><title>离线回归</title><p>本地合成页面</p>"
                baseURL:[NSURL URLWithString:@"https://callback.invalid/"]];
    check(waitUntil(^BOOL { return finishedLoads > loadsBefore; }, 12), @"本地合成页面已在真实 WebKit 中完成加载");
    NSUInteger before = recipients.count;
    navigate(view, callbackURL);
    check(waitUntil(^BOOL { return observer.callbackDecisions > 0; }, 8), @"真实导航调用生产策略委托");
    waitUntil(^BOOL { return NO; }, .20);
    check(observer.callbackDecisions == 1 && observer.blockedCallbacks == 1,
          @"自定义方案在交给系统前被取消一次");
    if (owner) {
        check(recipients.count == before+1 && recipients.lastObject.intValue == owner && payloadUnchanged,
              identifier == owner ? @"注册窗口收到一次原样回调" : @"独立子视图收到的回调仅投递到指定父 owner");
        verifyDifferentOrigin(view, observer.bridge);
    } else {
        check(recipients.count == before, @"未注册窗口无回调投递");
    }
    navigate(view, @"https://callback.invalid/ordinary");
    check(waitUntil(^BOOL { return observer.allowedHTTPS == 1; }, 8), @"普通 HTTPS 导航由生产委托允许");
    check(window.attachedSheet == nil && NSApp.modalWindow == nil, @"测试窗口无应用选择或其他模态提示");
    view.navigationDelegate = observer.bridge;
    return handle;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        check(sandbox_check(getpid(), "network-outbound", 0) == 1 &&
              sandbox_check(getpid(), "network-inbound", 0) == 1 &&
              sandbox_check(getpid(), "network-bind", 0) == 1, @"当前测试进程的系统网络策略禁止收发和监听");
        check(argc == 2, @"已指定发布应用的 Info.plist");
        NSURL *plistURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:plistURL error:nil];
        check([info[@"CFBundleIdentifier"] isKindOfClass:NSString.class], @"已读取发布应用的标识");
        BOOL globalScheme = NO;
        for (NSDictionary *type in info[@"CFBundleURLTypes"]) {
            for (NSString *scheme in type[@"CFBundleURLSchemes"]) {
                if ([scheme.lowercaseString isEqualToString:@"neo"]) globalScheme = YES;
            }
        }
        check(!globalScheme, @"发布应用未声明全局登录回调方案");
        CallbackTestApplication *app = [CallbackTestApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyProhibited];
        [app finishLaunching];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(30, 30, 360, 180)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.title = @"原生 WebKit 离线测试";
        window.releasedWhenClosed = NO;
        app.hostWindow = window;
        recipients = [NSMutableArray new];
        payloadUnchanged = YES;
        void *parent = verifyView(window, 101, 101);
        scriptResults = [NSMutableSet new];
        WebView_executeJavaScript(parent, "'a,b'", "text");
        WebView_executeJavaScript(parent, "42", "number");
        WebView_executeJavaScript(parent, "({items:[1,2]})", "json");
        WebView_executeJavaScript(parent, "void 0", "empty");
        NSSet *expected = [NSSet setWithArray:@[@"text,a,b", @"number,42", @"json,{\"items\":[1,2]}", @"empty,"]];
        check(waitUntil(^BOOL { return [scriptResults isEqualToSet:expected]; }, 8),
              @"JavaScript 字符串、数字、JSON 和空结果携带各自的调用标识");
        void *unregistered = verifyView(window, 202, 0);
        WebView_destroy(unregistered);
        // Unity 在创建子视图时显式传入父 owner。父、子两个原生视图在投递期间均存活。
        void *child = verifyView(window, 303, 101);
        check(recipients.count == 2, @"三组真实导航的回调总数正确");
        WebView_destroy(child);
        WebView_destroy(parent);
        [window close];
    }
    return 0;
}
