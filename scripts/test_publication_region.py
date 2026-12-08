#!/usr/bin/env python3
"""Compile production region code and execute bounded mock transport + JS/model tests."""
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from test_video_metadata import map_one, SOURCE
ROOT = Path(__file__).resolve().parents[1]

class PublicationRegionTests(unittest.TestCase):
    def test_production_region_mapping_and_client(self):
        with tempfile.TemporaryDirectory(prefix='douduo-region-') as tmp:
            tmp = Path(tmp)
            exe = tmp / 'RegionTests'
            shutil.copy2(ROOT/'neox/DouyinPublicationRegions.json', tmp/'DouyinPublicationRegions.json')
            subprocess.run(['swiftc', '-swift-version', '5', '-parse-as-library',
                str(ROOT/'neox/DYPublicationRegion.swift'), str(ROOT/'neox/DYPublicationRegionClient.swift'),
                str(ROOT/'scripts/fixtures/publication-region-tests.swift'), '-o', str(exe)], check=True, timeout=120)
            subprocess.run([str(exe), str(ROOT/'neox/DouyinPublicationRegions.json'), str(tmp/'cache.json')], check=True, timeout=60)

    def test_shared_mapper_and_legacy_model(self):
        raw = dict(aweme_id='123', desc='公开作品', video={}, author={'nickname':'sample'}, statistics={},
                   city=440300, region='CN', create_time=1700000000)
        mapped = map_one(raw)
        self.assertEqual(mapped['publicationCityCode'], '440300')
        self.assertEqual(mapped['publicationCountry'], 'CN')
        raw['region'] = {'unexpected':'object'}
        self.assertEqual(map_one(raw)['publicationCountry'], '?', 'malformed country fails closed')
        raw.pop('city'); raw.pop('region')
        raw['author']['city'] = '110100'
        raw['poi_info'] = {'city_code':'310100'}
        missing = map_one(raw)
        self.assertIsNone(missing['publicationCityCode'], 'never infer from author or POI')
        model_src = "\n".join((ROOT / p).read_text() for p in (
            "neox/Models/DYAweme.swift", "neox/DYFeedModels.swift"))
        model = model_src.split('struct DYAweme:', 1)[1].split('/// 点赞/收藏的结果', 1)[0]
        harness = '''
import Foundation
struct DYAweme:''' + model + '''
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let old = try JSONDecoder().decode(DYAweme.self, from: data)
precondition(old.publicationCityCode == nil && old.publicationCountry == nil)
precondition(old.publishedAt == 1700000000)
print("PASS old sessions preserve metadata and decode missing regions")
'''
        missing.pop('publicationCityCode'); missing.pop('publicationCountry')
        with tempfile.TemporaryDirectory(prefix='douduo-region-model-') as tmp:
            tmp = Path(tmp)
            # 模型文件里带 import NeoxCore（包里），单文件编译时去掉；亲和度计算另有包内判据
            (tmp/'main.swift').write_text(harness.replace("import NeoxCore\n", ""))
            (tmp/'item.json').write_text(json.dumps(missing))
            subprocess.run(['swiftc',str(tmp/'main.swift'),'-o',str(tmp/'test')],check=True,timeout=120)
            subprocess.run([str(tmp/'test'),str(tmp/'item.json')],check=True,timeout=30)

    def test_default_display_and_upstream_integration(self):
        settings = (ROOT/'neox/DYSettingsScreen.swift').read_text()
        self.assertNotIn('显示国内发布地', settings)
        view = (ROOT/'neox/DYWorkMetadataText.swift').read_text()
        self.assertIn('guard place == nil',view)
        self.assertNotIn('@AppStorage',view)
        self.assertIn('DYPublicationRegionClient.shared.cached(item.id)',view)
        self.assertIn('guard !Task.isCancelled',view)
        self.assertIn('recovered?.id == item.id',view)
        self.assertIn('resolved: stored != nil || cached != nil',view)
        host = (ROOT/'neox/DYRecommendFeedHost.swift').read_text()
        self.assertIn('ahead.prefix(2)',host)
        self.assertIn('DYPublicationRegionClient.shared.prefetch(regionIDs)',host)
        # 作品元信息两处调用点搬到了 DYVideoPages.swift（信息流页只留一处），按现在的家在数
        pages = (ROOT / "neox/DYVideoPages.swift").read_text()
        self.assertEqual(pages.count('DYWorkMetadataText(item: item, active: isCurrent)'), 2)
        self.assertIn('DYWorkMetadataText(item: aweme, active: true)',(ROOT/'neox/DouyinExpandableTitle.swift').read_text())
        # 只确认版本号键存在且是 x.y 或 x.y.z（带不带引号都行），不写死某个版本，升版本时不用再改这条
        import re
        self.assertRegex((ROOT/'project.yml').read_text(), r'MARKETING_VERSION:\s*"?\d+\.\d+(\.\d+)?"?')

if __name__ == '__main__': unittest.main()
