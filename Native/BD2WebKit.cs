using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using UnityEngine;
using Vuplex.WebView;
using Vuplex.WebView.Internal;

// 游戏保留自己的 Canvas、对话框、按钮和导航回调，网页由同一窗口内的 WKWebView 绘制。
public sealed class BD2WebKitView : BaseWebView, IWebView, IWithNative2DMode, IWithPopups {
    private const string Library = "BD2WebKit";
    private delegate void NavigationEvent(int id, string method, string value);
    private static readonly NavigationEvent notify = Receive;
    private static readonly Dictionary<int, BD2WebKitView> views = new Dictionary<int, BD2WebKitView>();
    private static SynchronizationContext main;
    private int id;
    private int callbackOwner;
    private PopupMode popupMode;

    [DllImport(Library)] private static extern IntPtr BD2WebCreate(int id, NavigationEvent callback, int persistent, int autoplay, int mobile, string applicationAgent);
    [DllImport(Library)] private static extern void BD2WebSetRect(IntPtr view, float x, float y, float width, float height);
    [DllImport(Library)] private static extern void BD2WebVisibility(IntPtr view, int visible);
    [DllImport(Library)] private static extern void BD2WebFront(IntPtr view);
    [DllImport(Library)] private static extern void BD2WebZoom(IntPtr view, int enabled);
    [DllImport(Library)] private static extern void BD2WebSetCallbackOwner(IntPtr view, int owner);

    public static void BindRegisteredSchemes(IWebView view, HashSet<string> schemes) {
        if (view is BD2WebKitView native && schemes.Contains("neo")) native.SetCallbackOwner(native.id);
    }
    private void SetCallbackOwner(int owner) {
        callbackOwner = owner;
        BD2WebSetCallbackOwner(_nativeWebViewPtr, owner);
    }
    public static string RedactCallbackLog(string message) {
        int start = message?.IndexOf("neo:", StringComparison.OrdinalIgnoreCase) ?? -1;
        return start < 0 ? message : message.Substring(0, start) + "neo:[登录回调参数已省略]";
    }

    public WebPluginType PluginType => WebPluginType.MacWebKit;
    public bool Native2DModeEnabled => _native2DModeEnabled;
    public Rect Rect => _rect;
    public bool Visible => _visible;
    public event EventHandler<PopupRequestedEventArgs> PopupRequested;

    public async Task InitInNative2DMode(Rect rect) {
        main = SynchronizationContext.Current ?? throw new InvalidOperationException("WebKit 需要 Unity 主线程。");
        await _initInNative2DModeBase(rect);
        id = GetInstanceID();
        _nativeWebViewPtr = BD2WebCreate(id, notify, BD2BrowserPlugin.Persistent ? 1 : 0,
                                        BD2BrowserPlugin.Autoplay ? 1 : 0, BD2BrowserPlugin.Mobile ? 1 : 0,
                                        BD2BrowserPlugin.ApplicationAgent);
        if (_nativeWebViewPtr == IntPtr.Zero) throw new InvalidOperationException("无法找到游戏的 macOS 窗口。");
        views.Add(id, this);
        SetRect(rect);
    }

    public Task Init(int width, int height) {
        return InitInNative2DMode(new Rect(0, 0, width, height));
    }

    public void SetRect(Rect rect) {
        _rect = rect;
        BD2WebSetRect(_nativeWebViewPtr, rect.x / Screen.width, rect.y / Screen.height,
                      rect.width / Screen.width, rect.height / Screen.height);
    }
    public void SetVisible(bool visible) {
        _visible = visible;
        BD2WebVisibility(_nativeWebViewPtr, visible ? 1 : 0);
    }
    public void BringToFront() => BD2WebFront(_nativeWebViewPtr);
    public void SetNativeZoomEnabled(bool enabled) => BD2WebZoom(_nativeWebViewPtr, enabled ? 1 : 0);
    public void SetPopupMode(PopupMode mode) => popupMode = mode;
    public override void Dispose() {
        views.Remove(id);
        base.Dispose();
    }

    private static void Receive(int id, string method, string value) {
        // WebKit 在 AppKit 事件循环中回调。图形对象的访问留在 Unity 的下一帧。
        main.Post(_ => {
            if (!views.TryGetValue(id, out var view) || !view || view.IsDisposed) return;
            if (method == "Popup") view.OpenPopup(value);
            else view.SendMessage(method, value, SendMessageOptions.RequireReceiver);
        }, null);
    }
    private async void OpenPopup(string url) {
        if (popupMode == PopupMode.LoadInOriginalWebView) { LoadUrl(url); return; }
        BD2WebKitView child = null;
        if (popupMode == PopupMode.LoadInNewWebView && PopupRequested != null) {
            child = new GameObject().AddComponent<BD2WebKitView>();
            await child.InitInNative2DMode(Rect);
            child.SetCallbackOwner(callbackOwner);
        }
        PopupRequested?.Invoke(this, new PopupRequestedEventArgs(url, child));
        if (child) child.LoadUrl(url);
    }
}

public sealed class BD2BrowserPlugin : IWebPlugin {
    internal static bool Persistent = true;
    internal static bool Autoplay;
    internal static bool Mobile;
    internal static string ApplicationAgent;
    public static void Register() => WebPluginFactory.RegisterMacWebKitPlugin(new BD2BrowserPlugin());
    public WebPluginType Type => WebPluginType.MacWebKit;
    public IWebView CreateWebView() => new GameObject().AddComponent<BD2WebKitView>();
    public void CreateMaterial(Action<Material> callback) => callback(VXUtils.CreateDefaultMaterial());
    public ICookieManager CookieManager => throw new NotSupportedException("当前构建的原生网页使用 WebKit 管理 Cookie。");
    [DllImport("BD2WebKit")] private static extern void BD2WebClearData();
    public void ClearAllData() => BD2WebClearData();
    public void SetAutoplayEnabled(bool enabled) => Autoplay = enabled;
    public void SetStorageEnabled(bool enabled) => Persistent = enabled;
    public void SetUserAgent(bool mobile) { Mobile = mobile; ApplicationAgent = null; }
    // Windows 游戏会传入写死的 Chrome 标识。桌面门户使用 WebKit 自己的系统标识。
    public void SetUserAgent(string userAgent) {
        Mobile = false;
        ApplicationAgent = userAgent != null && userAgent.StartsWith("user-agent:Mozilla/5.0 (Windows NT ", StringComparison.Ordinal)
            ? null : userAgent;
    }
    public void EnableRemoteDebugging() => throw new NotSupportedException("发行版网页未启用远程调试。");
    public void SetCameraAndMicrophoneEnabled(bool enabled) {
        if (enabled) throw new NotSupportedException("标题窗口未配置相机或麦克风。");
    }
    public void SetIgnoreCertificateErrors(bool ignore) {
        if (ignore) throw new NotSupportedException("网页使用系统证书校验。");
    }
}
