import 'package:flutter_test/flutter_test.dart';
import 'package:otter_kit/otter_kit.dart';

const _sampleFamilyJson = '''
{
  "schema": 1,
  "updated": "2026-12-13",
  "family": {
    "name": "水獭家族",
    "en": "Otter Family",
    "site": "https://otter.appshaw.cn/",
    "members": "https://otter.appshaw.cn/?from={from}#members",
    "library": "https://otter.oss-cn-beijing.aliyuncs.com/library/",
    "brand": "https://otter.oss-cn-beijing.aliyuncs.com/library/",
    "common": "https://otter.oss-cn-beijing.aliyuncs.com/library/common/",
    "expr": "https://otter.oss-cn-beijing.aliyuncs.com/library/expr/",
    "media": "https://otter.oss-cn-beijing.aliyuncs.com/library/{app}/media/",
    "data": "https://otter.oss-cn-beijing.aliyuncs.com/library/{app}/data/",
    "releases": {
      "cn": "https://otter.oss-cn-beijing.aliyuncs.com/library/release/{app}/v{version}/{file}",
      "global": "https://github.com/shawcode1994/otter-family-site/releases/download/{app}-v{version}/{file}",
      "page": "https://github.com/shawcode1994/otter-family-site/releases/tag/{app}-v{version}"
    }
  },
  "apps": {
    "otter-git": {
      "name": "水獭 Git",
      "en": "OtterGit",
      "from": "ottergit",
      "deploySite": true,
      "platforms": ["macos", "windows"],
      "site": "https://otter.appshaw.cn/otter-git/",
      "latest": "3.2.6",
      "download": {
        "version": "3.2.6",
        "files": {
          "macos": "OtterGit-macos-arm64.dmg"
        }
      },
      "changelog": [
        {"version": "3.2.6", "date": "2026-12-10", "zh": "新增短哈希列", "en": "Added short hash column"}
      ]
    },
    "otter-tools": {
      "name": "水獭工具",
      "en": "OtterTools",
      "from": "ottertools",
      "deploySite": true,
      "platforms": ["macos", "windows"],
      "site": "https://otter.appshaw.cn/otter-tools/",
      "latest": "3.2.4",
      "download": {
        "version": "3.2.4",
        "files": {
          "macos": "OtterTools-macos-arm64.dmg"
        }
      }
    },
    "otter-gametime": {
      "name": "水獭游时",
      "en": "GameTime",
      "from": "gametime",
      "deploySite": true,
      "platforms": ["ios", "android"],
      "site": "https://otter.appshaw.cn/otter-gametime/",
      "latest": "2.1.0",
      "download": {
        "version": "2.1.0",
        "files": {
          "android": "OtterGameTime-android.zip"
        }
      }
    },
    "otter-link": {
      "name": "水獭连接",
      "en": "OtterLink",
      "from": "otterlink",
      "hidden": true,
      "deploySite": false,
      "platforms": ["macos", "ios", "android"],
      "site": "https://shawcode1994.github.io/otter-link/",
      "latest": "2.0.7"
    },
    "otter-days": {
      "name": "水獭Days",
      "en": "OtterDays",
      "from": "otterdays",
      "hidden": true,
      "deploySite": false,
      "platforms": ["ios", "android"],
      "site": "https://otter.appshaw.cn/#otterdays",
      "latest": "0.1.0"
    }
  }
}
''';

void main() {
  tearDown(() {
    FamilyConfig.current.value = null;
    OtterExprStore.setHdAnim(false, clearCache: true);
  });

  test('v2 family.json 解析与 URL 辅助方法全部正确', () {
    final cfg = FamilyConfig.parse(_sampleFamilyJson)!;
    FamilyConfig.current.value = cfg;

    expect(cfg.libraryBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/');
    expect(cfg.exprBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/expr/');
    expect(cfg.commonBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/common/');
    expect(cfg.appBase('git'), 'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-git/');
    expect(
      cfg.appMediaBase('otter-gametime'),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-gametime/media/',
    );
    expect(
      cfg.appDataBase('gametime'),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-gametime/data/',
    );
    expect(
      cfg.releaseUrl('git', '3.2.6', file: 'OtterGit-macos-arm64.dmg'),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/release/otter-git/v3.2.6/OtterGit-macos-arm64.dmg',
    );
    expect(
      cfg.releaseUrl('git', '3.2.6', file: 'OtterGit-macos-arm64.dmg', global: true),
      'https://github.com/shawcode1994/otter-family-site/releases/download/otter-git-v3.2.6/OtterGit-macos-arm64.dmg',
    );
    expect(
      cfg.releaseUrl('otter-git', '3.2.6'),
      'https://github.com/shawcode1994/otter-family-site/releases/tag/otter-git-v3.2.6',
    );

    for (final id in ['git', 'tools', 'gametime', 'link', 'days']) {
      final short = cfg.app(id);
      final full = cfg.app('otter-$id');
      expect(short, isNotNull, reason: id);
      expect(full, isNotNull, reason: 'otter-$id');
      expect(short!.latest, full!.latest);
    }
    expect(cfg.app('otter-link')!.deploySite, isFalse);
    expect(cfg.app('otter-git')!.deploySite, isTrue);
  });

  test('OtterExprStore 与 OtterSplashStore 严格遵守 v2 路径契约', () {
    expect(
      OtterExprStore.stillAssetPath('happy'),
      'assets/otter/expr/still/270/happy.webp',
    );
    expect(
      OtterExprStore.remoteAnimUri('happy').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/expr/anim/270/happy.webp',
    );
    OtterExprStore.setHdAnim(true);
    expect(
      OtterExprStore.remoteAnimUri('happy').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/expr/anim/540/happy.webp',
    );

    expect(OtterSplashStore.stillAssetPath, 'assets/otter/brand/splash/dart.png');
    expect(OtterSplashStore.sysSplashAssetPath, 'assets/otter/brand/splash/sys.png');
    expect(
      OtterSplashStore.remoteAnimUri('git').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-git/splash/anim.mp4',
    );
    expect(
      OtterSplashStore.remoteStillUri('otter-tools').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-tools/splash/dart.png',
    );
  });

  test('schema 高于本包的配置不认', () {
    expect(FamilyConfig.parse('{"schema":${FamilyConfig.schema + 1}}'), isNull);
    expect(FamilyConfig.parse('[]'), isNull);
  });

  test('只提示已经能下载的版本；下载页是产品官网的下载区', () {
    final cfg = FamilyConfig.parse(
      '{"schema":1,"apps":{'
      '"a":{"site":"https://x/a/","latest":"3.0.0","download":{"version":"2.0.7"}},'
      '"b":{"site":"https://x/#b","latest":"3.0.0"}}}',
    )!;
    final a = cfg.app('a')!, b = cfg.app('b')!;
    expect(
      (a.available, a.hasUpdate('2.0.7'), a.downloadPage),
      ('2.0.7', false, 'https://x/a/#download'),
    );
    expect(
      (b.available, b.hasUpdate('2.0.7'), b.downloadPage),
      ('3.0.0', true, 'https://x/#b'),
    );
  });

  test('版本比较只看主.次.补丁', () {
    expect(compareVersions('3.0.10', '3.0.9'), greaterThan(0));
    expect(compareVersions('3.0.0+19', '3.0.0'), 0);
    expect(compareVersions('2.9', '3.0.0'), lessThan(0));
  });
}
