import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'family_config.dart';

/// 启动素材管理（v4 零闪开屏仪式契约：包内静帧 0ms 首帧 → 本地缓存 `anim.mp4` 无缝叠播）。
///
/// - 包内静图兜底：`assets/otter/brand/splash/dart.png`（可通过 `filename` 覆盖，如 `mac.jpg` / `dart.jpg`）
/// - 包内系统垫图：`assets/otter/brand/splash/sys.png`
/// - 远端静图 / 视频：`library/<app>/splash/<filename>`（冷启动 0 网络；首帧后后台预热供下次冷启动使用）
abstract final class OtterSplashStore {
  static const stillAssetPath = 'assets/otter/brand/splash/dart.png';
  static const sysSplashAssetPath = 'assets/otter/brand/splash/sys.png';
  static const defaultStillFilename = 'dart.png';
  static const defaultAnimFilename = 'anim.mp4';
  static const _minValidBytes = 512;

  static final Map<String, Future<File?>> _inflight = {};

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
    return '${FamilyConfig.defaultLibraryBase}${FamilyConfig.normalizeAppId(appId)}/';
  }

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
    final key = '$id/$filename';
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
