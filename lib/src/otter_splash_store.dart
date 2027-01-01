import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'family_config.dart';

/// 启动素材管理（v4 纯静帧开屏契约，已移除 anim.mp4 视频下载）。
///
/// - 包内静图兜底：`assets/otter/brand/splash/dart.png`
/// - 包内系统垫图：`assets/otter/brand/splash/sys.png`
/// - 远端静图更新：`library/<app>/splash/dart.png`（可选后台预热，冷启动 0 网络）
abstract final class OtterSplashStore {
  static const stillAssetPath = 'assets/otter/brand/splash/dart.png';
  static const sysSplashAssetPath = 'assets/otter/brand/splash/sys.png';

  static final Map<String, Future<File?>> _still = {};

  static String _appBase(String appId) {
    final cfg = FamilyConfig.current.value;
    if (cfg != null) return cfg.appBase(appId);
    return '${FamilyConfig.defaultLibraryBase}${FamilyConfig.normalizeAppId(appId)}/';
  }

  static Uri remoteStillUri(String appId) =>
      Uri.parse('${_appBase(appId)}splash/dart.png');

  static Future<Directory> _cacheRoot(String appId) async {
    final dir = await getApplicationSupportDirectory();
    final root = Directory(
      '${dir.path}/otter-splash/${FamilyConfig.normalizeAppId(appId)}',
    );
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  /// OSS / 缓存中的 `dart.png`；失败返回 null（界面回落 [stillAssetPath]）。
  static Future<File?> stillFile(String appId) {
    final id = FamilyConfig.normalizeAppId(appId);
    return _still.putIfAbsent(id, () => _fetchStill(id));
  }

  /// 后台预热静图，供下次冷启动使用。
  static void prefetch(String appId) {
    unawaited(stillFile(appId));
  }

  static Future<File?> _fetchStill(String appId) async {
    if (kIsWeb) return null;
    try {
      final root = await _cacheRoot(appId);
      final dest = File('${root.path}/dart.png');
      final url = remoteStillUri(appId);
      final remoteLen = await _remoteLength(url);
      if (await dest.exists() &&
          await dest.length() > 512 &&
          (remoteLen == null || remoteLen == await dest.length())) {
        return dest;
      }
      final r = await http.get(url).timeout(const Duration(seconds: 45));
      if (r.statusCode != 200) {
        debugPrint('[OtterSplashStore] $appId/dart.png → HTTP ${r.statusCode}');
        _still.remove(appId);
        return null;
      }
      await dest.parent.create(recursive: true);
      final tmp = '${dest.path}.part';
      await File(tmp).writeAsBytes(r.bodyBytes);
      await File(tmp).rename(dest.path);
      debugPrint('[OtterSplashStore] $appId/dart.png cached ${r.bodyBytes.length}B');
      return dest;
    } catch (e, st) {
      debugPrint('[OtterSplashStore] $appId/dart.png failed: $e');
      assert(() {
        debugPrint('$st');
        return true;
      }());
      _still.remove(appId);
      return null;
    }
  }

  static Future<int?> _remoteLength(Uri url) async {
    try {
      final r = await http.head(url).timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return null;
      return int.tryParse(r.headers['content-length'] ?? '');
    } catch (_) {
      return null;
    }
  }
}
