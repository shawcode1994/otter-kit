import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'family_config.dart';

/// 启动素材管理（v5 四区世代化缓存 + 零闪开屏仪式）。
///
/// - 包内静图兜底：`assets/otter/brand/splash/dart.png`（可通过 `filename` 覆盖，如 `mac.jpg` / `dart.jpg`）
/// - 包内系统垫图：`assets/otter/brand/splash/sys.png`
/// - 远端静图 / 视频：`library/apps/<app>/splash/<filename>`（冷启动 0 网络；首帧后后台预热）
/// - 本地缓存路径：`<appSupport>/otter-splash/<version>/<appId>/`（自动清理无版本旧目录与其他旧世代目录）
abstract final class OtterSplashStore {
  static const stillAssetPath = 'assets/otter/brand/splash/dart.png';
  static const sysSplashAssetPath = 'assets/otter/brand/splash/sys.png';
  static const defaultStillFilename = 'dart.png';
  static const defaultAnimFilename = 'anim.mp4';
  static const _minValidBytes = 512;

  static String _version = 'v5';
  static String get version => _version;

  static final Set<String> _prunedRoots = {};
  static final Map<String, Future<File?>> _inflight = {};

  /// App 启动时可选配置缓存世代名（默认 `v5`），切换世代会清理内存任务与已记录修剪标记。
  static void configure({required String version}) {
    _version = version;
    _prunedRoots.clear();
    _inflight.clear();
  }

  static String _validateFilename(String filename) {
    if (filename.isEmpty ||
        filename.contains('/') ||
        filename.contains(r'\') ||
        filename.contains('..')) {
      throw ArgumentError.value(filename, 'filename', '必须是单层合法文件名');
    }
    return filename;
  }

  static String _appBase(String appId) {
    final cfg = FamilyConfig.current.value;
    if (cfg != null) return cfg.appBase(appId);
    return '${FamilyConfig.defaultLibraryBase}apps/${FamilyConfig.normalizeAppId(appId)}/';
  }

  static String bundledAnimAssetPath([String filename = defaultAnimFilename]) =>
      'assets/otter/brand/splash/${_validateFilename(filename)}';

  static Uri remoteStillUri(
    String appId, {
    String filename = defaultStillFilename,
  }) =>
      Uri.parse('${_appBase(appId)}splash/${_validateFilename(filename)}');

  static Uri remoteAnimUri(
    String appId, {
    String filename = defaultAnimFilename,
  }) =>
      Uri.parse('${_appBase(appId)}splash/${_validateFilename(filename)}');

  /// 计算世代化缓存目录路径（`<supportDir>/otter-splash/<version>/<appId>`）。
  @visibleForTesting
  static String cachePathFor(Directory supportDir, String appId) =>
      '${supportDir.path}/otter-splash/$_version/${FamilyConfig.normalizeAppId(appId)}';

  /// 清理 `otter-splash/` 下所有旧无版本目录（如 `otter-git/`）及其他非 [version] 世代目录。
  @visibleForTesting
  static Future<void> pruneLegacyCachesIn(Directory splashParent) async {
    if (!await splashParent.exists()) return;
    try {
      await for (final entity in splashParent.list(followLinks: false)) {
        final name = entity.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .lastOrNull;
        if (name == null || name == _version) continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<Directory> _cacheRoot(String appId) async {
    final dir = await getApplicationSupportDirectory();
    final parent = Directory('${dir.path}/otter-splash');
    final pruneKey = '${parent.path}#$_version';
    if (_prunedRoots.add(pruneKey)) {
      await pruneLegacyCachesIn(parent);
    }
    final root = Directory(cachePathFor(dir, appId));
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  /// 仅读本地已缓存的开屏视频（0 网络）；未缓存或损坏（`<= 512` 字节）返回 null。
  static Future<File?> cachedAnimFile(
    String appId, {
    String filename = defaultAnimFilename,
  }) async {
    if (kIsWeb) return null;
    final name = _validateFilename(filename);
    try {
      final root = await _cacheRoot(appId);
      final file = File('${root.path}/$name');
      if (await file.exists() && await file.length() > _minValidBytes) {
        return file;
      }
    } catch (_) {}
    return null;
  }

  /// OSS / 缓存中的开屏视频（默认 `anim.mp4`）；HEAD 校验大小 + `.part` 原子落盘。
  static Future<File?> animFile(
    String appId, {
    String filename = defaultAnimFilename,
  }) =>
      _fetch(appId, _validateFilename(filename), timeout: const Duration(seconds: 60));

  /// OSS / 缓存中的开屏静图（默认 `dart.png`）；失败返回 null（界面回落包内静帧）。
  static Future<File?> stillFile(
    String appId, {
    String filename = defaultStillFilename,
  }) =>
      _fetch(appId, _validateFilename(filename), timeout: const Duration(seconds: 45));

  /// 首帧后后台预热静图与开屏视频，供下次冷启动无缝播放（不阻塞当前帧）。
  static void prefetch(
    String appId, {
    String animFilename = defaultAnimFilename,
    String stillFilename = defaultStillFilename,
  }) {
    unawaited(stillFile(appId, filename: stillFilename));
    unawaited(animFile(appId, filename: animFilename));
  }

  static Future<File?> _fetch(
    String appId,
    String filename, {
    required Duration timeout,
  }) {
    final id = FamilyConfig.normalizeAppId(appId);
    final key = '$_version/$id/$filename';
    return _inflight.putIfAbsent(
      key,
      () => _download(id, filename, key: key, timeout: timeout),
    );
  }

  static Future<File?> _download(
    String appId,
    String filename, {
    required String key,
    required Duration timeout,
  }) async {
    if (kIsWeb) return null;
    try {
      final root = await _cacheRoot(appId);
      final dest = File('${root.path}/$filename');
      final url = Uri.parse('${_appBase(appId)}splash/$filename');
      final remoteLen = await _remoteLength(url);
      if (await dest.exists() &&
          await dest.length() > _minValidBytes &&
          (remoteLen == null || remoteLen == await dest.length())) {
        return dest;
      }
      final r = await http.get(url).timeout(timeout);
      if (r.statusCode != 200) {
        debugPrint('[OtterSplashStore] $appId/$filename → HTTP ${r.statusCode}');
        _inflight.remove(key);
        return null;
      }
      if (r.bodyBytes.length <= _minValidBytes) {
        debugPrint(
          '[OtterSplashStore] $appId/$filename rejected (${r.bodyBytes.length}B)',
        );
        _inflight.remove(key);
        return null;
      }
      await dest.parent.create(recursive: true);
      final tmp = File('${dest.path}.part');
      await tmp.writeAsBytes(r.bodyBytes);
      await tmp.rename(dest.path);
      debugPrint('[OtterSplashStore] $appId/$filename cached ${r.bodyBytes.length}B');
      return dest;
    } catch (e, st) {
      debugPrint('[OtterSplashStore] $appId/$filename failed: $e');
      assert(() {
        debugPrint('$st');
        return true;
      }());
      _inflight.remove(key);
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
