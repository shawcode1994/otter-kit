import 'package:flutter_test/flutter_test.dart';
import 'package:otter_kit/otter_kit.dart';

const _sampleFamilyJson = '''
{
  "schema": 1,
  "updated": "2027-01-01",
  "family": {
    "name": "水獭家族",
    "en": "Otter Family",
    "site": "https://otter.appshaw.cn/",
    "members": "https://otter.appshaw.cn/?from={from}#members",
    "library": "https://otter.oss-cn-beijing.aliyuncs.com/library/",
    "common": "https://otter.oss-cn-beijing.aliyuncs.com/library/common/",
    "expr": "https://otter.oss-cn-beijing.aliyuncs.com/library/common/expr/",
    "mediaRoot": "https://otter.oss-cn-beijing.aliyuncs.com/library/media/",
    "apps": "https://otter.oss-cn-beijing.aliyuncs.com/library/apps/",
    "media": "https://otter.oss-cn-beijing.aliyuncs.com/library/media/{app}/",
    "data": "https://otter.oss-cn-beijing.aliyuncs.com/library/apps/{app}/data/",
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
      "platforms": ["macos"],
      "site": "https://otter.appshaw.cn/otter-git/",
      "latest": "5.0.0",
      "download": {
        "version": "5.0.0",
        "files": {
          "macos": "OtterGit-macos-arm64.dmg"
        }
      },
      "changelog": [
        {"version": "5.0.0", "date": "2027-01-01", "zh": "家族 5.0 统一视觉", "en": "Unified 5.0 family release"}
      ]
    },
    "otter-gametime": {
      "name": "水獭游时",
      "en": "GameTime",
      "from": "gametime",
      "deploySite": true,
      "platforms": ["ios", "android"],
      "site": "https://otter.appshaw.cn/otter-gametime/",
      "latest": "5.0.0",
      "download": {
        "version": "5.0.0",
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
      "latest": "5.0.0"
    }
  }
}
''';

void main() {
  tearDown(() {
    FamilyConfig.current.value = null;
    OtterExprStore.clearMemoryCache();
    OtterExprStore.configure(version: 'v5');
    OtterSplashStore.configure(version: 'v5');
    OtterExprAnim.clear();
  });

  test('v5 四区 family.json 解析与 URL 辅助方法全部正确', () {
    final cfg = FamilyConfig.parse(_sampleFamilyJson)!;
    FamilyConfig.current.value = cfg;

    expect(cfg.libraryBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/');
    expect(cfg.commonBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/common/');
    expect(cfg.exprBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/common/expr/');
    expect(cfg.mediaBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/media/');
    expect(cfg.appsBase, 'https://otter.oss-cn-beijing.aliyuncs.com/library/apps/');
    expect(cfg.appBase('git'), 'https://otter.oss-cn-beijing.aliyuncs.com/library/apps/otter-git/');
    expect(
      cfg.appMediaBase('otter-gametime'),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/media/otter-gametime/',
    );
    expect(
      cfg.appDataBase('gametime'),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/apps/otter-gametime/data/',
    );
    expect(
      cfg.releaseUrl('git', '5.0.0', file: 'OtterGit-macos-arm64.dmg'),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/release/otter-git/v5.0.0/OtterGit-macos-arm64.dmg',
    );
    expect(
      cfg.releaseUrl('git', '5.0.0', file: 'OtterGit-macos-arm64.dmg', global: true),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/release/otter-git/v5.0.0/OtterGit-macos-arm64.dmg',
    );
    expect(
      cfg.releaseUrl('otter-git', '5.0.0'),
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

  test('OtterExprStore 与 OtterSplashStore 严格遵守 v5 四区路径与世代化开屏契约', () {
    expect(OtterExprStore.version, 'v5');
    expect(
      OtterExprStore.stillAssetPath('happy'),
      'assets/otter/expr/still/happy.webp',
    );
    expect(OtterExprStore.animSize, 540);
    expect(
      OtterExprStore.remoteAnimUri('happy').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/common/expr/anim/happy.webp',
    );
    expect(
      OtterExprStore.remoteStillUri('happy').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/common/expr/still/happy.webp',
    );

    expect(OtterSplashStore.version, 'v5');
    expect(OtterSplashStore.stillAssetPath, 'assets/otter/brand/splash/dart.png');
    expect(OtterSplashStore.sysSplashAssetPath, 'assets/otter/brand/splash/sys.png');
    expect(
      OtterSplashStore.remoteStillUri('otter-git').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/apps/otter-git/splash/dart.png',
    );
    expect(
      OtterSplashStore.remoteAnimUri('otter-git').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/apps/otter-git/splash/anim.mp4',
    );
    expect(
      OtterSplashStore.remoteStillUri('otter-link', filename: 'dart.jpg').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/apps/otter-link/splash/dart.jpg',
    );
    expect(
      OtterSplashStore.remoteAnimUri('otter-link', filename: 'mac_anim.mp4').toString(),
      'https://otter.oss-cn-beijing.aliyuncs.com/library/apps/otter-link/splash/mac_anim.mp4',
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
