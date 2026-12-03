#import "BD2Window.h"
#import <WebKit/WebKit.h>

typedef void (*NavigationEvent)(int, const char *, const char *);

@interface BD2Browser : NSObject <WKNavigationDelegate, WKUIDelegate>
@property(nonatomic) WKWebView *view;
@property(nonatomic) int identifier;
@property(nonatomic) int callbackOwner;
@property(nonatomic) NavigationEvent callback;
- (void)emit:(const char *)method value:(NSString *)value;
@end

@implementation BD2Browser
- (void)emit:(const char *)method value:(NSString *)value {
    if (self.callback) self.callback(self.identifier, method, value.UTF8String ?: "");
}
// 回调只交还注册了该方案的 SDK 窗口。系统无需声明全局 URL 处理器。
- (BOOL)routeCallback:(WKNavigationAction *)action {
    NSURL *url = action.request.URL;
    if (![url.scheme.lowercaseString isEqualToString:@"neo"]) return NO;
    WKSecurityOrigin *origin = action.sourceFrame.securityOrigin;
    NSURL *top = self.view.URL;
    BOOL https = [origin.protocol.lowercaseString isEqualToString:@"https"];
    BOOL sameOriginFrame = [top.scheme.lowercaseString isEqualToString:@"https"] && [origin.host.lowercaseString isEqualToString:top.host.lowercaseString] &&
        (origin.port ?: 443) == (top.port ? top.port.integerValue : 443);
    if (self.callbackOwner && self.callback && https && (action.sourceFrame.mainFrame || sameOriginFrame)) {
        self.callback(self.callbackOwner, "HandleUrlChanged", url.absoluteString.UTF8String);
    }
    return YES;
}
- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action
 decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    decide([self routeCallback:action] ? WKNavigationActionPolicyCancel : WKNavigationActionPolicyAllow);
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if ([key isEqualToString:@"URL"]) [self emit:"HandleUrlChanged" value:self.view.URL.absoluteString];
    else if ([key isEqualToString:@"title"]) [self emit:"HandleTitleChanged" value:self.view.title];
    else [super observeValueForKeyPath:key ofObject:object change:change context:context];
}
- (void)webView:(WKWebView *)view didStartProvisionalNavigation:(WKNavigation *)navigation {
    [self emit:"HandleLoadStarted" value:@""];
}
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    [self emit:"HandleLoadFinished" value:@""];
}
- (void)webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code == NSURLErrorCancelled && [error.domain isEqualToString:NSURLErrorDomain]) return;
    NSString *url = error.userInfo[NSURLErrorFailingURLStringErrorKey] ?: view.URL.absoluteString ?: @"";
    [self emit:"HandleLoadFailed" value:[NSString stringWithFormat:@"%ld,%@", (long)error.code, url]];
}
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self webView:view didFailNavigation:navigation withError:error];
}
- (WKWebView *)webView:(WKWebView *)view createWebViewWithConfiguration:(WKWebViewConfiguration *)config
   forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features {
    if ([self routeCallback:action]) return nil;
    if (action.request.URL) [self emit:"Popup" value:action.request.URL.absoluteString];
    return nil;
}
- (void)webViewDidClose:(WKWebView *)view { [self emit:"HandleCloseRequested" value:@""]; }
- (void)dealloc {
    [_view removeObserver:self forKeyPath:@"URL"];
    [_view removeObserver:self forKeyPath:@"title"];
    [_view stopLoading];
    [_view removeFromSuperview];
}
@end

static BD2Browser *browser(void *handle) { return (__bridge BD2Browser *)handle; }
static NSString *string(const char *value) { return value ? [NSString stringWithUTF8String:value] : nil; }

void *BD2WebCreate(int identifier, NavigationEvent callback, int persistent, int autoplay, int mobile, const char *applicationAgent) {
    NSView *host = BD2GameWindow().contentView;
    if (!host) return NULL;
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = persistent ? WKWebsiteDataStore.defaultDataStore : WKWebsiteDataStore.nonPersistentDataStore;
    config.mediaTypesRequiringUserActionForPlayback = autoplay ? WKAudiovisualMediaTypeNone : WKAudiovisualMediaTypeAll;
    config.defaultWebpagePreferences.preferredContentMode = mobile ? WKContentModeMobile : WKContentModeDesktop;
    BD2Browser *b = [BD2Browser new];
    b.identifier = identifier;
    b.callback = callback;
    b.view = [[WKWebView alloc] initWithFrame:NSZeroRect configuration:config];
    if (applicationAgent) b.view.customUserAgent = string(applicationAgent);
    b.view.navigationDelegate = b;
    b.view.UIDelegate = b;
    [b.view addObserver:b forKeyPath:@"URL" options:0 context:NULL];
    [b.view addObserver:b forKeyPath:@"title" options:0 context:NULL];
    [host addSubview:b.view positioned:NSWindowAbove relativeTo:nil];
    return (__bridge_retained void *)b;
}
void BD2WebSetRect(void *h, float x, float y, float w, float height) {
    NSView *view = browser(h).view, *parent = view.superview;
    NSRect r = parent.bounds;
    CGFloat bottom = parent.isFlipped ? y : 1 - y - height;
    view.frame = NSMakeRect(r.origin.x + x*r.size.width, r.origin.y + bottom*r.size.height,
                            w*r.size.width, height*r.size.height);
}
void BD2WebVisibility(void *h, int visible) { browser(h).view.hidden = !visible; }
void BD2WebSetCallbackOwner(void *h, int owner) { browser(h).callbackOwner = owner; }
void BD2WebZoom(void *h, int enabled) { browser(h).view.allowsMagnification = enabled; }
void BD2WebFront(void *h) {
    NSView *view = browser(h).view;
    [view.superview addSubview:view positioned:NSWindowAbove relativeTo:nil];
}
void BD2WebClearData(void) {
    [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:WKWebsiteDataStore.allWebsiteDataTypes
         modifiedSince:NSDate.distantPast completionHandler:^{}];
}
void WebView_destroy(void *h) { if (h) CFBridgingRelease(h); }
void WebView_loadUrlWithHeaders(void *h, const char *url, const char *headers) {
    BD2Browser *b = browser(h);
    NSURL *address = [NSURL URLWithString:string(url)];
    if (!address) { [b emit:"HandleLoadFailed" value:@"-1000,"]; return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:address];
    for (NSString *line in [string(headers) componentsSeparatedByString:@"\n"]) {
        NSRange separator = [line rangeOfString:@": "];
        if (separator.location != NSNotFound)
            [request setValue:[line substringFromIndex:NSMaxRange(separator)] forHTTPHeaderField:[line substringToIndex:separator.location]];
    }
    [b.view loadRequest:request];
}
void WebView_loadUrl(void *h, const char *url) { WebView_loadUrlWithHeaders(h, url, NULL); }
void WebView_loadHtml(void *h, const char *html) { [browser(h).view loadHTMLString:string(html) baseURL:nil]; }
void WebView_executeJavaScript(void *h, const char *script, const char *resultID) {
    __weak BD2Browser *b = browser(h);
    NSString *identifier = string(resultID);
    [b.view evaluateJavaScript:string(script) completionHandler:^(id value, NSError *error) {
        if (!identifier.length) return;
        NSString *result;
        if ([value isKindOfClass:NSString.class]) {
            result = value;
        } else if (value && [NSJSONSerialization isValidJSONObject:value]) {
            NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
            result = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        } else {
            result = [value description];
        }
        [b emit:"HandleJavaScriptResult" value:[NSString stringWithFormat:@"%@,%@", identifier, result ?: @""]];
    }];
}
void WebView_canGoBack(void *h) { [browser(h) emit:"HandleCanGoBackResult" value:browser(h).view.canGoBack ? @"true" : @"false"]; }
void WebView_canGoForward(void *h) { [browser(h) emit:"HandleCanGoForwardResult" value:browser(h).view.canGoForward ? @"true" : @"false"]; }
void WebView_goBack(void *h) { [browser(h).view goBack]; }
void WebView_goForward(void *h) { [browser(h).view goForward]; }
void WebView_reload(void *h) { [browser(h).view reload]; }
void WebView_stopLoad(void *h) { [browser(h).view stopLoading]; }
void WebView_setFocused(void *h, int focused) {
    WKWebView *view = browser(h).view;
    [view.window makeFirstResponder:focused ? view : view.superview];
}
void WebView_zoomIn(void *h) { browser(h).view.pageZoom *= 1.1; }
void WebView_zoomOut(void *h) { browser(h).view.pageZoom /= 1.1; }
