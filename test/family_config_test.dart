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
      "global": "https://otter.oss-cn-beijing.aliyuncs.com/library/release/{app}/v{version}/{file}",
      "page": "https://otter.appshaw.cn/{app}/#download"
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
    }
  }
}
''';

void main() {
  tearDown(() {
    FamilyConfig.current.value = null;
    OtterExprStore.clearMemoryCache();
    OtterExprAnim.clear();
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
      'https://otter.oss-cn-beijing.aliyuncs.com/library/release/otter-git/v3.2.6/OtterGit-macos-arm64.dmg',
    );
    expect(
      cfg.releaseUrl('otter-git', '3.2.6'),
      'https://otter.appshaw.cn/otter-git/#download',
    );

    for (final id in ['git', 'gametime', 'link']) {
      final short = cfg.app(id);
      final full = cfg.app('otter-$id');
      expect(short, isNotNull, reason: id);
      expect(full, isNotNull, reason: 'otter-$id');
      expect(short!.latest, full!.latest);
    }
    expect(cfg.app('otter-link')!.deploySite, isFalse);
    expect(cfg.app('otter-git')!.deploySite, isTrue);
  });

  test('OtterExprStore 与 OtterSplashStore 严格遵守 v4 扁平路径与零闪开屏视频契约', () {
    expect(
      OtterExprStore.stillAssetPath('happy'),
      'assets/otter/expr/still/happy.webp',
    );
    expect(OtterExprStore.animSize, 540);
    expect(
      OtterExprStore.remoteAnimUri('happy').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/expr/anim/happy.webp',
    );
    expect(
      OtterExprStore.remoteStillUri('happy').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/expr/still/happy.webp',
    );

    expect(OtterSplashStore.stillAssetPath, 'assets/otter/brand/splash/dart.png');
    expect(OtterSplashStore.sysSplashAssetPath, 'assets/otter/brand/splash/sys.png');
    expect(
      OtterSplashStore.remoteStillUri('otter-git').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-git/splash/dart.png',
    );
    expect(
      OtterSplashStore.remoteAnimUri('otter-git').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-git/splash/anim.mp4',
    );
    expect(
      OtterSplashStore.remoteStillUri('otter-link', filename: 'dart.jpg').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-link/splash/dart.jpg',
    );
    expect(
      OtterSplashStore.remoteAnimUri('otter-link', filename: 'mac_anim.mp4').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/otter-link/splash/mac_anim.mp4',
    );
    expect(
      () => OtterSplashStore.remoteAnimUri('otter-link', filename: '../bad.mp4'),
      throwsArgumentError,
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
