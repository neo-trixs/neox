#!/usr/bin/env python3
"""Compile the resume policy; no device or account interaction."""
import pathlib, re, subprocess, tempfile
root = pathlib.Path(__file__).resolve().parents[1]
# DYResumePolicy 已搬到 SwiftPM 包 Packages/NeoxCore（核心策略从 App 层下沉），
# 判据必须跟着搬，否则它读的是「策略还在 App 里」那个已经不存在的世界。
policy = (root / 'Packages/NeoxCore/Sources/NeoxCore/DYPlaybackPolicy.swift').read_text()
source = policy + '\n' + (root / 'neox/ShortVideoPlayer.swift').read_text()
m = re.search(r'enum DYResumePolicy \{.*?\n\}', source, re.S)
assert m, 'RED: resume policy is missing'
assert 'DYResumePolicy.shouldResumeAfterBackground(userPaused: userPaused)' in source, \
    'RED: resumeAfterBackground does not consult the user-paused intent'
swift = 'import Foundation\n' + m.group(0) + '''
precondition(DYResumePolicy.shouldResumeAfterBackground(userPaused: false))
precondition(!DYResumePolicy.shouldResumeAfterBackground(userPaused: true))
print("PASS resume policy: background interruption resumes, manual pause stays paused")
'''
scratch = pathlib.Path(tempfile.gettempdir())
with tempfile.TemporaryDirectory(prefix='resume-policy-', dir=scratch) as d:
    p = pathlib.Path(d)
    (p/'main.swift').write_text(swift)
    subprocess.run(['swiftc', str(p/'main.swift'), '-o', str(p/'test')], check=True)
    subprocess.run([str(p/'test')], check=True)
