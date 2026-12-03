#import <Foundation/Foundation.h>
#import <Security/Security.h>

// 独立核对 Firebase 13.2 桌面版对测试项目、UnityPlayer 进程和默认应用的完整定位条件。
OSStatus BD2FixtureDelete(CFDictionaryRef input) {
    NSDictionary *expected = @{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService:@"fixture.game.fixture-project.sprdE77QWx4.firebase.auth",
        (__bridge id)kSecAttrAccount:@"__FIRAPP_DEFAULT"};
    if (![expected isEqual:(__bridge NSDictionary *)input]) return errSecParam;
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    if (env[@"BD2_RESET_TEST_DENY"]) return errSecAuthFailed;
    NSString *path = [env[@"BD2_RESET_TEST_DIR"] stringByAppendingPathComponent:@"test-login"];
    if (![NSFileManager.defaultManager fileExistsAtPath:path]) return errSecItemNotFound;
    return [NSFileManager.defaultManager removeItemAtPath:path error:nil] ? errSecSuccess : errSecIO;
}
