using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using UnityEngine;
using UnityEngine.Rendering;

// 只在临时测量副本中运行。真实标题内容保留，切换调度模式不会进入实际账号或游戏流程。
public static class GameRateChecks {
    [DllImport("/usr/lib/libSystem.B.dylib")]
    private static extern ulong mach_absolute_time();

    private static MethodInfo FindFrameRateSetting(Type manager) {
        foreach (var method in manager.GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static)) {
            if (method.Name != "SetFrameRate")
                continue;
            var args = method.GetParameters();
            if (method.ReturnType == typeof(void) && args.Length == 1 && args[0].ParameterType.IsEnum &&
                Enum.IsDefined(args[0].ParameterType, "FPS120"))
                return method;
        }
        throw new MissingMethodException("没有找到 AppManager.SetFrameRate(enum) 公共设置入口");
    }

    public static IEnumerator Run(string output, TitleFrameProbe probe) {
        string size = Environment.GetEnvironmentVariable("BD2_BENCH_RESOLUTION");
        var dimensions = string.IsNullOrEmpty(size) ? null : Array.ConvertAll(size.Split('x'), int.Parse);
        string monitor = Environment.GetEnvironmentVariable("BD2_BENCH_MONITOR");
        DisplayInfo? display = null;
        if (!string.IsNullOrEmpty(monitor)) {
            var screens = new List<DisplayInfo>();
            Screen.GetDisplayLayout(screens);
            int index = int.Parse(monitor) - 1;
            if (index < 0 || index >= screens.Count) {
                File.WriteAllText(Path.Combine(output, "rates-error"), "未找到指定的 Unity 显示器 " + monitor);
                yield break;
            }
            display = screens[index];
        }
        AsyncOperation moving = null;
        bool WindowReady() {
            if (display.HasValue && !display.Value.Equals(Screen.mainWindowDisplayInfo)) {
                var target = display.Value;
                if (moving == null || moving.isDone)
                    moving = Screen.MoveMainWindowTo(in target, Vector2Int.zero);
                return false;
            }
            if (dimensions == null || (Screen.width == dimensions[0] && Screen.height == dimensions[1])) return true;
            Screen.SetResolution(dimensions[0], dimensions[1], FullScreenMode.Windowed);
            return false;
        }
        // 标题加载和跨屏都可能改变渲染尺寸，每次预热前也重新核对。
        double deadline = Time.realtimeSinceStartupAsDouble + 5;
        while (!WindowReady()) {
            if (Time.realtimeSinceStartupAsDouble >= deadline) {
                File.WriteAllText(Path.Combine(output, "rates-error"),
                    $"无法准备测试窗口，当前为 {Screen.mainWindowDisplayInfo.name} {Screen.width}x{Screen.height}");
                yield break;
            }
            yield return new WaitForSecondsRealtime(0.1f);
        }
        var managerType = Type.GetType("AppManager, Assembly-CSharp", true);
        var manager = UnityEngine.Object.FindObjectOfType(managerType);
        var setting = FindFrameRateSetting(managerType);
        var pacing = Type.GetType("BD2FramePacing, BD2MacOS", true);
        var title = pacing.GetMethod("SetTitle", BindingFlags.Public | BindingFlags.Static);
        var getRate = pacing.GetMethod("GetRequestedFrameRate");
        Action<int> selectRate = fps => setting.Invoke(manager,
            new[] { Enum.Parse(setting.GetParameters()[0].ParameterType, "FPS" + fps) });
        var path = Path.Combine(output, "rates.tsv");
        File.WriteAllText(path, "测试段\t更新FPS\t渲染FPS\tP50ms\tP95ms\t目标更新\tvSync\t渲染间隔\t焦点帧\t总帧\t固定时间步\t最大时间步\tstart_ticks\tend_ticks\t渲染帧\t采样秒数\t重采次数\t宽\t高\t显示Hz\t场景\t控件签名\n");
        try {
            title.Invoke(null, new object[] { false });
            string menuScreen = Environment.GetEnvironmentVariable("BD2_BENCH_MENU_SCREEN");
            bool SameMenuScreen(string stage, string ui) {
                string screen = stage + "/" + ui;
                if (string.IsNullOrEmpty(menuScreen)) menuScreen = screen;
                return screen == menuScreen;
            }
            foreach (int fps in new[] { 30, 60, 120, 60 }) {
                while (!Application.isFocused) yield return null;
                selectRate(fps);
                // 与后面的同步对照一样观察 12 秒，让短时长帧在各档都有足够的采样时间。
                yield return Sample(probe, path, "公共设置" + fps, 12, WindowReady, acceptScreen: SameMenuScreen);
                if (getRate != null && (int)getRate.Invoke(null, null) != fps) {
                    File.WriteAllText(Path.Combine(output, "rates-error"), "采样结束时玩家帧率档位已改变：" + fps);
                    yield break;
                }
            }
            // 在标题暂时降帧时，将玩家的真实偏好由 120 切到 60，再离开标题调度。
            title.Invoke(null, new object[] { true });
            selectRate(120);
            selectRate(60);
            title.Invoke(null, new object[] { false });
            yield return Sample(probe, path, "标题内120改60后返回", 3, WindowReady);
            if (getRate != null && (int)getRate.Invoke(null, null) != 60) {
                File.WriteAllText(Path.Combine(output, "rates-error"), "标题限速期间切换的玩家偏好没有保留");
                yield break;
            }

            // 同一 PID、同一真实显示器依次测量。仅本测试副本短暂覆盖同步参数。
            foreach (int divisor in new[] { 0, 2, 0 }) {
                yield return Sample(probe, path, "60帧_vSync" + divisor, 12, WindowReady, divisor);
            }
            VerifySyntheticInputs(output, pacing, selectRate);
        }
        finally {
            title.Invoke(null, new object[] { true });
        }
        yield return Sample(probe, path, "恢复标题", 3, WindowReady);
        File.WriteAllText(Path.Combine(output, "rates-done"), "1");
    }

    private static void VerifySyntheticInputs(string output, Type pacing, Action<int> selectRate) {
        var presenter = pacing.GetMethod("SetPresentation", BindingFlags.NonPublic | BindingFlags.Static);
        var sync = pacing.GetMethod("SetVSyncCount");
        var getSync = pacing.GetMethod("GetRequestedVSync");
        if (presenter == null || getSync == null)
            return;
        var flags = BindingFlags.NonPublic | BindingFlags.Static;
        object[] before = {Convert.ToInt32(pacing.GetField("visibility", flags).GetValue(null)),Convert.ToInt32(pacing.GetField("refresh",flags).GetValue(null)),
            (bool)pacing.GetField("powerSaving",flags).GetValue(null) ? 1:0,Convert.ToInt32(pacing.GetField("thermal",flags).GetValue(null))};
        object oldSync = getSync.Invoke(null, null);
        var lines = new List<string> { "合成输入\t目标更新\tvSync\t渲染间隔\t符合预期" };
        Action<string, int, int, int, int, int> check = (name, low, thermal, rate, expected, interval) => {
            selectRate(rate);
            sync.Invoke(null, new object[] { 1 });
            presenter.Invoke(null, new object[] { 2, 100, low, thermal });
            int vsync = 100 % expected == 0 ? 100 / expected : 0;
            bool ok = Application.targetFrameRate == expected && QualitySettings.vSyncCount == vsync &&
                      OnDemandRendering.renderFrameInterval == interval;
            lines.Add(name + "\t" + Application.targetFrameRate + "\t" + QualitySettings.vSyncCount +
                      "\t" + OnDemandRendering.renderFrameInterval + "\t" + ok);
        };
        try {
            check("100Hz_玩家120", 0, 0, 120, 100, 1);
            check("100Hz_玩家60", 0, 0, 60, 60, 1);
            check("100Hz_低功耗", 1, 0, 120, 60, 2);
            check("100Hz_热压力2", 0, 2, 120, 60, 2);
            check("100Hz_热压力3", 0, 3, 120, 60, 4);
        }
        finally {
            presenter.Invoke(null, before);
            selectRate(60);
            sync.Invoke(null, new object[] { oldSync });
            File.WriteAllLines(Path.Combine(output, "synthetic.tsv"), lines.ToArray());
        }
    }

    private static string ReadForegroundPeriod(string marker) {
        try { return File.ReadAllText(marker); }
        catch (FileNotFoundException) { return null; }
    }

    private static IEnumerator Sample(TitleFrameProbe probe, string path, string name, double duration,
                                      Func<bool> windowReady, int? syncOverride = null, Func<string, string, bool> acceptScreen = null) {
        var deltas = new List<double>(2048);
        string marker = Path.Combine(Path.GetDirectoryName(path), "foreground-period");
        for (int retry = 0; ; retry++) {
            string period;
            while (!Application.isFocused || (period = ReadForegroundPeriod(marker)) == null || !windowReady())
                yield return new WaitForSecondsRealtime(0.1f);
            int losses = probe.FocusLosses;
            if (syncOverride.HasValue) QualitySettings.vSyncCount = syncOverride.Value;
            yield return new WaitForSecondsRealtime(1.25f);
            if (!Application.isFocused || losses != probe.FocusLosses || period != ReadForegroundPeriod(marker)) continue;

            deltas.Clear();
            string stage = probe.Stage(), ui = TitleFrameProbe.UISignature();
            int firstRender = probe.RenderedFrames, width = Screen.width, height = Screen.height;
            int target = Application.targetFrameRate, sync = QualitySettings.vSyncCount;
            if (syncOverride.HasValue && sync != syncOverride.Value) continue;
            int interval = OnDemandRendering.renderFrameInterval;
            ulong firstTick = mach_absolute_time();
            double start = Time.realtimeSinceStartupAsDouble, last = start;
            while (last - start < duration) {
                yield return null;
                if (!Application.isFocused || losses != probe.FocusLosses || Screen.width != width || Screen.height != height ||
                    Application.targetFrameRate != target || QualitySettings.vSyncCount != sync ||
                    OnDemandRendering.renderFrameInterval != interval) break;
                double now = Time.realtimeSinceStartupAsDouble;
                deltas.Add((now - last) * 1000);
                last = now;
            }
            if (last - start < duration) continue;

            ulong lastTick = mach_absolute_time();
            int rendered = probe.RenderedFrames - firstRender;
            double seconds = last - start;
            if (period != ReadForegroundPeriod(marker) || !windowReady() || stage != probe.Stage() || ui != TitleFrameProbe.UISignature()) continue;
            if (acceptScreen != null && !acceptScreen(stage, ui)) continue;
            deltas.Sort();
            // 进入 deltas 的每一帧都有焦点。验收时再与 Update 独立写出的逐帧标记核对。
            var values = new[] {deltas.Count / seconds, rendered / seconds, deltas[(deltas.Count - 1) / 2],
                deltas[(int)Math.Ceiling(deltas.Count * .95) - 1], target, sync, interval, deltas.Count, deltas.Count,
                Time.fixedDeltaTime, Time.maximumDeltaTime};
            File.AppendAllText(path, name + "\t" + String.Join("\t", Array.ConvertAll(values, x => x.ToString("0.#####", CultureInfo.InvariantCulture))) +
                "\t" + firstTick + "\t" + lastTick + "\t" + rendered + "\t" + seconds.ToString("R", CultureInfo.InvariantCulture) +
                "\t" + retry + "\t" + width + "\t" + height + "\t" + Screen.currentResolution.refreshRateRatio.value.ToString("0.###", CultureInfo.InvariantCulture) +
                "\t" + stage + "\t" + ui + "\n");
            yield break;
        }
    }
}
