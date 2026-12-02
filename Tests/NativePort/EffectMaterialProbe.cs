using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using UnityEngine;
using UnityEngine.AddressableAssets.Initialization;
using UnityEngine.AddressableAssets.ResourceLocators;
using UnityEngine.Rendering;
using UnityEngine.ResourceManagement;
using UnityEngine.ResourceManagement.ResourceLocations;
using UnityEngine.ResourceManagement.ResourceProviders;

// 从公开剧情目录加载真实 prefab，使用其渲染器绑定的材质在原生 Metal 上绘图。
public static class EffectMaterialProbe
{
    private const string OfflineOrigin = "https://bd2-offline.invalid";
    private static readonly string[] Addresses = {
        "UIPrefabs/CurrencyManageUI.prefab", "UIPrefabs/NoticeUI.prefab",
        "P21_VisualNovel/Prefabs/Novel_Pack21_00.prefab",
        "UI/Prefabs/Spine/IllustSpecial/SpecialIllust26.prefab"
    };

    [Serializable] private sealed class Sample
    {
        public string prefab, renderer, material, shader, image;
        public string[] boundTextures;
        public bool supported;
        public int magenta, lit, colors;
    }

    [Serializable] private sealed class Report
    {
        public string unity, graphics, expected, error;
        public List<Sample> samples = new List<Sample>();
        public List<string> missing = new List<string>();
        public bool passed;
    }

    private static readonly string[] StoryEffects = { "Eff_Cloud_10", "Eff_Twinkle_02", "Eff_Twinkle_04" };
    private const int Size = 128;

    private static string LocalFile(IResourceLocation location)
    {
        if (!location.InternalId.StartsWith(OfflineOrigin, StringComparison.Ordinal)) return location.InternalId;
        var options = (AssetBundleRequestOptions)location.Data;
        if (!Regex.IsMatch(options.BundleName, @"\A[0-9a-f]{32}\z") || !Regex.IsMatch(options.Hash, @"\A[0-9a-f]{32}\z"))
            throw new InvalidDataException("公共资源哈希非法");
        return Path.Combine(Environment.GetEnvironmentVariable("BD2_PUBLIC_CACHE"), options.BundleName, options.Hash, "__data");
    }

    private static Sample Capture(GameObject prefab, Renderer renderer, Material material)
    {
        string stem = Regex.Replace(prefab.name + "_" + material.name, @"[^a-zA-Z0-9_-]", "_");
        var sample = new Sample { prefab = prefab.name, renderer = renderer.name, material = material.name,
            shader = material.shader.name, supported = material.shader.isSupported,
            boundTextures = material.GetTexturePropertyNames().Where(p => material.GetTexture(p) != null)
                .Select(p => p + "=" + material.GetTexture(p).name).ToArray(), image = stem + ".png" };
        // Blit 上传全屏四边形并让 Unity 自身选择材质的 Metal pass 或错误着色器。
        var target = RenderTexture.GetTemporary(Size, Size, 0, RenderTextureFormat.ARGB32);
        var previous = RenderTexture.active;
        var image = new Texture2D(Size, Size, TextureFormat.RGBA32, false);
        try {
            RenderTexture.active = target;
            GL.Clear(false, true, Color.black);
            Graphics.Blit(material.mainTexture ?? Texture2D.whiteTexture, target, material, 0);
            RenderTexture.active = target;
            image.ReadPixels(new Rect(0, 0, Size, Size), 0, 0);
            image.Apply();
            var colors = image.GetPixels32();
            sample.magenta = colors.Count(c => c.r >= 230 && c.g <= 24 && c.b >= 230);
            sample.lit = colors.Count(c => Math.Max(c.r, Math.Max(c.g, c.b)) > 8);
            sample.colors = colors.Distinct().Count();
            File.WriteAllBytes(Path.Combine(Environment.GetEnvironmentVariable("BD2_EFFECT_OUTPUT"), sample.image),
                               image.EncodeToPNG());
        } finally {
            RenderTexture.active = previous;
            UnityEngine.Object.Destroy(image);
            RenderTexture.ReleaseTemporary(target);
        }
        return sample;
    }

    public static async void Run()
    {
        var result = new Report { unity = Application.unityVersion, graphics = SystemInfo.graphicsDeviceType.ToString(),
                                  expected = Environment.GetEnvironmentVariable("BD2_EFFECT_EXPECT") };
        try {
            AddressablesRuntimeProperties.SetPropertyValue("BDNetwork.CdnInfo.Info", OfflineOrigin);
            AddressablesRuntimeProperties.SetPropertyValue("BDNetwork.CdnInfo.Resolution", "offline");
            AddressablesRuntimeProperties.SetPropertyValue("BDNetwork.CdnInfo.Version", "offline");
            var catalog = File.ReadAllText(Environment.GetEnvironmentVariable("BD2_UPDATED_CATALOG"));
            var locator = JsonUtility.FromJson<ContentCatalogData>(catalog).CreateLocator();
            var manager = new ResourceManager();
            manager.ResourceProviders.Add(new AssetBundleProvider());
            manager.ResourceProviders.Add(new BundledAssetProvider());
            manager.InternalIdTransformFunc = LocalFile;
            foreach (var address in Addresses) {
                if (!locator.Locate(address, typeof(GameObject), out var locations) || locations.Count != 1)
                    throw new InvalidDataException("缺少唯一的真实剧情或界面资源 " + address);
                var handle = manager.ProvideResource<GameObject>(locations[0]);
                var prefab = await handle.Task;
                if (prefab == null) throw new InvalidDataException("公开资源依赖加载失败 " + address, handle.OperationException);
                var seen = new HashSet<Material>();
                foreach (var renderer in prefab.GetComponentsInChildren<ParticleSystemRenderer>(true))
                    foreach (var material in renderer.sharedMaterials)
                        if (material != null && material.shader != null && seen.Add(material))
                            result.samples.Add(Capture(prefab, renderer, material));
                if (seen.Count == 0) result.missing.Add(prefab.name);
                manager.Release(handle);
            }
            var ui = result.samples.Where(s => s.material == "Particle5" && s.shader == "UI/Additive").ToArray();
            var opening = result.samples.Where(s => s.prefab == "Novel_Pack21_00").ToArray();
            var affected = opening.Where(s => StoryEffects.Contains(s.material)).ToArray();
            var controls = opening.Where(s => !StoryEffects.Contains(s.material)).ToArray();
            var illustration = result.samples.Where(s => s.prefab == "SpecialIllust26").ToArray();
            bool valid = illustration.Length > 0 && result.graphics == "Metal" && result.missing.Count == 0 &&
                         ui.Length == 2 && affected.Length == StoryEffects.Length && controls.Length > 0;
            bool controlsDraw = controls.All(s => s.supported && s.magenta == 0 && s.lit > 0 && s.colors > 1);
            bool expectedDraw = result.expected == "fixed"
                ? ui.Concat(affected).Concat(illustration).All(s => s.supported && s.magenta == 0 && s.lit > 0 && s.colors > 1)
                : ui.All(s => !s.supported) && ui.Concat(affected).All(s => s.magenta == Size * Size);
            result.passed = valid && controlsDraw && expectedDraw;
        } catch (Exception ex) { result.error = ex.ToString(); }
        File.WriteAllText(Environment.GetEnvironmentVariable("BD2_PROBE_RESULT"), JsonUtility.ToJson(result, true));
        Application.Quit(result.passed ? 0 : 1);
    }
}
