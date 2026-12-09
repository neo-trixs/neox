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


def main() -> int:
    prober = load_prober()
    try:
        code = prober.run_check()
    except Exception as error:                       # noqa: BLE001 - 判据要把原因说出来
        print(f"源实测证据：判据自己跑挂了 → {type(error).__name__}: {error}")
        return 1
    return code


if __name__ == "__main__":
    sys.exit(main())
