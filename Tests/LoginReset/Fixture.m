#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>

static void check(BOOL value, NSString *message) {
    if (!value) { fprintf(stderr, "验证失败：%s\n", message.UTF8String); exit(1); }
}

static void waitFor(BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:15];
    while (!ready() && end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
    check(ready(), @"WebKit 操作应完成");
}

@interface LocalPage : NSObject <WKNavigationDelegate>
@property BOOL ready;
@end
@implementation LocalPage
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation { self.ready = YES; }
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        [NSApp finishLaunching];
        BOOL seed = argc == 2 && !strcmp(argv[1], "seed");
        BOOL before = argc == 2 && !strcmp(argv[1], "before");
        NSString *domain = NSBundle.mainBundle.bundleIdentifier;
        NSString *work = NSProcessInfo.processInfo.environment[@"BD2_RESET_TEST_DIR"];
        NSString *prefix = @"local.bd2.login-check.";
        check([domain hasPrefix:prefix] && [[NSUUID alloc] initWithUUIDString:[domain substringFromIndex:prefix.length]] &&
              work.isAbsolutePath, @"需要独立的测试应用标识");
        NSFileManager *files = NSFileManager.defaultManager;
        NSURL *library = [files URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
        NSArray *keep = @[[@"Caches" stringByAppendingPathComponent:[domain stringByAppendingPathComponent:@"hash/version/__data"]],
                          [@"Application Support" stringByAppendingPathComponent:[domain stringByAppendingPathComponent:@"SoundData/voice"]],
                          [@"Application Support" stringByAppendingPathComponent:[domain stringByAppendingPathComponent:@"com.unity.addressables/catalog_alpha.json"]],
                          [@"Application Support" stringByAppendingPathComponent:[domain stringByAppendingPathComponent:@"Data/fixture-bundle"]]];
        NSString *sdk = [@"Application Support" stringByAppendingPathComponent:[domain stringByAppendingPathComponent:@"Neo/Http/metadata.json"]];
        NSData *marker = [@"样本" dataUsingEncoding:NSUTF8StringEncoding];
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        if (seed) {
            for (NSString *path in [keep arrayByAddingObject:sdk]) {
                NSURL *file = [library URLByAppendingPathComponent:path];
                check([files createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil] &&
                      [marker writeToURL:file atomically:YES], @"建立资源与登录夹具");
            }
            [prefs setBool:YES forKey:@"StandaloneAutoLogin"];
            [prefs setBool:YES forKey:@"FirstActivateGame"];
            [prefs setObject:@"synthetic" forKey:@"fixture_session"];
            [prefs setObject:@"SD/20261202213817" forKey:@"bundle_catalog_version"];
            [prefs setObject:@"local-version" forKey:@"game_data_version"];
            check([prefs synchronize], @"保存游戏偏好");
            check([marker writeToFile:[work stringByAppendingPathComponent:@"test-login"] atomically:YES], @"建立登录凭据替身");
        } else if (!before) {
            for (NSString *path in keep)
                check([marker isEqual:[NSData dataWithContentsOfURL:[library URLByAppendingPathComponent:path]]], @"游戏资源及更新包必须保留");
            check(![files fileExistsAtPath:[library URLByAppendingPathComponent:sdk].path], @"SDK 会话必须清除");
            check(![prefs objectForKey:@"StandaloneAutoLogin"] && ![prefs objectForKey:@"FirstActivateGame"] &&
                  ![prefs objectForKey:@"fixture_session"], @"自动登录和首次启动偏好必须清除");
            check([[prefs stringForKey:@"bundle_catalog_version"] isEqual:@"SD/20261202213817"] &&
                  [[prefs stringForKey:@"game_data_version"] isEqual:@"local-version"], @"资源版本必须保留");
            check(![files fileExistsAtPath:[work stringByAppendingPathComponent:@"test-login"]], @"只删除游戏的登录凭据");
        }
        LocalPage *page = [LocalPage new];
        WKWebView *web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 240, 180)];
        web.navigationDelegate = page;
        NSString *port = [NSString stringWithContentsOfFile:[work stringByAppendingPathComponent:@"port"]
                                                   encoding:NSUTF8StringEncoding error:nil];
        NSURL *origin = [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%@/%s", port, argv[1]]];
        [web loadRequest:[NSURLRequest requestWithURL:origin]];
        waitFor(^BOOL { return page.ready; });
        __block NSString *stored;
        [web evaluateJavaScript:seed ? @"localStorage.setItem('login','fixture'); localStorage.getItem('login')" :
                                      @"localStorage.getItem('login') || ''"
               completionHandler:^(id value, NSError *error) {
            check(!error && [value isKindOfClass:NSString.class], @"应能访问本地测试网页存储");
            stored = value;
        }];
        waitFor(^BOOL { return stored != nil; });
        check([stored isEqualToString:(seed || before ? @"fixture" : @"")], @"网页存储重置结果错误");
        WKHTTPCookieStore *jar = web.configuration.websiteDataStore.httpCookieStore;
        __block BOOL done = NO;
        [jar getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
            BOOL found = NO;
            for (NSHTTPCookie *item in cookies) if ([item.name isEqual:@"bd2-test"]) found = YES;
            check(found == (seed || before), seed ? @"本地页面应能设置 Cookie" :
                  before ? @"重置前应能跨进程恢复网页 Cookie" : @"游戏内网页 Cookie 必须清除");
            done = YES;
        }];
        waitFor(^BOOL { return done; });
        puts(seed ? "已建立临时游戏资料" : before ? "已确认原会话跨进程存在" : "通过 重新登录、游戏 Cookie 和资源保留");
        [NSApp terminate:nil];
    }
    return 0;
}
