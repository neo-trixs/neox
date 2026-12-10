#!/usr/bin/env python3
"""设置页：GuoDuo 同款图标行；精简后的条目位置与默认值。"""
import re, sys, pathlib
R = pathlib.Path(__file__).resolve().parent.parent / "neox"
s = (R / "DYSettingsScreen.swift").read_text()
feed = (R / "DYUpstreamFeedScreen.swift").read_text()
feed_model = (R / "DYFeedModel.swift").read_text()   # 横竖屏两个开关住在这里
classic = (R / "DYClassicFeedScreens.swift").read_text()
fails = []
def check(ok, msg):
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok: fails.append(msg)

check("struct DDSettingRow" in s and "RoundedRectangle(cornerRadius: 7, style: .continuous)" in s, "图标行与 GuoDuo 同款")
# 环境光改成按厂商默认运行（不给自由开关），设置页里应当已经没有它；
# 也就不能再留 ambientOn 这种「为删掉的开关留下的死绑定」
# 页脚那句说明里会提到「环境光」，判据要看的是「没有那个开关」
check('Toggle("环境光"' not in s, "环境光不再作为开关出现在设置页（按厂商默认运行）")
check("ambientOn" not in s, "设置页不该留 ambientOn 死绑定")
check("DYVideoAmbient" in (R / "DYVideoAmbient.swift").read_text()
      or any("DYVideoAmbient" in p.read_text() for p in R.glob("DYVideoAmbient*.swift")),
      "环境光的取值仍在（只是不给开关）")
for gone in ("刷新推荐", "不再推荐看过的视频", "Wi-Fi 省流量", "蜂窝数据省流量", "预缓存数量", "网页版 / 登录",
             "通知里显示会话名称", "onOpenWeb", "onRefresh", "DYSettingInfo"):
    check(gone not in s, f"已去掉：{gone}")
for gone in ("10 秒内重复弹幕去重", "用网页评论框发送", "点回复时自动弹出键盘",
             "边看边缓存", "清空看过记录", "高级设置", "private var advanced"):
    check(gone not in s, f"已去掉：{gone}")
# 关键词屏蔽留在设置（功能中心没有）；自动画中画已并入功能中心（去冗余），不再要求留在设置页
check('"按关键词屏蔽视频"' in s, "关键词屏蔽留在设置主页")
check('"离开应用自动画中画"' in (R / "Features/DYFeature.swift").read_text(),
      "自动画中画在功能中心登记")
check('@AppStorage("douyin_wide_landscape_v1") var landscapeWhenWide = false' in feed_model, "横屏只放横屏可开，默认关")
check('@AppStorage("douyin_portrait_mix_v1") var portraitMix = false' in feed_model, "70% 竖屏可开，默认关")
# iOS 16 兼容：项目统一 ddOnChange（双参）；两个 feed 页各一处
check(sum(src.count(".ddOnChange(of: feed.portraitMix) { _, _ in remixUpcoming() }")
          for src in (feed, classic)) == 2, "切换即重排")
for back in ('Toggle("横屏时只放横屏内容"', 'Toggle("竖屏时固定 70% 竖屏视频"', 'Toggle("应用内私信通知"'):
    check(back in s, f"加回：{back}")
sys.exit(1 if fails else 0)
