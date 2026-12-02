using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.RegularExpressions;
using UnityEngine;
using UnityEngine.AddressableAssets;
using UnityEngine.AddressableAssets.Initialization;
using UnityEngine.AddressableAssets.ResourceLocators;
using UnityEngine.Rendering;
using UnityEngine.ResourceManagement;
using UnityEngine.ResourceManagement.AsyncOperations;
using UnityEngine.ResourceManagement.ResourceLocations;
using UnityEngine.ResourceManagement.ResourceProviders;

public static class AddressablesUpdateProbe
{
    private const string Address = "UI/Meterial/UIBlur.mat";
    private const string OfflineOrigin = "https://bd2-offline.invalid";

    [Serializable]
    private sealed class Result
    {
        public string unityVersion;
        public string graphics;
        public string device;
        public string originalPath;
        public string updatedPath;
        public int dependencies;
        public int cachedBundles;
        public int originalInstance;
        public int updatedInstance;
        public bool sameOperation;
        public string material;
        public string shader;
        public bool shaderSupported;
        public bool checkedExternalCache;
        public string materialError;
        public string duplicateError;
        public string probeError;
    }

    private static readonly Result result = new Result();

    private static void CheckExternalCache(string fixture) {
        var fields = File.ReadAllLines(fixture);
        var resolve = Type.GetType("BD2LocalBundles, BD2MacOS", true).GetMethod("FindCached",
            BindingFlags.NonPublic | BindingFlags.Static);
        Func<string, string, string> read = (name, hash) =>
            (string)resolve.Invoke(null, new object[] { name, hash });
        var file = Path.Combine(fields[0], fields[1] + "-" + fields[2] + ".bundle");
        if (read(fields[1], fields[2]) != file || read(fields[1], new string('f', 32)) != null ||
            read(fields[3], fields[2]) != null || read(fields[4], fields[2]) != null)
            throw new InvalidDataException("运行时未正确选择当前版本或排除损坏的缓存。");
        // 模拟下一次预处理切换 current。当前 Player 应继续读已固定的 generation。
        File.Delete(Path.Combine(Path.GetDirectoryName(fields[0]), "current"));
        if (read(fields[1], fields[2]) != file) throw new InvalidDataException("外部缓存世代发生漂移。");
        result.checkedExternalCache = true;
    }
    private static readonly HashSet<string> cachedFiles = new HashSet<string>();

    private static IResourceLocation FindMaterial(string catalogPath)
    {
        var data = JsonUtility.FromJson<ContentCatalogData>(File.ReadAllText(catalogPath));
        var locator = data.CreateLocator();
        if (!locator.Locate(Address, typeof(Material), out var locations) || locations.Count != 1)
            throw new InvalidDataException("目录中没有唯一的 " + Address);
        return locations[0];
    }

    private static IResourceLocation BuiltinDependency(IResourceLocation material)
    {
        return material.Dependencies.Single(dep =>
            dep.InternalId.EndsWith("_unitybuiltinshaders.bundle", StringComparison.Ordinal));
    }

    private static string UsePublicCache(IResourceLocation location)
    {
        if (!location.InternalId.StartsWith(OfflineOrigin, StringComparison.Ordinal))
            return location.InternalId;

        var options = (AssetBundleRequestOptions)location.Data;
        if (!Regex.IsMatch(options.BundleName, @"\A[0-9a-f]{32}\z") ||
            !Regex.IsMatch(options.Hash, @"\A[0-9a-f]{32}\z"))
            throw new InvalidDataException("缓存标识不是当前资源目录的哈希");
        var path = Path.Combine(Environment.GetEnvironmentVariable("BD2_PUBLIC_CACHE"),
                                options.BundleName, options.Hash, "__data");
        if (!File.Exists(path))
            throw new FileNotFoundException("缺少已下载的公共资源包", path);
        cachedFiles.Add(path);
        return path;
    }

    private static void CaptureDuplicate(string message, string trace, LogType type)
    {
        if (message.Contains("AssetBundle") && message.Contains("already loaded"))
            result.duplicateError = message;
    }

    public static async void Run()
    {
        bool passed = false;
        Application.logMessageReceived += CaptureDuplicate;
        try
        {
            result.unityVersion = Application.unityVersion;
            result.graphics = SystemInfo.graphicsDeviceType.ToString();
            result.device = SystemInfo.graphicsDeviceName;
            string fixture = Environment.GetEnvironmentVariable("BD2_OVERLAY_FIXTURE");
            if (!string.IsNullOrEmpty(fixture)) CheckExternalCache(fixture);
            // 为目录变量设置离线地址，避免求值时访问游戏网络配置。
            AddressablesRuntimeProperties.SetPropertyValue("BDNetwork.CdnInfo.Info", OfflineOrigin);
            AddressablesRuntimeProperties.SetPropertyValue("BDNetwork.CdnInfo.Resolution", "offline");
            AddressablesRuntimeProperties.SetPropertyValue("BDNetwork.CdnInfo.Version", "offline");
            var manager = new ResourceManager();
            manager.ResourceProviders.Add(new AssetBundleProvider());
            manager.ResourceProviders.Add(new BundledAssetProvider());
            manager.InternalIdTransformFunc = UsePublicCache;

            var original = BuiltinDependency(FindMaterial(Path.Combine(Addressables.RuntimePath, "catalog.json")));
            result.originalPath = original.InternalId;
            var retained = manager.ProvideResource<IAssetBundleResource>(original);
            var first = (await retained.Task)?.GetAssetBundle();
            if (first == null)
                throw new InvalidOperationException("随包目录首次加载失败", retained.OperationException);
            result.originalInstance = first.GetInstanceID();

            var material = FindMaterial(Environment.GetEnvironmentVariable("BD2_UPDATED_CATALOG"));
            var updated = BuiltinDependency(material);
            result.updatedPath = updated.InternalId;
            result.dependencies = material.Dependencies.Count;
            var asset = manager.ProvideResource<Material>(material);
            var loaded = await asset.Task;
            result.materialError = asset.OperationException?.ToString();
            if (loaded != null)
            {
                result.material = loaded.name;
                result.shader = loaded.shader?.name;
                result.shaderSupported = loaded.shader != null && loaded.shader.isSupported;
            }

            // 原目录的句柄一直持有到此处，通过新目录再获取同一依赖并比较引擎实例。
            var next = manager.ProvideResource<IAssetBundleResource>(updated);
            var second = (await next.Task)?.GetAssetBundle();
            result.updatedInstance = second == null ? 0 : second.GetInstanceID();
            result.sameOperation = retained.Equals(next);
            result.cachedBundles = cachedFiles.Count;
            passed = second == first && result.duplicateError == null &&
                     asset.Status == AsyncOperationStatus.Succeeded && result.material == "UIBlur" &&
                     result.shader == "UI/TranslucentImage" && result.shaderSupported &&
                     SystemInfo.graphicsDeviceType == GraphicsDeviceType.Metal;
            manager.Release(next);
            manager.Release(asset);
            manager.Release(retained);
        }
        catch (Exception error)
        {
            result.probeError = error.ToString();
        }
        finally
        {
            Application.logMessageReceived -= CaptureDuplicate;
            File.WriteAllText(Environment.GetEnvironmentVariable("BD2_PROBE_RESULT"),
                              JsonUtility.ToJson(result, true));
            Application.Quit(passed ? 0 : 1);
        }
    }
}
