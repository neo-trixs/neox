#!/usr/bin/env python3
"""DYCancellable：取消语义的三条纪律（Telegram Disposable 的判据）。

1. 幂等：dispose() 调多次，结果一致、不崩。
2. 迟挂即取消：dispose 之后 attach 的任务立刻被 cancel（返回 false），不会偷偷跑起来。
3. 自动摘挂：任务结束后自己从集合里消失，count 不涨。
4. 收口：源码里单一锁保护、dispose 必须 cancel 全部并清空。
"""
import pathlib, re

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = (ROOT / "neox" / "Core" / "DYCancellable.swift").read_text(encoding="utf-8")

# 逻辑镜像
class Cancellable:
    def __init__(self):
        self.tasks, self.disposed, self.cancelled = {}, False, []
    def attach(self, tid):
        if self.disposed:
            self.cancelled.append(tid); return False
        self.tasks[tid] = True; return True
    def finish(self, tid):
        self.tasks.pop(tid, None)
    def dispose(self):
        self.disposed = True
        ids = list(self.tasks); self.tasks.clear()
        self.cancelled.extend(ids)

c = Cancellable()
assert c.attach("a") is True
c.dispose(); c.dispose(); c.dispose()          # 1. 幂等
assert c.disposed and c.tasks == {} and c.cancelled == ["a"]
assert c.attach("b") is False                   # 2. 迟挂即取消
assert c.cancelled == ["a", "b"], c.cancelled

c2 = Cancellable()
c2.attach("x"); c2.attach("y")
c2.finish("x")                                  # 3. 自动摘挂
assert list(c2.tasks) == ["y"], c2.tasks

# 4. 源码判据
assert SRC.count("NSLock()") == 1, "只用一把锁（多把锁就是两套状态）"
assert "func dispose()" in SRC and "task.cancel()" in SRC, "dispose 必须 cancel 全部"
assert "tasks.removeAll()" in SRC, "dispose 要清空集合，避免泄漏"
assert "if disposed {" in SRC and "task.cancel()" in SRC, "dispose 后 attach 要立刻取消"
assert "self?.detach(id)" in SRC, "任务结束要自动摘挂"
for banned in ["import SwiftUI", "import UIKit", "import Combine"]:
    code = "\n".join(l for l in SRC.split("\n") if not l.strip().startswith("//"))
    assert banned not in code, "取消语义不许依赖 %s" % banned

print("ok cancellable")
