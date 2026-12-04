using Mono.Cecil;
using Mono.Cecil.Cil;

// 针对发行方所用的 Addressables 1.22.3。在随包及下载目录共用的入口处理路径。
internal static class ResourceBindings {
    internal static void BindCatalog(ModuleDefinition catalog, TypeDefinition bindings) {
        var location = catalog.GetType("UnityEngine.AddressableAssets.ResourceLocators.ContentCatalogData")
                              .NestedTypes.Single(t => t.Name == "CompactLocation");
        var ctor = location.Methods.Single(m => m.IsConstructor && !m.IsStatic);
        var id = ctor.Parameters.Single(p => p.Name == "internalId");
        var data = ctor.Parameters.Single(p => p.Name == "data");
        var il = ctor.Body.GetILProcessor();
        var start = ctor.Body.Instructions.First();
        il.InsertBefore(start, il.Create(OpCodes.Ldarg, id));
        il.InsertBefore(start, il.Create(OpCodes.Ldarg, data));
        il.InsertBefore(start, il.Create(OpCodes.Call, catalog.ImportReference(bindings.Methods.Single(m => m.Name == "ResolveLocal"))));
        il.InsertBefore(start, il.Create(OpCodes.Starg, id));
    }

    internal static void BindReader(ModuleDefinition resources, TypeDefinition bindings) {
        var asset = resources.GetType("UnityEngine.ResourceManagement.ResourceProviders.AssetBundleResource");
        var begin = asset.Methods.Single(m => m.Name == "BeginOperation");
        var info = begin.Body.Instructions.Single(i => i.Operand is MethodReference m && m.Name == "GetLoadInfo" && m.Parameters.Count == 3);
        var il = begin.Body.GetILProcessor();
        il.InsertBefore(info, il.Create(OpCodes.Ldarg_0));
        il.InsertBefore(info, il.Create(OpCodes.Ldfld, asset.Fields.Single(f => f.Name == "m_IsDownloadOnly")));
        info.Operand = resources.ImportReference(bindings.Methods.Single(m => m.Name == "GetLoadInfo"));
        var local = asset.Methods.Single(m => m.Name == "LoadLocalBundle");
        var read = local.Body.Instructions.Single(i => i.Operand is MethodReference m &&
            m.DeclaringType.FullName == "UnityEngine.AssetBundle" && m.Name == "LoadFromFileAsync" && m.Parameters.Count == 2);
        read.Operand = resources.ImportReference(bindings.Methods.Single(m => m.Name == "LoadLocalAsync"));
    }
}
