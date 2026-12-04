using Mono.Cecil;
using Mono.Cecil.Cil;

static class FrameBindings {
    public static void Apply(ModuleDefinition game, ModuleDefinition bridge) {
        var pacing = bridge.GetType("BD2FramePacing");
        MethodReference Import(string name) => game.ImportReference(pacing.Methods.Single(m => m.Name == name));
        var target = Import("SetTargetFrameRate");
        var sync = Import("SetVSyncCount");
        var title = Import("SetTitle");
        var getTarget = Import("GetRequestedFrameRate");
        var getSync = Import("GetRequestedVSync");
        var settings = game.GetType("AppManager").Methods.Single(m => m.HasBody && m.Body.Instructions.Any(i =>
            i.Operand is MethodReference f && f.FullName == "System.Void UnityEngine.Application::set_targetFrameRate(System.Int32)"));
        foreach (var i in settings.Body.Instructions) {
            if (i.Operand is not MethodReference call) continue;
            if (call.FullName == "System.Int32 UnityEngine.Application::get_targetFrameRate()") i.Operand = getTarget;
            if (call.FullName == "System.Int32 UnityEngine.QualitySettings::get_vSyncCount()") i.Operand = getSync;
        }
        int targets = 0, syncs = 0;
        foreach (var method in game.GetTypes().SelectMany(t => t.Methods).Where(m => m.HasBody)) {
            foreach (var i in method.Body.Instructions) {
                if (i.OpCode != OpCodes.Call || i.Operand is not MethodReference call) continue;
                if (call.FullName == "System.Void UnityEngine.Application::set_targetFrameRate(System.Int32)") {
                    i.Operand = target;
                    targets++;
                } else if (call.FullName == "System.Void UnityEngine.QualitySettings::set_vSyncCount(System.Int32)") {
                    i.Operand = sync;
                    syncs++;
                }
            }
        }
        if (targets == 0 || syncs == 0) throw new InvalidDataException("未找到原版帧率或垂直同步设置。");
        var intro = game.GetType("IntroUI");
        foreach (var name in new[] { "OnEnable", "OnDisable" }) {
            var method = intro.Methods.Single(m => m.Name == name && m.HasBody && !m.HasParameters);
            var il = method.Body.GetILProcessor();
            var first = method.Body.Instructions.First();
            il.InsertBefore(first, il.Create(name == "OnEnable" ? OpCodes.Ldc_I4_1 : OpCodes.Ldc_I4_0));
            il.InsertBefore(first, il.Create(OpCodes.Call, title));
        }
        Console.WriteLine($"已接入 macOS 帧率控制，识别到 {targets} 个帧率和 {syncs} 个同步设置。");
    }
}
