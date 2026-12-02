using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using UnityEngine;
using UnityEngine.ResourceManagement.ResourceProviders;

// 在创建资源位置与缓存键之前统一随包文件的路径。线上目录仍使用发行方的版本标识。
public static class BD2LocalBundles {
    private sealed class Bundle {
        internal string SourceHash, NativeHash, Path;
        internal uint Crc;
        internal long Size;
        internal bool? Verified;
    }
    private static readonly string assets = Application.streamingAssetsPath;
    private static readonly string localRoot = assets + "/aa";
    private static readonly Dictionary<string, Bundle> local = new Dictionary<string, Bundle>(StringComparer.Ordinal);
    private static readonly Dictionary<string, Bundle> converted = new Dictionary<string, Bundle>(StringComparer.Ordinal);
    private static readonly Dictionary<string, Bundle> supplemental = new Dictionary<string, Bundle>(StringComparer.Ordinal);
    private static readonly Dictionary<string, uint> convertedCrc = new Dictionary<string, uint>(StringComparer.Ordinal);

    [DllImport("BD2Platform")] private static extern IntPtr BD2MetalGenerationPath();
    [DllImport("libSystem.B.dylib", EntryPoint = "free")] private static extern void Free(IntPtr pointer);

    static BD2LocalBundles() {
        ReadIndex(Path.Combine(assets, "bd2-metal"), true);
        var pointer = BD2MetalGenerationPath();
        if (pointer == IntPtr.Zero) return;
        try { ReadIndex(Marshal.PtrToStringAnsi(pointer), false); }
        finally { Free(pointer); }
    }

    private static bool IsHash(string text) {
        if (text.Length != 32) return false;
        foreach (var c in text)
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        return true;
    }

    private static void ReadIndex(string root, bool packaged) {
        string[] lines;
        try { lines = File.ReadAllLines(Path.Combine(root, "bundles.tsv")); }
        catch (IOException) { return; }
        catch (UnauthorizedAccessException) { return; }
        foreach (var line in lines) {
            var row = line.Split('\t');
            if (row.Length != 6 || !IsHash(row[2]) || !IsHash(row[3]) ||
                !uint.TryParse(row[4], NumberStyles.None, CultureInfo.InvariantCulture, out var crc) ||
                !long.TryParse(row[5], NumberStyles.None, CultureInfo.InvariantCulture, out var size) || size <= 0) continue;
            var item = new Bundle { SourceHash = row[2], NativeHash = row[3], Crc = crc, Size = size };
            if (packaged && row[0] == "local") {
                local[row[1]] = item;
            } else if (row[0] == "cached" && IsHash(row[1])) {
                string key = row[1] + "-" + item.SourceHash;
                item.Path = Path.Combine(root, key + ".bundle");
                (packaged ? converted : supplemental)[key] = item;
                convertedCrc[item.Path] = item.Crc;
            }
        }
    }

    private static bool UsableSupplement(Bundle item) {
        lock (item) {
            try {
                var file = new FileInfo(item.Path);
                if (!file.Exists || file.Length != item.Size) return false;
                if (!item.Verified.HasValue) {
                    using (var stream = file.OpenRead())
                    using (var sha = SHA256.Create()) {
                        var prefix = BitConverter.ToString(sha.ComputeHash(stream), 0, 16).Replace("-", "");
                        item.Verified = string.Equals(prefix, item.NativeHash, StringComparison.OrdinalIgnoreCase);
                    }
                }
                return item.Verified.Value;
            }
            catch (IOException) { return false; }
            catch (UnauthorizedAccessException) { return false; }
        }
    }

    public static string ResolveLocal(string id, object data) {
        if (!(data is AssetBundleRequestOptions options) || !id.StartsWith(localRoot, StringComparison.Ordinal)
            || id.Length <= localRoot.Length || (id[localRoot.Length] != '/' && id[localRoot.Length] != '\\')) return id;
        string path = id.Replace('\\', '/');
        string name = path.Substring(localRoot.Length + 1);
        if (local.TryGetValue(name, out var item)) {
            if (options.Hash != item.SourceHash && options.Hash != item.NativeHash)
                throw new InvalidDataException("本地资源版本与此 macOS 构建不符：" + name);
            options.Hash = item.NativeHash;
            options.Crc = item.Crc;
            options.BundleSize = item.Size;
        }
        return path;
    }

    private static string FindCached(string name, string sourceHash) {
        var key = name + "-" + sourceHash;
        if ((converted.TryGetValue(key, out var item) && File.Exists(item.Path)) ||
            (supplemental.TryGetValue(key, out item) && UsableSupplement(item))) return item.Path;
        return null;
    }

    public static void GetLoadInfo(ProvideHandle handle, out AssetBundleResource.LoadType type, out string path, bool downloadOnly) {
        AssetBundleResource.GetLoadInfo(handle, out type, out path);
        if (downloadOnly || !(handle.Location.Data is AssetBundleRequestOptions options)) return;
        var replacement = FindCached(options.BundleName, options.Hash);
        if (replacement != null) {
            path = replacement;
            type = AssetBundleResource.LoadType.Local;
        }
    }

    public static AssetBundleCreateRequest LoadLocalAsync(string path, uint sourceCrc) {
        return AssetBundle.LoadFromFileAsync(path, convertedCrc.TryGetValue(path, out var nativeCrc) ? nativeCrc : sourceCrc);
    }
}
