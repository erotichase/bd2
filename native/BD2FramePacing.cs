using System;
using System.Runtime.InteropServices;
using System.Threading;
using UnityEngine;
using UnityEngine.Rendering;

public static class BD2FramePacing {
    private enum WindowVisibility { Hidden, Inactive, Foreground }
    // 与 NSProcessInfoThermalState 的整数值对应。
    private enum ThermalState { Nominal, Fair, Serious, Critical }
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void PresentationChanged(int visibility, int refreshRate, int lowPower, int thermal);
    [DllImport("BD2Platform")] private static extern void BD2WatchPresentation(PresentationChanged callback);
    [DllImport("BD2Platform")] private static extern void BD2StopWatchingPresentation();

    private static readonly PresentationChanged callback = OnPresentationChanged;
    private static SynchronizationContext unityContext;
    private static int unityThread;
    private static bool watching, stopping, title;
    private static bool powerSaving;
    private static WindowVisibility visibility = WindowVisibility.Foreground;
    private static ThermalState thermal;
    private static int refresh = 60, requested = -1, requestedSync = 1;

    private static void Start() {
        if (watching || stopping) return;
        watching = true;
        unityThread = Thread.CurrentThread.ManagedThreadId;
        unityContext = SynchronizationContext.Current;
        Application.quitting += Stop;
        BD2WatchPresentation(callback);
    }

    private static void Stop() {
        stopping = true;
        BD2StopWatchingPresentation();
        Application.quitting -= Stop;
    }

    private static void OnPresentationChanged(int state, int hz, int lowPower, int pressure) {
        if (Thread.CurrentThread.ManagedThreadId != unityThread) {
            unityContext?.Post(_ => SetPresentation(state, hz, lowPower, pressure), null);
            return;
        }
        SetPresentation(state, hz, lowPower, pressure);
    }

    private static void SetPresentation(int state, int hz, int lowPower, int pressure) {
        visibility = (WindowVisibility)state;
        refresh = hz > 0 ? hz : 60;
        powerSaving = lowPower != 0;
        thermal = (ThermalState)pressure;
        Apply();
    }

    public static void SetTargetFrameRate(int rate) {
        requested = rate;
        Start();
        Apply();
    }

    public static void SetVSyncCount(int count) {
        requestedSync = count;
        Start();
        Apply();
    }

    public static void SetTitle(bool active) {
        title = active;
        Start();
        Apply();
    }

    // 原版设置菜单用这两个值判断用户是否换档。后台临时降帧时仍须记录换档。
    public static int GetRequestedFrameRate() => requested;
    public static int GetRequestedVSync() => requestedSync;

    private static void Apply() {
        if (stopping) return;
        int updates = Math.Min(requested > 0 ? requested : 60, refresh);
        // 标题和后台保留游戏原有的定时器及 FixedUpdate，单独控制 Metal 提交次数。
        bool constrained = powerSaving || thermal >= ThermalState.Serious;
        if (title || visibility != WindowVisibility.Foreground || constrained) updates = Math.Min(updates, 60);
        int render = updates;
        if (title || constrained) render = Math.Min(render, 30);
        if (visibility == WindowVisibility.Inactive || thermal >= ThermalState.Critical) render = Math.Min(render, 15);
        if (visibility == WindowVisibility.Hidden) render = Math.Min(render, 5);
        int interval = (updates + render - 1) / render;
        // 120 Hz 屏上的 60 帧用隔次垂直同步。100 Hz 上的 60 帧则由 Unity 的时钟控制。
        int divisor = refresh / updates;
        int vSync = requestedSync > 0 && divisor <= 4 && refresh % updates == 0 ? divisor : 0;
        if (QualitySettings.vSyncCount != vSync) QualitySettings.vSyncCount = vSync;
        if (Application.targetFrameRate != updates) Application.targetFrameRate = updates;
        if (OnDemandRendering.renderFrameInterval != interval) OnDemandRendering.renderFrameInterval = interval;
    }
}
