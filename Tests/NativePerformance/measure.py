"""在隔离环境运行实际游戏，并将外部 PID 的 CPU 计数与真实原版标题的帧区间对齐。"""

import bisect
import ctypes as c
import json
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import sys
import time

from rate_results import read_rate_results


class Usage(c.Structure):
    _fields_ = [
        ("uuid", c.c_byte * 16),
        ("user", c.c_uint64),
        ("system", c.c_uint64),
        ("remaining", c.c_uint64 * 8),
    ]


system = c.CDLL("/usr/lib/libSystem.B.dylib")
system.mach_absolute_time.restype = c.c_uint64
libproc = c.CDLL("/usr/lib/libproc.dylib")
sandbox = c.CDLL("/usr/lib/libsandbox.1.dylib")
root = Path(sys.argv[1]).resolve()
plan = sys.argv[2] if len(sys.argv) > 2 else "foreground"
menu_screen = os.environ.get("BD2_BENCH_MENU_SCREEN") if plan == "rates" else None
monitor = os.environ.get("BD2_BENCH_MONITOR") if plan == "rates" else None
if monitor and not (monitor.isascii() and monitor.isdecimal() and 0 < int(monitor) <= 2147483647):
    sys.exit("BD2_BENCH_MONITOR 应为从 1 开始的 Unity 显示器编号")
if menu_screen and (menu_screen.count("/") != 1 or not all(menu_screen.split("/"))):
    sys.exit("BD2_BENCH_MENU_SCREEN 应为基线报告中的 stage/ui_signature")
requested_size = None
if len(sys.argv) > 3 and sys.argv[3]:
    parts = sys.argv[3].split("x")
    if len(parts) != 2 or not all(p.isascii() and p.isdecimal() and int(p) > 0 for p in parts):
        sys.exit("启动分辨率应为正整数宽x高，例如 1814x1360")
    requested_size = tuple(map(int, parts))
if plan not in (
    "foreground",
    "states",
    "minimized",
    "fullscreen",
    "rates",
    "thermal",
    "thermal-visible",
):
    sys.exit("未知采样模式")
user, tmp = root / "home", root / "tmp"
user.mkdir(mode=0o700)
tmp.mkdir(mode=0o700)
exe = root / "TitleBench.app/Contents/MacOS/UnityPlayer"
policy = root / "offline.sb"
policy.write_text("""(version 1)
(allow default)
(deny network-outbound network-inbound network-bind)
(deny file-read* file-write* (subpath (param "REAL_LIBRARY")))
""")
args = [
    "/usr/bin/sandbox-exec",
    "-D",
    "REAL_LIBRARY=" + str(Path.home() / "Library"),
    "-f",
    str(policy),
    str(exe),
    "-screen-fullscreen",
    "0",
    "-logFile",
    "/dev/null",
]
if requested_size:
    width, height = requested_size
    args.extend(["-screen-width", str(width), "-screen-height", str(height)])
if monitor:
    args.extend(["-monitor", monitor])
child = subprocess.Popen(
    args,
    cwd=exe.parent,
    env={
        **os.environ,
        "HOME": str(user),
        "CFFIXED_USER_HOME": str(user),
        "TMPDIR": str(tmp) + "/",
        "BD2_TITLE_BENCH": str(root),
        "BD2_TEST_RATES": "1" if plan == "rates" else "0",
        "BD2_BENCH_RESOLUTION": f"{requested_size[0]}x{requested_size[1]}" if requested_size else "",
        "BD2_BENCH_STATES": "1"
        if plan
        in ("states", "minimized", "fullscreen", "rates", "thermal", "thermal-visible")
        else "0",
    },
    stdin=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
    stdout=subprocess.DEVNULL,
    start_new_session=True,
)
samples = []
focus = None
rate_windows = []
focus_requests = 0
foreground_period = root / "foreground-period"
rate_foreground = False
rate_display = None
rate_geometry = None
started = time.monotonic()
controller = None
windows = {}
current_phase = None
phase_started = 0
phase_ticks = None
thermal = {}
contiguous = None
seen_rows = 0
next_check = 0


class Timebase(c.Structure):
    _fields_ = [("numer", c.c_uint32), ("denom", c.c_uint32)]


timebase = Timebase()
system.mach_timebase_info(c.byref(timebase))
tick_seconds = (timebase.numer / timebase.denom) * 1e-9


def window(action):
    text = subprocess.check_output(
        [str(root / "window-state"), str(child.pid), action], text=True
    ).strip()
    return text if text == "busy" else json.loads(text)


def capture_cpu():
    stat = Usage()
    if libproc.proc_pid_rusage(child.pid, 0, c.byref(stat)) != 0:
        return system.mach_absolute_time()
    tick = system.mach_absolute_time()
    samples.append((tick, stat.user + stat.system))
    return tick


def has_stable_title():
    path = root / "frames.tsv"
    if not path.exists():
        return False
    stable_title = 0
    for line in path.read_text().splitlines():
        fields = line.split("\t")
        if (
            len(fields) >= 22
            and fields[2:4] == ["agreement", "agreement"]
            and fields[8] == fields[10]
        ):
            return True
        if (
            len(fields) >= 22
            and fields[2:4] == ["title", "title"]
            and fields[8] == fields[10]
        ):
            stable_title += 1
    return stable_title >= 4


try:
    time.sleep(0.35)
    checks = {
        key: sandbox.sandbox_check(child.pid, key.encode(), 0)
        for key in ["network-outbound", "network-inbound", "network-bind"]
    }
    if any(value != 1 for value in checks.values()):
        raise RuntimeError("新进程没有按预期被阻断网络")
    print("正在测量断网游戏 PID", child.pid, flush=True)
    (root / "pid").write_text(str(child.pid))
    timeout = 345 if plan.startswith("thermal") else 110
    if plan == "rates":
        timeout = 240
    while child.poll() is None and time.monotonic() - started < timeout:
        capture_cpu()
        if plan == "rates":
            if time.monotonic() >= next_check and (root / "ready").exists():
                state = window("status")
                tick = system.mach_absolute_time()
                rate_windows.append({"ticks": tick, **state})
                foreground = state["active"] and state["onscreen"] and not state["hidden"] and not state["minimized"]
                if foreground != rate_foreground or (foreground and state["display_id"] != rate_display):
                    # 探针在采样两端核对同一段前台时间，系统先于 Unity 察觉的失焦也会触发重采。
                    if foreground:
                        pending = root / ".foreground-period"
                        pending.write_text(str(tick))
                        pending.replace(foreground_period)
                        if rate_geometry is None:
                            rate_geometry = window("geometry")
                    else:
                        foreground_period.unlink(missing_ok=True)
                    rate_foreground = foreground
                    rate_display = state["display_id"]
                if not state["hidden"] and not state["minimized"] and (
                    not state["active"] or not state["onscreen"] or (root / "needs-focus").exists()
                ):
                    focus = window("focus")
                    focus_requests += 1
                elif focus is None:
                    focus = state
                next_check = time.monotonic() + 0.75
        elif focus is None:
            if plan == "thermal-visible" and (root / "camera.txt").exists():
                focus = window("status")
                if focus["active"]:
                    controller = subprocess.Popen(
                        [str(root / "window-state"), str(child.pid), "hold-background"],
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                    )
            elif plan != "thermal-visible" and (root / "ready").exists():
                focus = window("focus")
        if plan.startswith("thermal") and time.monotonic() >= next_check:
            next_check = time.monotonic() + 0.5
            path = root / "frames.tsv"
            rows = path.read_text().splitlines() if path.exists() else []
            state_ok = True
            if len(rows) > seen_rows:
                observed = window("status")
                with (root / "thermal-window.jsonl").open("a") as trace:
                    trace.write(
                        json.dumps({"ticks": system.mach_absolute_time(), **observed})
                        + "\n"
                    )
                state_ok = (
                    observed["onscreen"]
                    and not observed["hidden"]
                    and not observed["minimized"]
                    and observed["active"] == (plan == "thermal")
                )
            for line in rows[seen_rows:]:
                f = line.split("\t")
                meta = dict(item.split("=", 1) for item in f[22:] if "=" in item)
                key = (f[2], f[4], f[5], meta.get("ui-start"))
                if (
                    f[2] != f[3]
                    or f[4:6] != f[6:8]
                    or int(f[10]) != (int(f[8]) if plan == "thermal" else 0)
                    or not state_ok
                    or not key[-1]
                    or key[-1] != meta.get("ui-end")
                ):
                    contiguous = None
                    continue
                start_tick, end_tick = map(int, f[:2])
                if (
                    contiguous is None
                    or contiguous["key"] != key
                    or (start_tick - contiguous["end_ticks"]) * tick_seconds > 1.5
                ):
                    contiguous = {"key": key, "start_ticks": start_tick}
                contiguous["end_ticks"] = end_tick
                contiguous["seconds"] = (
                    end_tick - contiguous["start_ticks"]
                ) * tick_seconds
                if contiguous["seconds"] > thermal.get("seconds", 0):
                    thermal = dict(contiguous)
            seen_rows = len(rows)
            if thermal.get("seconds", 0) >= 240:
                break
        if plan in ("states", "minimized", "fullscreen"):
            if current_phase is None and has_stable_title():
                current_phase = "foreground"
                phase_started = time.monotonic()
            if (
                current_phase
                and phase_ticks is None
                and time.monotonic() - phase_started >= 2.5
            ):
                state = window("status")
                geometry = window("geometry")
                phase_ticks = (capture_cpu(), time.monotonic(), state, geometry)
            if phase_ticks and time.monotonic() - phase_ticks[1] >= 8:
                tick_end = capture_cpu()
                windows[current_phase] = {
                    "start_ticks": phase_ticks[0],
                    "end_ticks": tick_end,
                    "seconds": time.monotonic() - phase_ticks[1],
                    "first_window": phase_ticks[2],
                    "last_window": window("status"),
                    "geometry": phase_ticks[3],
                    "end_geometry": window("geometry"),
                }
                phase_ticks = None
                if current_phase == "foreground" and plan == "fullscreen":
                    window("fullscreen")
                    current_phase = "fullscreen"
                elif current_phase == "fullscreen":
                    window("windowed")
                    current_phase = "restored"
                elif current_phase == "foreground" and plan == "minimized":
                    window("minimize")
                    current_phase = "minimized"
                elif current_phase == "minimized":
                    window("unminimize")
                    window("focus")
                    current_phase = "restored"
                elif current_phase == "foreground":
                    controller = subprocess.Popen(
                        [str(root / "window-state"), str(child.pid), "hold-background"],
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                    )
                    current_phase = "background"
                elif current_phase == "background":
                    window("hide")
                    current_phase = "hidden"
                elif current_phase == "hidden":
                    window("show")
                    if controller is not None:
                        controller.terminate()
                        controller.wait(timeout=5)
                        controller = None
                    window("focus")
                    current_phase = "restored"
                else:
                    break
                phase_started = time.monotonic()
        if plan == "rates" and ((root / "rates-done").is_file() or (root / "rates-error").is_file()):
            break
        if plan != "rates" and (root / "complete").is_file():
            break
        time.sleep(0.085)
finally:
    if controller is not None and controller.poll() is None:
        controller.terminate()
        controller.wait(timeout=5)
    if child.poll() is None:
        subprocess.run(
            [
                "/usr/bin/swift",
                "-e",
                "import AppKit;print(NSRunningApplication(processIdentifier:Int32(CommandLine.arguments.last!)!)?.terminate() ?? false)",
                str(child.pid),
            ],
            capture_output=True,
            timeout=8,
        )
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.terminate()
            child.wait(timeout=5)


sample_ticks = [tick for tick, _ in samples]


def cpu_at(t):
    i = bisect.bisect_left(sample_ticks, t)
    if i == 0 or i == len(sample_ticks):
        return None
    lo, hi = samples[i - 1], samples[i]
    return lo[1] + (hi[1] - lo[1]) * (t - lo[0]) / (hi[0] - lo[0])


blocks = []
for row in (
    (root / "frames.tsv").read_text().splitlines()
    if (root / "frames.tsv").exists()
    else []
):
    a = row.split("\t")
    start, end = map(int, a[:2])
    lo, hi = cpu_at(start), cpu_at(end)
    if lo is None or hi is None:
        continue
    frames, rendered, focused = map(int, a[8:11])
    seconds = float(a[11])
    block = {
        "start_ticks": start,
        "end_ticks": end,
        "stage": a[2],
        "end_stage": a[3],
        "w": int(a[4]),
        "h": int(a[5]),
        "same_size": a[4:6] == a[6:8],
        "focused_frames": focused,
        "frames": frames,
        "rendered_frames": rendered,
        "seconds": seconds,
        "fps": round(frames / seconds, 2),
        "render_fps": round(rendered / seconds, 2),
        "p50_ms": float(a[12]),
        "p95_ms": float(a[13]),
        "target_fps": int(a[14]),
        "vsync": int(a[15]),
        "interval": int(a[16]),
        "gpu_samples": int(a[17]),
        "gpu_ms": float(a[18]) if a[18] else None,
        "cpu_frame_samples": int(a[19]),
        "main_ms": float(a[20]) if a[20] else None,
        "render_ms": float(a[21]) if a[21] else None,
        "cpu_core_equivalents": round((hi - lo) / (end - start), 4),
        "ui_start": next((x[9:] for x in a[22:] if x.startswith("ui-start=")), None),
        "ui_end": next((x[7:] for x in a[22:] if x.startswith("ui-end=")), None),
        "camera_passes": [x for x in a[22:] if not x.startswith("ui-")],
    }
    blocks.append(block)
# 帧标记只在退出时写出，隐藏期间没有 Update 也能用外部时钟给出零帧结果。
marks = root / "frame-marks.bin"
if (windows or plan == "rates") and not marks.is_file():
    sys.exit("原生游戏没有在退出时写出帧标记")
if marks.is_file():
    events = list(struct.iter_unpack("<QB", marks.read_bytes()))
    for r in windows.values():
        start, end = r["start_ticks"], r["end_ticks"]
        lo, hi = cpu_at(start), cpu_at(end)
        if hi is None:
            requested_end = end
            # 最末一段结束时立即准备恢复窗口，最后一个 CPU 读数距边界通常不足 1ms。
            end = samples[-1][0]
            hi = samples[-1][1]
            r["end_ticks"] = end
            r["seconds"] *= (end - start) / (requested_end - start)
        flags = [flag for tick, flag in events if start <= tick < end]
        rendered = sum(bool(f & 2) for f in flags)
        r.update(
            cpu_core_equivalents=round((hi - lo) / (end - start), 4),
            frames=len(flags),
            focused_frames=sum(bool(f & 1) for f in flags),
            fps=round(len(flags) / r["seconds"], 2),
            rendered_frames=rendered,
            render_fps=round(rendered / r["seconds"], 2),
        )
summary = {
    "phases": windows,
    "thermal": thermal,
    "pid": child.pid,
    "system_network_denials": checks,
    "focus_request": focus,
    "exit": child.returncode,
    "blocks": blocks,
}
if plan == "rates":
    with (exe.parents[1] / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    summary["game"] = {"pc_build": info["CFBundleVersion"], "version": info["CFBundleShortVersionString"],
                       "port_revision": info.get("BD2PortRevision", 1)}
    summary["mach_tick_seconds"] = tick_seconds
    summary["rate_render_counter"] = "RenderPipelineManager.endCameraRendering"
    summary["requested_render_size"] = requested_size
    if menu_screen:
        summary["requested_menu_screen"] = menu_screen
    if monitor:
        summary["requested_monitor"] = int(monitor)
    summary["focus_requests"] = focus_requests
    summary["rate_windows"] = rate_windows
    summary["initial_rate_window"] = rate_geometry
    if (root / "rates-error").is_file():
        summary["rate_error"] = (root / "rates-error").read_text()
    elif (root / "rates-done").is_file():
        try:
            rate_samples = read_rate_results(root / "rates.tsv", tick_seconds, rate_windows, events, menu_screen=menu_screen)
            if requested_size and any((r["width"], r["height"]) != requested_size for r in rate_samples):
                raise ValueError(f"逐档实际渲染尺寸与指定的 {requested_size[0]}x{requested_size[1]} 不符")
            summary["rates"] = rate_samples
        except ValueError as error:
            summary["rate_error"] = str(error)
(root / "summary.json").write_text(
    json.dumps(summary, ensure_ascii=False, indent=2) + "\n"
)
if plan == "states" and set(windows) != {
    "foreground",
    "background",
    "hidden",
    "restored",
}:
    sys.exit("没有完成所有预定窗口状态")
if plan != "rates" and not any(
    b["stage"] == b["end_stage"]
    and b["same_size"]
    and (b["focused_frames"] == (0 if plan == "thermal-visible" else b["frames"]))
    for b in blocks
):
    sys.exit("未得到分辨率和场景稳定且全部帧有焦点的前台数据")
for name, phase in windows.items():
    expected = {
        "hidden": name == "hidden",
        "onscreen": name not in ("hidden", "minimized"),
        "minimized": name == "minimized",
    }
    if name != "minimized":
        expected["active"] = name in ("foreground", "restored", "fullscreen")
    for measured in (phase["first_window"], phase["last_window"]):
        if any(measured.get(k) != v for k, v in expected.items()):
            sys.exit(f"{name} 的实际窗口状态与预期不符")
    if name != "minimized" and phase["focused_frames"] != (
        phase["frames"] if name in ("foreground", "restored", "fullscreen") else 0
    ):
        sys.exit(f"{name} 的 Unity 实际焦点与窗口状态不符")
if plan == "fullscreen" and (
    set(windows) != {"foreground", "fullscreen", "restored"}
    or not windows["fullscreen"]["geometry"]["fullscreen"]
    or windows["restored"]["geometry"] != windows["foreground"]["geometry"]
):
    sys.exit("未验证真实全屏与窗口恢复")
if plan == "minimized" and set(windows) != {"foreground", "minimized", "restored"}:
    sys.exit("未完成最小化和恢复")
if plan.startswith("thermal") and thermal.get("seconds", 0) < 240:
    sys.exit("未取得连续四分钟的同场景、同控件和前台焦点区间")
if plan == "rates":
    if "rate_error" in summary:
        sys.exit(summary["rate_error"])
    if not (root / "rates-done").is_file():
        sys.exit("未完成逐档前台采样，请检查 rates.tsv 和 summary.json 的窗口记录")
    synthetic = root / "synthetic.tsv"
    if synthetic.exists() and not all(
        line.endswith("\tTrue") for line in synthetic.read_text().splitlines()[1:]
    ):
        sys.exit("合成显示条件中存在不符合预期的帧调度")
print(json.dumps(summary, ensure_ascii=False))
