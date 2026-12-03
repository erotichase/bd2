"""逐档验收核对实际渲染计数、连续时长、焦点和标题画面。"""
import csv
from pathlib import Path
import tempfile
import unittest

from rate_results import read_rate_results


class RateResultTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "rates.tsv"
        self.windows, self.marks = [], []
        names = ["公共设置30", "公共设置60", "公共设置120", "公共设置60", "标题内120改60后返回",
                 "60帧_vSync0", "60帧_vSync2", "60帧_vSync0", "恢复标题"]
        with self.path.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.writer(stream, delimiter="\t")
            writer.writerow("测试段 start_ticks end_ticks 焦点帧 总帧 渲染帧 采样秒数 目标更新 渲染间隔 宽 高 显示Hz 重采次数 场景 控件签名".split())
            for i, name in enumerate(names):
                start = i * 20000
                seconds = 12 if name.startswith(("公共设置", "60帧_vSync")) else 3
                writer.writerow([name, start, start + seconds * 1000, 3, 3, 2, seconds, 30, 1, 960, 540, 120, 0,
                                 "title", "6-a8bf2dbe69d03de2"])
                self.windows.append(dict(ticks=start + 1000, active=True, onscreen=True, hidden=False, minimized=False, display_id=1))
                self.marks.extend((start + ms, 1) for ms in (500, 1500, 2500))

    def read(self, menu_screen=None):
        return read_rate_results(self.path, 0.001, self.windows, self.marks, menu_screen=menu_screen)

    def change_sample(self, name, **changes):
        with self.path.open(newline="", encoding="utf-8") as stream:
            rows = list(csv.DictReader(stream, delimiter="\t"))
        next(row for row in rows if row["测试段"] == name).update(changes)
        with self.path.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), delimiter="\t")
            writer.writeheader()
            writer.writerows(rows)

    def test_fps_uses_completed_renders_and_elapsed_time(self):
        self.assertAlmostEqual(self.read()[0]["render_fps"], 2 / 12)

    def test_short_public_sample_is_rejected(self):
        self.change_sample("公共设置30", end_ticks=3000, 采样秒数=3)
        with self.assertRaisesRegex(ValueError, "公共设置30.*时长"):
            self.read()

    def test_independent_frame_mark_rejects_partial_focus(self):
        tick, _ = self.marks[6]
        self.marks[6] = (tick, 0)
        with self.assertRaisesRegex(ValueError, "公共设置120"):
            self.read()

    def test_inactive_window_rejects_the_affected_rate(self):
        self.windows[1]["active"] = False
        with self.assertRaisesRegex(ValueError, "公共设置60"):
            self.read()

    def test_public_rates_require_the_same_title_screen(self):
        for stage, ui in (("agreement", "10-e4fc3e6898295ac8"), ("title", "5-abcdef")):
            with self.subTest(stage=stage, ui=ui):
                self.change_sample("公共设置120", 场景=stage, 控件签名=ui)
                with self.assertRaisesRegex(ValueError, "公共设置120.*标题画面"):
                    self.read()

    def test_consistent_screen_must_match_the_reference(self):
        with self.assertRaisesRegex(ValueError, "公共设置30.*指定基线"):
            self.read("agreement/10-e4fc3e6898295ac8")

    def test_same_refresh_rate_on_a_different_monitor_is_rejected(self):
        self.windows[2]["display_id"] = 2
        with self.assertRaisesRegex(ValueError, "公共设置120.*显示器"):
            self.read()

    def test_missing_monitor_observation_is_rejected(self):
        del self.windows[0]["display_id"]
        with self.assertRaisesRegex(ValueError, "公共设置30.*物理显示器"):
            self.read()


if __name__ == "__main__":
    unittest.main()
