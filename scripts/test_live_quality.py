#!/usr/bin/env python3
"""上游 v1.3.10 的直播清晰度选择必须留在这次集成里。

私人仓库的 DYLiveSourcePlan 不进入公开贡献。本测试锁住仍在使用的
FLV 优先顺序、全局清晰度偏好和菜单绑定。不连网，也不创建播放器。

Run: python3 scripts/test_live_quality.py -v
"""
import unittest
from pathlib import Path
import sys
sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parents[1] / "scripts"))
import gate_support  # 符号搬家：按符号找文件

ROOT = Path(__file__).resolve().parents[1]
# 直播模块被拆成三个文件（feed / 模型 / 房间页）：判据看的是「直播模块里这些接线还在」
SOURCE = "\n".join((ROOT / p).read_text() for p in (
    "neox/DYLiveFeed.swift", "neox/DYLiveModel.swift", "neox/DYLiveModels.swift",
    "neox/DYLiveRoomPage.swift"))


class UpstreamLiveQualityTests(unittest.TestCase):
    def test_upstream_quality_selection_stays(self):
        self.assertNotIn("enum DYLiveSourcePlan", SOURCE)
        self.assertNotIn("func selectQuality", SOURCE)
        _lm_path, _lm_text = gate_support.require_symbol(r'douyin_live_quality_v1')
        self.assertIn('UserDefaults.standard.string(forKey: "douyin_live_quality_v1")', _lm_text)
        self.assertIn('UserDefaults.standard.set(q, forKey: "douyin_live_quality_v1")', _lm_text)
        self.assertIn("func setQuality(_ q: String?)", SOURCE)
        self.assertIn('["ORIGION": "原画", "FULL_HD1": "蓝光", "HD1": "超清", "SD1": "高清", "SD2": "标清"]', SOURCE)
        self.assertIn("for isFLV in [true, false]", SOURCE)
        self.assertIn('let keys = ["HD1", def ?? "", "FULL_HD1", "SD1", "SD2"]', SOURCE)
        menu = SOURCE.split('Menu("清晰度"', 1)[1].split(".accessibilityIdentifier(\"live.room.quality\")", 1)[0]
        self.assertIn("model.setQuality", menu)
        self.assertIn("model.qualityOptions", menu)
        self.assertIn("DYLiveModel.qualityName", menu)
        playback = SOURCE.split("func suspendForBackground()", 1)[1].split("func backToFeatured", 1)[0]
        self.assertNotIn("setQuality", playback)
        self.assertNotIn("qualityOptions", playback)

    def test_short_video_playback_prefs_live_in_settings(self):
        # 用户口径改了：听书模式 / 静音 / 自动连播 / 铺满 都是「一次设定、长期生效」的偏好，
        # 只住在设置页。以前它们在播放页「更多」里，同一条视频看的时候突然弹一排开关。
        settings = (ROOT / "neox/DYSettingsScreen.swift").read_text()
        for key, identifier in (("douyin_bg_play_v1", "settings.bgplay"),
                                ("douyin_muted_v1", "settings.muted"),
                                ("douyin_autoplay_v1", "settings.autonext")):
            self.assertIn(f'@AppStorage("{key}")', settings, f"设置页没有 {key} 的开关")
            self.assertIn(f'accessibilityIdentifier("{identifier}")', settings,
                          f"设置页的 {identifier} 没有可测标识")
        # 播放页不再重复画（同一个键两个入口 = 两处各说一套）
        for path in ("neox/DYVideoPages.swift", "neox/DYClassicFeedScreens.swift"):
            text = (ROOT / path).read_text()
            self.assertNotIn('Label("听书模式（后台播放）"', text,
                             f"{path} 还在播放页重复画听书模式（现在只住设置页）")
            self.assertNotIn('Label("静音", systemImage: "speaker.slash")', text,
                             f"{path} 还在播放页重复画静音")
        # 直播的后台声音是另一件事：开关在直播间里，命名不许混
        _room_path, _room_text = gate_support.require_symbol(r"struct DYLiveRoomPage\b")
        self.assertIn('Toggle("后台播放"', _room_text)
        self.assertNotIn("听书", _room_text)
        _bg2_path, _bg2_text = gate_support.require_symbol(r'douyin_live_background_sound_v1')
        self.assertIn("douyin_live_background_sound_v1", _bg2_text)


if __name__ == "__main__":
    unittest.main()
