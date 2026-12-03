"""用单调时钟、实际渲染帧和同一 PID 的窗口观测验收逐档数据。"""
import csv
import math


def read_rate_results(path, tick_seconds, windows, frame_marks, *, menu_screen=None):
    with path.open(encoding="utf-8", newline="") as stream:
        reader = csv.DictReader(stream, delimiter="\t")
        required = {"测试段", "start_ticks", "end_ticks", "焦点帧", "总帧", "渲染帧", "采样秒数",
                    "目标更新", "渲染间隔", "宽", "高", "显示Hz", "重采次数", "场景", "控件签名"}
        if not required.issubset(reader.fieldnames or []):
            raise ValueError("帧率结果缺少逐档实测字段，请用当前探针重新采样")
        rows = list(reader)
    names = ["公共设置30", "公共设置60", "公共设置120", "公共设置60", "标题内120改60后返回",
             "60帧_vSync0", "60帧_vSync2", "60帧_vSync0", "恢复标题"]
    if [row["测试段"] for row in rows] != names:
        raise ValueError("帧率采样段缺失、重复或顺序错误")

    results = []
    previous_end = 0
    public_screen = None
    for row in rows:
        name = row["测试段"]
        stage, ui = row["场景"], row["控件签名"]
        width, height, hz = int(row["宽"]), int(row["高"]), float(row["显示Hz"])
        start, end = int(row["start_ticks"]), int(row["end_ticks"])
        seconds = (end - start) * tick_seconds
        duration = 12 if name.startswith(("公共设置", "60帧_vSync")) else 3
        if start < previous_end or seconds < duration - 0.001 or not math.isclose(
            seconds, float(row["采样秒数"]), abs_tol=0.002
        ):
            raise ValueError(f"{name} 的连续采样时长无效")
        previous_end = end
        frames, focused, rendered = (int(row[field]) for field in ("总帧", "焦点帧", "渲染帧"))
        if focused != frames or not 0 < rendered <= frames:
            raise ValueError(f"{name} 的全焦点帧数或实际相机渲染计数无效")
        flags = [flag for tick, flag in frame_marks if start <= tick < end]
        if len(flags) != frames or not all(flag & 1 for flag in flags):
            raise ValueError(f"{name} 与 Unity 逐帧焦点标记不符")
        observations = [w for w in windows if start <= w["ticks"] <= end]
        if not observations or not all(w["active"] and w["onscreen"] and not w["hidden"] and not w["minimized"]
                                       for w in observations):
            raise ValueError(f"{name} 的 macOS 窗口未持续处于可见前台")
        displays = {w.get("display_id") for w in observations}
        if None in displays or 0 in displays:
            raise ValueError(f"{name} 缺少可核对的物理显示器记录")
        if len(displays) != 1:
            raise ValueError(f"{name} 的采样窗口跨越了物理显示器")
        display = displays.pop()
        if name.startswith("公共设置"):
            screen = (stage, ui, width, height, hz, display)
            if menu_screen and f"{stage}/{ui}" != menu_screen:
                raise ValueError(f"{name} 的标题画面与指定基线 {menu_screen} 不符")
            if not stage or not ui or (public_screen is not None and public_screen != screen):
                raise ValueError(f"{name} 的标题画面、控件、尺寸或显示器与首档不一致")
            public_screen = screen
        results.append(dict(name=name, seconds=seconds, frames=frames, focused_frames=focused,
                            rendered_frames=rendered, render_fps=rendered / seconds, update_fps=frames / seconds,
                            target_fps=int(row["目标更新"]), interval=int(row["渲染间隔"]),
                            stage=stage, ui_signature=ui, width=width, height=height, refresh_hz=hz, display_id=display,
                            retries=int(row["重采次数"]), window_checks=len(observations)))
    return results
