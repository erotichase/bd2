// 从游戏包内运行，WebKit、系统 Cookie 和偏好使用与 UnityPlayer 相同的应用标识。
#import <AppKit/AppKit.h>
#import <Security/Security.h>
#import <WebKit/WebKit.h>
#include <functional>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

static int fail(NSString *message) {
    printf("BD2ERROR\t%s\n", message.UTF8String);
    return 1;
}

static BOOL otherGameIsRunning(NSString *domain) {
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:domain])
        if (!app.terminated && app.processIdentifier != getpid()) return YES;
    return NO;
}

// Firebase C++ 13.2 的桌面 Auth 按配置中的首个 Android 包名、项目、进程名和默认应用保存会话。
// 与 SDK 的 CreateAppIdentifierFromOptions 和 UserSecureDarwinInternal 对齐，只定位一个条目。
static NSString *firebaseService(NSBundle *bundle, NSString *executable) {
    NSURL *config = [bundle.resourceURL URLByAppendingPathComponent:@"Data/StreamingAssets/google-services-desktop.json"];
    NSData *data = [NSData dataWithContentsOfURL:config];
    id doc = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![doc isKindOfClass:NSDictionary.class] || ![doc[@"project_info"] isKindOfClass:NSDictionary.class] ||
        ![doc[@"client"] isKindOfClass:NSArray.class]) return nil;
    NSString *project = doc[@"project_info"][@"project_id"];
    if (![project isKindOfClass:NSString.class] || !project.length) return nil;
    for (id client in doc[@"client"]) {
        if (![client isKindOfClass:NSDictionary.class]) continue;
        id info = client[@"client_info"];
        if (![info isKindOfClass:NSDictionary.class] || ![info[@"android_client_info"] isKindOfClass:NSDictionary.class]) continue;
        NSString *package = info[@"android_client_info"][@"package_name"];
        if (![package isKindOfClass:NSString.class] || !package.length) continue;
        size_t hash = std::hash<std::string>{}(executable.UTF8String);
        NSString *encoded = [[NSData dataWithBytes:&hash length:sizeof(hash)] base64EncodedStringWithOptions:0];
        NSString *processID = [encoded stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"="]];
        return [NSString stringWithFormat:@"%@.%@.%@.firebase.auth", package, project, processID];
    }
    return nil;
}

static BOOL clearPreferences(NSString *domain) {
    // 保留决定资源版本、画质、语音包以及文件位置的记录，避免游戏把现有下载视为过期。
    NSSet *resources = [NSSet setWithArray:@[@"BuildPlayerVersion", @"StandalonePatchDataPath", @"game_data_version",
        @"bundle_version", @"bundle_catalog_version", @"Resolution", @"SoundQuality", @"LanguageSound"]];
    CFStringRef app = (__bridge CFStringRef)domain;
    for (NSString *scope in @[(__bridge NSString *)kCFPreferencesAnyHost, (__bridge NSString *)kCFPreferencesCurrentHost]) {
        CFStringRef host = (__bridge CFStringRef)scope;
        if (!CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, host)) return NO;
        NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList(app, kCFPreferencesCurrentUser, host));
        NSMutableArray *remove = [NSMutableArray array];
        for (NSString *key in keys) if (![resources containsObject:key]) [remove addObject:key];
        if (remove.count) {
            CFPreferencesSetMultiple(NULL, (__bridge CFArrayRef)remove, app, kCFPreferencesCurrentUser, host);
            if (!CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, host)) return NO;
        }
    }
    return YES;
}

static BOOL clearSDKCache(NSString *domain) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *support = [files URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *game = [support URLByAppendingPathComponent:domain isDirectory:YES];
    struct stat entry;
    if (lstat(game.fileSystemRepresentation, &entry) != 0) return errno == ENOENT;
    if (!S_ISDIR(entry.st_mode)) return NO;
    NSURL *sdk = [game URLByAppendingPathComponent:@"Neo"];
    if (lstat(sdk.fileSystemRepresentation, &entry) != 0) return errno == ENOENT;
    // removeItem 删除末级符号链接本身。游戏资源目录与 Neo 同级。
    return [files removeItemAtURL:sdk error:NULL];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *domain = bundle.bundleIdentifier;
        NSString *executable = [bundle objectForInfoDictionaryKey:@"CFBundleExecutable"];
        if (argc != 2 || strcmp(argv[1], "--reset-login") || !domain.length || ![executable isEqual:@"UnityPlayer"])
            return fail(@"请从游戏启动器使用「重置缓存」。");
        if (otherGameIsRunning(domain)) return fail(@"请先退出所有正在运行的游戏，再重置缓存。");
        NSString *service = firebaseService(bundle, executable);
        if (!service) return fail(@"无法识别游戏的登录配置，请检查游戏安装。");
        OSStatus status = SecItemDelete((__bridge CFDictionaryRef)@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService:service, (__bridge id)kSecAttrAccount:@"__FIRAPP_DEFAULT"});
        if (status != errSecSuccess && status != errSecItemNotFound)
            return fail([NSString stringWithFormat:@"未能清除游戏的钥匙串登录记录（系统错误 %d）。请重试。", (int)status]);

        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        __block BOOL cleared = NO;
        [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:WKWebsiteDataStore.allWebsiteDataTypes
            modifiedSince:NSDate.distantPast completionHandler:^{ cleared = YES; }];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:45];
        while (!cleared && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        if (!cleared) return fail(@"等待游戏内网页清理超时，请重试。");
        [NSHTTPCookieStorage.sharedHTTPCookieStorage removeCookiesSinceDate:NSDate.distantPast];
        if (otherGameIsRunning(domain)) return fail(@"游戏已打开，请退出游戏后再次重置缓存。");
        if (!clearSDKCache(domain)) return fail(@"未能清除游戏登录服务的本地缓存，请重试。");
        if (!clearPreferences(domain)) return fail(@"未能保存重置后的游戏设置，请重试。");
        return 0;
    }
}
