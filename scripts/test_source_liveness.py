#!/usr/bin/env python3
"""判据：上架的数据源必须有「实测能取到数据」的证据，而且不能过期。

用户口径（原话）：「数据源要真是检测过可以加载播放数据才能加入」。
所以这条判据不联网，只做两件事：
  1. `DYSourcePolicy.live` 里的每个源，在 config/source-probes.json 里都要有 ok 记录，
     且 verifiedAt 在 30 天内；
  2. 证据通过了却没上架的源也要报出来 —— 说明清单和证据已经脱节。

真正的实测由 scripts/probe_sources.py --online 做（会真的发请求），
这条判据只保证「没有证据的东西不会被放上架」。

Run: python3 scripts/test_source_liveness.py
"""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load_prober():
    spec = importlib.util.spec_from_file_location("neox_probe_sources", ROOT / "scripts/probe_sources.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def check_seed_feed() -> list[str]:
    """包内种子不许「只剩被下架的源」：全新安装没有缓存时，那就是一个空页面。

    这条是单元测试 testBundledFeedLoads 红掉之后补的 —— 那次包内 57 条全是
    ikanbot / sorani / archive，而三家都不在放行名单里，等于包内数据一条都用不了。
    """
    import subprocess
    proc = subprocess.run([sys.executable, str(ROOT / "scripts/build_seed_feed.py"), "--check"],
                          capture_output=True, text=True)
    if proc.returncode == 0:
        return []
    return [line.strip("  ✗") for line in proc.stdout.splitlines() if line.strip().startswith("✗")]


def main() -> int:
    prober = load_prober()
    try:
        code = prober.run_check()
    except Exception as error:                       # noqa: BLE001 - 判据要把原因说出来
        print(f"源实测证据：判据自己跑挂了 → {type(error).__name__}: {error}")
        return 1
    if code != 0:
        return code
    problems = check_seed_feed()
    for problem in problems:
        print("  ✗ " + problem)
    if problems:
        print(f"包内种子：{len(problems)} 个问题")
        return 1
    print("包内种子与放行名单一致（全新安装不会是空页面）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
