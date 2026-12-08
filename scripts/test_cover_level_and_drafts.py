#!/usr/bin/env python3
"""Compile production DDPlayback (cover gate) and DYCommentDraftStore against stubs; no device/account."""
import os, pathlib, re, subprocess, tempfile
root = pathlib.Path(__file__).resolve().parents[1]
player = (root/'neox/ShortVideoPlayer.swift').read_text()
import sys
sys.path.insert(0, str(root / 'scripts'))
import gate_support  # noqa: E402  —— 按符号找文件，别按老路径找

_live_path, live = gate_support.require_symbol(r'(?:enum|struct) DYLivePlaybackGate\b')
pending = (root/'neox/DYCommentPending.swift').read_text().replace('import Foundation', '')
_pp_path, _pp_text = gate_support.require_symbol(r'enum DDPlaybackPauseReason\b')
playback = gate_support.block(_pp_text, 'enum DDPlaybackPauseReason',
                              '/// 抖音视频 CDN' if '/// 抖音视频 CDN' in _pp_text else None)
# 夹具需要 DDPlayback 本体：只给暂停原因枚举的话，测试里 DDPlayback.shared 直接找不到
_playback_class = gate_support.balanced_block(player, "final class DDPlayback {")
m = re.search(r'    static func apply\(appIsActive: Bool, command: DYLiveSceneCommand\) -> Bool \{.*?\n    \}\n', live, re.S)
if not m:
    # 换行/缩进变了也要能取到：退一步用花括号配平来切
    start = live.find('static func apply(appIsActive: Bool, command: DYLiveSceneCommand) -> Bool {')
    if start != -1:
        depth, i = 0, live.index('{', start)
        while i < len(live):
            if live[i] == '{': depth += 1
            elif live[i] == '}':
                depth -= 1
                if depth == 0:
                    class _M:  # 给下面 m[0] 用
                        def __init__(self, text): self._text = text
                        def __getitem__(self, _): return self._text
                    m = _M(live[start:i + 1])
                    break
            i += 1
assert m, 'live gate apply() not found'
apply = m[0]
assert 'coverLevel: coverLevel' in player, 'PlayerPage must register with its cover level'
assert 'DDPlayback.shared.isUncovered(level: coverLevel)' in player, 'foreground resume must honour cover level'
# DYListPlayer 已搬到 neox/DYListPlayer.swift：判据跟着符号走
_list_path, _list_text = gate_support.require_symbol(r'\.environment\(\\\.ddCoverLevel')
assert '.environment(\\.ddCoverLevel' in _list_text, 'DYListPlayer must publish its level'
swift = r'''
import Foundation
enum UIApplication { enum State { case active, background }; static let shared = Fake(); final class Fake { var applicationState = State.active } }
final class AVAudioSession { static func sharedInstance() -> AVAudioSession { .init() }; enum Category { case playback }; enum Mode { case moviePlayback }
  struct Opt: OptionSet { let rawValue: Int; static let notifyOthersOnDeactivation = Opt(rawValue: 1) }
  struct CategoryOptions: OptionSet { let rawValue: Int; static let mixWithOthers = CategoryOptions(rawValue: 1) }
  func setCategory(_ c: Category, mode: Mode, options: CategoryOptions = []) throws {}; func setActive(_ a: Bool, options: Opt = []) throws {} }
enum DYLaunchMute { static var sessionOptions: AVAudioSession.CategoryOptions { [] } }
@MainActor enum DDAudioKeepAlive { static func release() {}; static func start() {} }
enum DDAudioSessionGuard { static func allowDeactivate(_ body: () -> Void) { body() } }
@MainActor final class DDAudioEngineHub { static let shared = DDAudioEngineHub(); func pauseAll() {} }
enum DYLiveSceneCommand { case none, pause, resume }
struct DYImageXUploadResult: Equatable {}
struct DYCommentImageDraft: Equatable {}
struct DYComment {}
enum DYLivePlaybackGate {
''' + apply + '''}
''' + playback + _playback_class + pending + r'''
@main struct T { @MainActor static func main() {
  var fails = 0
  func check(_ b: Bool, _ n: String) { print((b ? "PASS " : "FAIL ") + n); if !b { fails += 1 } }
  let pb = DDPlayback.shared
  var home = 0, msgVideo = 0, homeStarted = 0, msgStarted = 0
  pb.register(UUID(), stop: { home += 1 }, start: { homeStarted += 1 })
  pb.pauseAll(reason: .cover)                      // 打开信息页
  check(home == 1, "home video pauses under the messages cover")
  let level = pb.coverDepth
  let vid = UUID()
  pb.register(vid, stop: { msgVideo += 1 }, start: { msgStarted += 1 }, coverLevel: level)
  check(msgVideo == 0, "video opened from messages is not paused at registration (was the 12-33 s start)")
  pb.pauseAll()                                    // 切后台
  UIApplication.shared.applicationState = .background
  pb.resumeAll()
  UIApplication.shared.applicationState = .active
  check(msgStarted == 1 && homeStarted == 0, "returning from background resumes the top video, not the covered home")
  pb.unregister(vid)
  pb.releaseCover()                                // 关掉信息页
  check(homeStarted == 1, "closing messages resumes home")
  let late = UUID(); var lateStops = 0
  pb.pauseAll(reason: .cover)
  pb.register(late, stop: { lateStops += 1 }, start: {})
  check(lateStops == 1, "a level-0 page registered under a cover is still paused")
  pb.releaseCover()

  let d = UserDefaults(suiteName: "drafts-\(UUID().uuidString)")!
  let k = DYCommentDraftStore.id("a1", top: nil, to: nil), r = DYCommentDraftStore.id("a1", top: "111", to: "222")
  DYCommentDraftStore.save(k, text: "hello", defaults: d); DYCommentDraftStore.save(r, text: "reply", defaults: d)
  check(DYCommentDraftStore.load(k, defaults: d) == "hello" && DYCommentDraftStore.load(r, defaults: d) == "reply", "drafts are kept per video and reply target")
  check(DYCommentDraftStore.load(k, now: Date().addingTimeInterval(4 * 86_400), defaults: d) == nil, "drafts expire after 3 days")
  DYCommentDraftStore.save(k, text: "  ", defaults: d)
  check(DYCommentDraftStore.load(k, defaults: d) == nil, "clearing the input deletes the draft")
  for i in 0..<60 { DYCommentDraftStore.save("v\(i)", text: "t", now: Date().addingTimeInterval(Double(i)), defaults: d) }
  check(DYCommentDraftStore.load("v0", defaults: d) == nil && DYCommentDraftStore.load("v59", now: Date().addingTimeInterval(60), defaults: d) == "t", "capacity keeps the newest 50")
  print("checks failures=\(fails)"); if fails > 0 { exit(1) }
} }
'''
with tempfile.TemporaryDirectory(prefix='cover-level-', dir=os.environ.get('TMPDIR')) as t:
    p = pathlib.Path(t); (p/'main.swift').write_text(swift)
    subprocess.run(['swiftc', '-parse-as-library', str(p/'main.swift'), '-o', str(p/'t')], check=True)
    raise SystemExit(subprocess.run([str(p/'t')]).returncode)
