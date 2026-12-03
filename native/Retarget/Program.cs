using Mono.Cecil;
using Mono.Cecil.Cil;

// 为发行包的桌面窗口接入 AppKit。仍由原版 AppManager 驱动初始化和分辨率更新。
var source = args[0];
var destination = args[1];
if (Path.GetFullPath(source) == Path.GetFullPath(destination))
    throw new ArgumentException("输入与目标程序集目录必须不同。");
var resolver = new DefaultAssemblyResolver();
resolver.AddSearchDirectory(source);
resolver.AddSearchDirectory(destination);
using var module = ModuleDefinition.ReadModule(Path.Combine(source, "Assembly-CSharp.dll"),
    new ReaderParameters { AssemblyResolver = resolver });
var manager = module.GetType("AppManager");
var windowSetup = manager.Methods.Single(m => m.HasBody && m.Body.Instructions.Any(i =>
    i.Operand is MethodDefinition call && call.IsPInvokeImpl && call.PInvokeInfo.EntryPoint == "GetCurrentThreadId"));
var il = windowSetup.Body.GetILProcessor();
var firstWidth = windowSetup.Body.Instructions.First(i => i.Operand is MethodReference call &&
    call.DeclaringType.FullName == "UnityEngine.Screen" && call.Name == "get_width");
var keep = firstWidth.Previous;
if (keep.OpCode != OpCodes.Ldarg_0 || firstWidth.Next.OpCode != OpCodes.Stfld ||
    windowSetup.Body.ExceptionHandlers.Count > 0)
    throw new InvalidDataException("当前版本的窗口初始化流程未识别。");

var lib = new ModuleReference("BD2Platform");
module.ModuleReferences.Add(lib);
var configure = new MethodDefinition("ConfigureMacWindow",
    MethodAttributes.Private | MethodAttributes.Static | MethodAttributes.PInvokeImpl, module.TypeSystem.Void) {
    PInvokeInfo = new PInvokeInfo(PInvokeAttributes.CallConvCdecl, "BD2ConfigureWindow", lib),
    ImplAttributes = MethodImplAttributes.PreserveSig
};
manager.Methods.Add(configure);
// 此段只负责 Win32 子类化及关闭时还原 WndProc。macOS Player 自身处理退出。
foreach (var instruction in windowSetup.Body.Instructions.TakeWhile(i => i != keep).ToArray())
    il.Remove(instruction);
il.InsertBefore(keep, il.Create(OpCodes.Call, configure));
foreach (var method in manager.Methods.Where(m => m.IsPInvokeImpl)) {
    var replacement = method.PInvokeInfo.EntryPoint switch {
        "GetWindowRect" => "BD2WindowFrame",
        "GetClientRect" => "BD2ContentFrame",
        "SetWindowPos" => "BD2PositionWindow",
        _ => null
    };
    if (replacement != null)
        method.PInvokeInfo = new PInvokeInfo(PInvokeAttributes.CallConvCdecl, replacement, lib);
}
// Windows 的每帧轮询会在 AppKit 放大动画中恢复旧比例、分辨率和位置。
// 只移除这个自动还原分支，游戏菜单的显式切换、帧率与窗口状态通知照常执行。
var poll = manager.NestedTypes.SelectMany(t => t.Methods).Single(m => m.Name == "MoveNext" && m.HasBody &&
    m.Body.Instructions.Any(i => i.Operand is MethodReference call && call.Name == "MarkResolutionAsChangedWithReset"));
var pollIL = poll.Body.GetILProcessor();
var reset = poll.Body.Instructions.Single(i => i.Operand is MethodReference call && call.Name == "MarkResolutionAsChangedWithReset");
var queryMode = poll.Body.Instructions.TakeWhile(i => i != reset).Last(i =>
    i.Operand is MethodReference call && call.Name == "IsFullScreenMode");
if (queryMode.Next.OpCode.FlowControl != FlowControl.Cond_Branch || queryMode.Next.Operand is not Instruction afterReset ||
    afterReset.Operand is not FieldReference position || position.Name != "TargetMainWindowPosition")
    throw new InvalidDataException("当前版本的自动窗口复位流程未识别。");
// 保留入口指令，以便前面的条件跳转仍引用有效地址。
queryMode.OpCode = OpCodes.Br;
queryMode.Operand = afterReset;
for (var instruction = queryMode.Next; instruction != afterReset;) {
    var next = instruction.Next;
    pollIL.Remove(instruction);
    instruction = next;
}
// 这些读数和比例计算只有上述 Windows 自动复位分支会消费。
var readSize = poll.Body.Instructions.Single(i => i.Operand is MethodReference call &&
    call.DeclaringType.FullName == "UnityEngine.Screen" && call.Name == "get_width");
var readSkip = poll.Body.Instructions.Single(i => i.OpCode == OpCodes.Ldsfld &&
    i.Operand is FieldReference fieldRef && fieldRef.Name == "SkipUpdateResolutionOneFrame");
var geometry = poll.Body.Instructions.SkipWhile(i => i != readSize).TakeWhile(i => i != readSkip).ToArray();
var geometryCalls = geometry.Where(i => i.Operand is MethodReference).Select(i => ((MethodReference)i.Operand).Name);
if (readSize.Previous.Operand is not MethodReference awaitResult || awaitResult.Name != "GetResult" ||
    !geometryCalls.SequenceEqual(new[] { "get_width", "get_height", "get_fullScreenMode", "get_CurrentPCResolutionValue", "GetPCRatio" }))
    throw new InvalidDataException("当前版本的窗口比例计算未识别。");
foreach (var instruction in geometry) pollIL.Remove(instruction);
using var bridge = ModuleDefinition.ReadModule(Path.Combine(destination, "BD2MacOS.dll"),
    new ReaderParameters { AssemblyResolver = resolver });
FrameBindings.Apply(module, bridge);
WriteModule(module, destination);
Console.WriteLine("已接入 macOS 窗口和尺寸处理。");

// 这份发行包没有 Vuplex 的 Mac 浏览器插件，也没有单独的设置资源。
// 使用 SDK 提供的 macOS Chromium 开关，让它按原有平台注册逻辑选择后端。
using var web = ModuleDefinition.ReadModule(Path.Combine(source, "Vuplex.WebView.dll"),
    new ReaderParameters { AssemblyResolver = resolver });
var settings = web.GetType("Vuplex.WebView.Internal.StandaloneRuntimeSettings");
var field = settings.Fields.Single(f => f.Name == "MacChromiumPluginDisabled");
var constructor = settings.Methods.Single(m => m.IsConstructor && !m.IsStatic);
var exit = constructor.Body.Instructions.Single(i => i.OpCode == OpCodes.Ret);
var ctor = constructor.Body.GetILProcessor();
ctor.InsertBefore(exit, ctor.Create(OpCodes.Ldarg_0));
ctor.InsertBefore(exit, ctor.Create(OpCodes.Ldc_I4_1));
ctor.InsertBefore(exit, ctor.Create(OpCodes.Stfld, field));
var register = web.GetType("Vuplex.WebView.Internal.MacWebKitWebPluginRegistrant").Methods.Single(m => m.Name == "_registerPlugin");
var entry = register.Body.Instructions.Single();
if (entry.OpCode != OpCodes.Ret) throw new InvalidDataException("当前包已带有其他 WebKit 实现。");
register.Body.GetILProcessor().InsertBefore(entry, Instruction.Create(OpCodes.Call,
    web.ImportReference(bridge.GetType("BD2BrowserPlugin").Methods.Single(m => m.Name == "Register"))));
var canvas = web.GetType("Vuplex.WebView.CanvasWebViewPrefab");
// WebKit 桥按当前 Unity 窗口的 Screen 像素定位。Canvas 已算出窗口坐标，
// 再乘 Vuplex 的整屏与渲染宽度之比，会把网页放大并推离登录框。
var screenScale = canvas.Methods.Single(m => m.Name == "_getScreenSpaceScaleFactor" && !m.HasParameters &&
    m.ReturnType.MetadataType == MetadataType.Single);
screenScale.Body = new MethodBody(screenScale);
var scaleIL = screenScale.Body.GetILProcessor();
scaleIL.Emit(OpCodes.Ldc_R4, 1f);
scaleIL.Emit(OpCodes.Ret);
var start = canvas.Methods.Single(m => m.Name == "Start");
var canvasIL = start.Body.GetILProcessor();
var first = start.Body.Instructions.First();
canvasIL.InsertBefore(first, Instruction.Create(OpCodes.Ldarg_0));
canvasIL.InsertBefore(first, Instruction.Create(OpCodes.Ldc_I4_1));
canvasIL.InsertBefore(first, Instruction.Create(OpCodes.Stfld, canvas.Fields.Single(f => f.Name == "Native2DModeEnabled")));
var webkit = new ModuleReference("BD2WebKit");
web.ModuleReferences.Add(webkit);
foreach (var f in web.GetType("Vuplex.WebView.Internal.DefaultNativeWebViewPlugin").Methods.Where(m => m.IsPInvokeImpl))
    f.PInvokeInfo = new PInvokeInfo(PInvokeAttributes.CallConvCdecl, f.PInvokeInfo.EntryPoint, webkit);
WriteModule(web, destination);
Console.WriteLine("游戏的屏幕网页已接入 macOS WebKit。");

using var neoWeb = ModuleDefinition.ReadModule(Path.Combine(source, "Neo.Unity.WebView.dll"),
    new ReaderParameters { AssemblyResolver = resolver });
var neoView = neoWeb.GetType("Neo.Unity.WebView.VuplexWebViewImpl");
var neoEvents = neoView.Methods.Single(m => m.Name == "RegisterEvents");
var neoIL = neoEvents.Body.GetILProcessor();
var setView = neoEvents.Body.Instructions.Single(i => i.OpCode == OpCodes.Stfld &&
    i.Operand is FieldReference f && f.Name == "webView");
var afterView = setView.Next;
var macView = bridge.GetType("BD2WebKitView");
neoIL.InsertBefore(afterView, neoIL.Create(OpCodes.Ldarg_0));
neoIL.InsertBefore(afterView, neoIL.Create(OpCodes.Ldfld, neoView.Fields.Single(f => f.Name == "webView")));
neoIL.InsertBefore(afterView, neoIL.Create(OpCodes.Ldarg_0));
neoIL.InsertBefore(afterView, neoIL.Create(OpCodes.Ldfld, neoView.Fields.Single(f => f.Name == "schemes")));
neoIL.InsertBefore(afterView, neoIL.Create(OpCodes.Call, neoWeb.ImportReference(macView.Methods.Single(m => m.Name == "BindRegisteredSchemes"))));
var redact = neoWeb.ImportReference(macView.Methods.Single(m => m.Name == "RedactCallbackLog"));
foreach (var handler in neoView.Methods.Where(m => m.Name is "OnInternalUrlChanged" or "OnInternalLoadFailed" or "Dispatch")) {
    var log = handler.Body.GetILProcessor();
    foreach (var call in handler.Body.Instructions.Where(i => i.Operand is MethodReference f &&
                 f.DeclaringType.FullName == "Neo.Unity.NeoLogger" && f.Parameters.Count == 1 &&
                 f.Parameters[0].ParameterType.FullName == "System.String").ToArray())
        log.InsertBefore(call, log.Create(OpCodes.Call, redact));
}
WriteModule(neoWeb, destination);

var bundles = bridge.GetType("BD2LocalBundles");
using var catalog = ModuleDefinition.ReadModule(Path.Combine(source, "Unity.Addressables.dll"),
    new ReaderParameters { AssemblyResolver = resolver });
ResourceBindings.BindCatalog(catalog, bundles);
WriteModule(catalog, destination);
using var resources = ModuleDefinition.ReadModule(Path.Combine(source, "Unity.ResourceManager.dll"),
    new ReaderParameters { AssemblyResolver = resolver });
ResourceBindings.BindReader(resources, bundles);
WriteModule(resources, destination);
Console.WriteLine("已接入本地资源路径和 Metal 资源读取。");

static void WriteModule(ModuleDefinition assembly, string directory) {
    var target = Path.Combine(directory, assembly.Name);
    var temp = target + ".partial";
    assembly.Write(temp);
    File.Move(temp, target, true);
}
