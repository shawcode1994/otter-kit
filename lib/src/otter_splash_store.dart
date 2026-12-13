import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'family_config.dart';

/// 启动素材管理（v2 零遗留契约）。
///
/// - 包内静图兜底：`assets/otter/brand/splash/dart.png`
/// - 包内系统垫图：`assets/otter/brand/splash/sys.png`
/// - 远端启动视频：`library/<app>/splash/anim.mp4`（不进安装包，冷启动仅读本地缓存）
abstract final class OtterSplashStore {
  static const stillAssetPath = 'assets/otter/brand/splash/dart.png';
  static const sysSplashAssetPath = 'assets/otter/brand/splash/sys.png';

  static final Map<String, Future<File?>> _still = {};
  static final Map<String, Future<File?>> _anim = {};

  static String _appBase(String appId) {
    final cfg = FamilyConfig.current.value;
    if (cfg != null) return cfg.appBase(appId);
    return '${FamilyConfig.defaultLibraryBase}${FamilyConfig.normalizeAppId(appId)}/';
  }

  static Uri remoteStillUri(String appId) =>
      Uri.parse('${_appBase(appId)}splash/dart.png');

  static Uri remoteAnimUri(String appId) =>
      Uri.parse('${_appBase(appId)}splash/anim.mp4');

  static Future<Directory> _cacheRoot(String appId) async {
    final dir = await getApplicationSupportDirectory();
    final root = Directory(
      '${dir.path}/otter-splash/${FamilyConfig.normalizeAppId(appId)}',
    );
    if (!root.existsSync()) root.createSync(recursive: true);
    return root;
  }

  /// OSS / 缓存中的 `dart.png`；失败返回 null（界面回落 [stillAssetPath]）。
  static Future<File?> stillFile(String appId) {
    final id = FamilyConfig.normalizeAppId(appId);
    return _still.putIfAbsent(id, () => _fetch(id, 'dart.png'));
  }

  /// 仅返回本地已缓存的 `anim.mp4`；未命中立刻返回 null，不发起下载。
  static Future<File?> cachedAnimFile(String appId) async {
    if (kIsWeb) return null;
    try {
      final root = await _cacheRoot(appId);
      final dest = File('${root.path}/anim.mp4');
      if (dest.existsSync() && dest.lengthSync() > 512) return dest;
    } catch (_) {}
    return null;
  }

  /// OSS / 缓存中的 `anim.mp4`；会发起下载，冷启动请改用 [cachedAnimFile]。
  static Future<File?> animFile(String appId) {
    final id = FamilyConfig.normalizeAppId(appId);
    return _anim.putIfAbsent(id, () => _fetch(id, 'anim.mp4'));
  }

  /// 后台预热静图与启动视频，供下次冷启动播放。
  static void prefetch(String appId) {
    unawaited(animFile(appId));
    unawaited(stillFile(appId));
  }

  static Future<File?> _fetch(String appId, String name) async {
    if (kIsWeb) return null;
    try {
      final root = await _cacheRoot(appId);
      final dest = File('${root.path}/$name');
      final url = name == 'dart.png'
          ? remoteStillUri(appId)
          : remoteAnimUri(appId);
      final remoteLen = await _remoteLength(url);
      if (dest.existsSync() &&
          dest.lengthSync() > 512 &&
          (remoteLen == null || remoteLen == dest.lengthSync())) {
        return dest;
      }
      final r = await http.get(url).timeout(const Duration(seconds: 45));
      if (r.statusCode != 200) {
        debugPrint('[OtterSplashStore] $appId/$name → HTTP ${r.statusCode}');
        _drop(appId, name);
        return null;
      }
      await dest.parent.create(recursive: true);
      final tmp = '${dest.path}.part';
      await File(tmp).writeAsBytes(r.bodyBytes);
      await File(tmp).rename(dest.path);
      debugPrint('[OtterSplashStore] $appId/$name cached ${r.bodyBytes.length}B');
      return dest;
    } catch (e, st) {
      debugPrint('[OtterSplashStore] $appId/$name failed: $e');
      assert(() {
        debugPrint('$st');
        return true;
      }());
      _drop(appId, name);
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

  static void _drop(String appId, String name) {
    if (name.endsWith('.png')) {
      _still.remove(appId);
    } else {
      _anim.remove(appId);
    }
  }
}
