using System;
using System.Globalization;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using UnityEngine.UI;

public sealed class TitleFrameProbe : MonoBehaviour {
    // 与外部 proc_pid_rusage 采样使用同一单调时基。
    [DllImport("/usr/lib/libSystem.B.dylib")] private static extern ulong mach_absolute_time();
    private readonly FrameTiming[] timing = new FrameTiming[1];
    private readonly double[] deltas = new double[4096];
    private readonly ulong[] frameTicks = new ulong[65536];
    private readonly byte[] frameFlags = new byte[65536];
    private int recorded;
    private bool measureStates;
    private bool rateTestStarted, testRates;
    internal int FocusLosses { get; private set; }
    internal int RenderedFrames { get; private set; }
    private int lastRenderedFrame = -1;
    private RawImage sky;
    private Camera[] cameras;
    private int[] cameraPasses;
    private int unlistedCameraPasses;
    private string output, initialStage, initialUI;
    private double nextLookup, stableSince, last, sampleStart;
    private ulong tickStart, lastTimingStamp;
    private int frames, rendered, focused, gpuCount, cpuCount, blocks, width, height;
    private double gpuTotal, mainTotal, renderTotal;
    private bool sampling;
    private const double Warmup = 2.5, Duration = 3.0;

    public static void Install() {
        var host = new GameObject("离线标题帧测量");
        DontDestroyOnLoad(host);
        host.AddComponent<TitleFrameProbe>();
    }
    void Awake() {
        output = Environment.GetEnvironmentVariable("BD2_TITLE_BENCH");
        if (String.IsNullOrEmpty(output)) {
            enabled = false;
            return;
        }
        testRates = Environment.GetEnvironmentVariable("BD2_TEST_RATES") == "1";
        measureStates = Environment.GetEnvironmentVariable("BD2_BENCH_STATES") == "1";
        Directory.CreateDirectory(output);
        if (testRates) {
            RenderPipelineManager.endCameraRendering += OnEndCamera;
            OnApplicationFocus(Application.isFocused);
        }
        File.WriteAllText(Path.Combine(output, "ready"), "1");
    }
    void OnApplicationFocus(bool focused) {
        if (!testRates) return;
        var marker = Path.Combine(output, "needs-focus");
        if (focused) {
            File.Delete(marker);
        } else {
            FocusLosses++;
            File.WriteAllText(marker, "");
        }
    }
    private void OnEndCamera(ScriptableRenderContext context, Camera camera) {
        // 标题的多台相机可能在同一帧结束渲染。只计一次实际输出到屏幕的游戏相机帧。
        if (camera.cameraType != CameraType.Game || camera.targetDisplay != 0 ||
            camera.targetTexture != null || lastRenderedFrame == Time.frameCount)
            return;
        lastRenderedFrame = Time.frameCount;
        RenderedFrames++;
    }
    internal string Stage() {
        if (GameObject.Find("AgreementPopupUI(Clone)") != null)
            return "agreement";
        if (GameObject.Find("LanguageSettingPopupUI(Clone)") != null)
            return "language";
        return "title";
    }
    internal static string UISignature() {
        // 仅在区间边界散列活动控件的固定层级名，从不记录界面文本或账号数据。
        var paths = new List<string>();
        foreach (var button in Resources.FindObjectsOfTypeAll<Selectable>()) {
            if (!button.isActiveAndEnabled || !button.gameObject.scene.IsValid())
                continue;
            string path = button.GetType().Name + (button.IsInteractable() ? "+" : "-");
            for (var t = button.transform; t != null; t = t.parent)
                path = t.name + "/" + path;
            paths.Add(path);
        }
        paths.Sort(StringComparer.Ordinal);
        ulong hash = 14695981039346656037UL;
        unchecked {
            foreach (string path in paths) {
                foreach (char c in path)
                    hash = (hash ^ c) * 1099511628211UL;
                hash = (hash ^ 0xFFFFUL) * 1099511628211UL;
            }
        }
        return paths.Count + "-" + hash.ToString("x16");
    }
    private static string Number(double v) {
        return v.ToString("0.#####", CultureInfo.InvariantCulture);
    }
    private void OnBeginCamera(ScriptableRenderContext context, Camera camera) {
        if (!sampling || cameras == null)
            return;
        for (int i = 0; i < cameras.Length; i++) {
            if (cameras[i] != camera)
                continue;
            cameraPasses[i]++;
            return;
        }
        unlistedCameraPasses++;
    }
    void OnDestroy() {
        RenderPipelineManager.beginCameraRendering -= OnBeginCamera;
        if (testRates) RenderPipelineManager.endCameraRendering -= OnEndCamera;
    }
    private void CameraState() {
        var line = new StringBuilder();
        line.AppendLine("显示刷新率=" + Screen.currentResolution.refreshRateRatio.value +
                        " runInBackground=" + Application.runInBackground);
        var pipeline = GraphicsSettings.currentRenderPipeline as UniversalRenderPipelineAsset;
        if (pipeline != null)
            line.AppendLine("URP renderScale=" + Number(pipeline.renderScale) + " msaa=" + pipeline.msaaSampleCount + " hdr=" + pipeline.supportsHDR);
        cameras = Camera.allCameras;
        cameraPasses = new int[cameras.Length];
        RenderPipelineManager.beginCameraRendering -= OnBeginCamera;
        RenderPipelineManager.beginCameraRendering += OnBeginCamera;
        for (int n = 0; n < Display.displays.Length; n++)
            line.AppendLine("display[" + n + "] active=" + Display.displays[n].active);
        foreach (var camera in cameras) {
            var extra = camera.GetComponent<UniversalAdditionalCameraData>();
            line.AppendLine(camera.name + " " + camera.pixelWidth + "x" + camera.pixelHeight + " display=" + camera.targetDisplay + " post=" + (extra != null && extra.renderPostProcessing) + " active=" + camera.isActiveAndEnabled);
        }
        line.AppendLine("原版标题图层=" + sky.texture.name + " " + sky.texture.width + "x" + sky.texture.height + " canvas=" + sky.canvas.renderMode);
        File.WriteAllText(Path.Combine(output, "camera.txt"), line.ToString());
    }
    void OnApplicationQuit() {
        if (String.IsNullOrEmpty(output))
            return;
        // 采样结束后一次性落盘。即使隐藏期间完全不执行 Update，外部也能精确计算零帧。
        using (var writer = new BinaryWriter(File.Create(Path.Combine(output, "frame-marks.bin")))) {
            for (int i = 0; i < recorded; i++) {
                writer.Write(frameTicks[i]);
                writer.Write(frameFlags[i]);
            }
        }
    }
    void Update() {
        double now = Time.realtimeSinceStartupAsDouble;
        if (sky == null || !sky.isActiveAndEnabled || sky.texture == null || sky.texture.name != "sepcialillust_26") {
            if (sampling) {
                sampling = false;
                stableSince = now;
            }
            if (now < nextLookup)
                return;
            nextLookup = now + .3;
            foreach (var raw in Resources.FindObjectsOfTypeAll<RawImage>()) {
                if (raw.isActiveAndEnabled && raw.texture != null && raw.texture.name == "sepcialillust_26") {
                    sky = raw;
                    stableSince = now;
                    CameraState();
                    break;
                }
            }
            return;
        }
        if (!rateTestStarted && testRates && Application.isFocused && now - stableSince >= 2.5) {
            rateTestStarted = true;
            StartCoroutine(GameRateChecks.Run(output, this));
        }
        if (recorded < frameTicks.Length) {
            frameTicks[recorded] = mach_absolute_time();
            frameFlags[recorded++] = (byte)((Application.isFocused ? 1 : 0) | (OnDemandRendering.willCurrentFrameRender ? 2 : 0));
        }
        if (!sampling) {
            if (now - stableSince < Warmup)
                return;
            Array.Clear(cameraPasses, 0, cameraPasses.Length);
            unlistedCameraPasses = 0;
            width = Screen.width;
            height = Screen.height;
            initialStage = Stage();
            initialUI = UISignature();
            frames = rendered = focused = gpuCount = cpuCount = 0;
            gpuTotal = mainTotal = renderTotal = 0;
            lastTimingStamp = 0;
            last = sampleStart = Time.realtimeSinceStartupAsDouble;
            tickStart = mach_absolute_time();
            sampling = true;
            return;
        }
        if (frames == deltas.Length) {
            enabled = false;
            return;
        }
        deltas[frames++] = (now - last) * 1000.0;
        last = now;
        if (Application.isFocused)
            focused++;
        if (OnDemandRendering.willCurrentFrameRender)
            rendered++;
        FrameTimingManager.CaptureFrameTimings();
        if (FrameTimingManager.GetLatestTimings(1, timing) > 0 && timing[0].frameStartTimestamp != lastTimingStamp) {
            lastTimingStamp = timing[0].frameStartTimestamp;
            if (timing[0].gpuFrameTime > 0) {
                gpuCount++;
                gpuTotal += timing[0].gpuFrameTime;
            }
            if (timing[0].cpuMainThreadFrameTime > 0) {
                cpuCount++;
                mainTotal += timing[0].cpuMainThreadFrameTime;
                renderTotal += timing[0].cpuRenderThreadFrameTime;
            }
        }
        if (now - sampleStart < Duration)
            return;
        ulong tickEnd = mach_absolute_time();
        Array.Sort(deltas, 0, frames);
        string[] values = {
            tickStart.ToString(), tickEnd.ToString(), initialStage, Stage(),
            width.ToString(), height.ToString(), Screen.width.ToString(), Screen.height.ToString(),
            frames.ToString(), rendered.ToString(), focused.ToString(), Number(now - sampleStart),
            Number(deltas[(frames - 1) / 2]), Number(deltas[(int)Math.Ceiling(frames * .95) - 1]),
            Application.targetFrameRate.ToString(), QualitySettings.vSyncCount.ToString(),
            OnDemandRendering.renderFrameInterval.ToString(),
            gpuCount.ToString(), gpuCount > 0 ? Number(gpuTotal / gpuCount) : "",
            cpuCount.ToString(), cpuCount > 0 ? Number(mainTotal / cpuCount) : "",
            cpuCount > 0 ? Number(renderTotal / cpuCount) : ""
        };
        string row = String.Join("\t", values);
        for (int i = 0; i < cameras.Length; i++) {
            if (cameras[i] != null)
                row += "\t" + cameras[i].name + "=" + cameraPasses[i];
        }
        row += "\tui-start=" + initialUI + "\tui-end=" + UISignature();
        if (unlistedCameraPasses > 0)
            row += "\tunlisted=" + unlistedCameraPasses;
        File.AppendAllText(Path.Combine(output, "frames.tsv"), row + "\n");
        sampling = false;
        stableSince = Time.realtimeSinceStartupAsDouble - Warmup + .25;
        if (++blocks >= (measureStates ? 100 : 5)) {
            File.WriteAllText(Path.Combine(output, "complete"), "1");
            enabled = false;
        }
    }
}
